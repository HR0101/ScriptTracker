import AppKit
import Combine
import Darwin
import Foundation
import os

public enum CohereServerStatus: Equatable, Sendable {
    case stopped
    case starting(port: Int, detail: String)
    case runningManaged(port: Int, runtimeName: String)
    case runningExternal(port: Int)
    case unavailable(reason: String)
}

@MainActor
public final class CohereLocalServerManager: ObservableObject {
    @Published public private(set) var status: CohereServerStatus = .stopped
    @Published public private(set) var activePort: Int = 8000
    @Published public private(set) var recentLogs: [String] = []
    @Published public private(set) var environmentReport: CohereEnvironmentReport

    private static let maxLogLines = 120
    private static let externalProbeTimeout: TimeInterval = 0.6
    private static let healthPollIntervalNanoseconds: UInt64 = 400_000_000
    private static let wakeProbeTimeout: TimeInterval = 1.0

    private struct ManagedProcessState: @unchecked Sendable {
        var process: Process?
        var stdoutPipe: Pipe?
        var stderrPipe: Pipe?
        var port: Int?
        var modelRepo: String?
        var runtimeName: String?
        var ownedByApp: Bool = false
        var generation: UInt64 = 0
    }

    private struct DetachedProcessResources: @unchecked Sendable {
        let process: Process
        let stdoutPipe: Pipe?
        let stderrPipe: Pipe?
    }

    private struct ObserverTokenBox: @unchecked Sendable {
        var token: NSObjectProtocol?
    }

    private struct StartRequestKey: Equatable {
        let preferredPort: Int
        let modelID: String
    }

    private let processLock = OSAllocatedUnfairLock(initialState: ManagedProcessState())
    private let wakeObserverLock = OSAllocatedUnfairLock(initialState: ObserverTokenBox())

    private var inFlightStartTask: Task<URL?, Never>?
    private var inFlightStartKey: StartRequestKey?
    private var inFlightStartToken: UInt64 = 0

    public init() {
        self.environmentReport = CohereEnvironmentDetector.detect()
        registerWakeObserver()
    }

    deinit {
        let token = wakeObserverLock.withLock { box -> NSObjectProtocol? in
            let existing = box.token
            box.token = nil
            return existing
        }
        if let token {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        stopSynchronously(gracePeriod: 0.2)
    }

    public func refreshEnvironment() {
        let report = CohereEnvironmentDetector.detect()
        environmentReport = report
        if case .unavailable = status, report.detectedCandidate != nil {
            status = .stopped
        }
    }

    public func ensureRunning(
        preferredPort: Int,
        modelID: String,
        timeoutSeconds: TimeInterval = 25
    ) async -> URL? {
        let safePort = CohereSecurityValidator.validatedPort(preferredPort)
        let safeModelID = CohereSecurityValidator.validatedModelID(modelID)
        let requestKey = StartRequestKey(preferredPort: safePort, modelID: safeModelID)

        if let existingTask = inFlightStartTask {
            if inFlightStartKey == requestKey {
                return await existingTask.value
            }
            _ = await existingTask.value
        }

        inFlightStartToken &+= 1
        let token = inFlightStartToken
        inFlightStartKey = requestKey

        let task = Task<URL?, Never> { @MainActor [weak self] in
            guard let self else { return nil }
            return await self.performEnsureRunning(
                preferredPort: safePort,
                modelID: safeModelID,
                timeoutSeconds: timeoutSeconds
            )
        }
        inFlightStartTask = task

        let result = await task.value
        if inFlightStartToken == token {
            inFlightStartTask = nil
            inFlightStartKey = nil
        }
        return result
    }

    public func stopManagedServer() {
        inFlightStartTask?.cancel()
        inFlightStartTask = nil
        inFlightStartKey = nil

        let wasExternal: Bool
        if case .runningExternal = status {
            wasExternal = true
        } else {
            wasExternal = false
        }

        stopSynchronously(gracePeriod: 0.4)

        if !wasExternal {
            appendLogLine("管理下のローカルサーバーを停止しました。")
        }
        status = .stopped
    }

    public nonisolated func stopSynchronously(gracePeriod: TimeInterval = 0.4) {
        let detached: DetachedProcessResources? = processLock.withLock { state in
            guard state.ownedByApp, let process = state.process else {
                state.ownedByApp = false
                return nil
            }
            let resources = DetachedProcessResources(
                process: process,
                stdoutPipe: state.stdoutPipe,
                stderrPipe: state.stderrPipe
            )
            state.process = nil
            state.stdoutPipe = nil
            state.stderrPipe = nil
            state.port = nil
            state.modelRepo = nil
            state.runtimeName = nil
            state.ownedByApp = false
            state.generation &+= 1
            return resources
        }

        guard let detached else { return }

        Self.clearPipeHandlers(stdout: detached.stdoutPipe, stderr: detached.stderrPipe)
        Self.terminateProcessSynchronously(detached.process, gracePeriod: gracePeriod)
    }

    // MARK: - Core Lifecycle Flow

    private func performEnsureRunning(
        preferredPort: Int,
        modelID: String,
        timeoutSeconds: TimeInterval
    ) async -> URL? {
        let validatedRepo = CohereSecurityValidator.validatedModelRepo(from: modelID)

        let managedSnapshot = processLock.withLock { state in
            (
                ownedByApp: state.ownedByApp,
                isRunning: state.process?.isRunning ?? false,
                port: state.port,
                modelRepo: state.modelRepo,
                runtimeName: state.runtimeName
            )
        }

        // 1. 同一ポート・同一モデルで自前管理プロセスが稼働中かつ健全なら即返却
        if managedSnapshot.ownedByApp,
           managedSnapshot.isRunning,
           let managedPort = managedSnapshot.port,
           managedPort == preferredPort,
           let validatedRepo,
           managedSnapshot.modelRepo == validatedRepo,
           let baseURL = CohereTranscribeClient.baseURL(port: managedPort),
           let transcriptionURL = CohereTranscribeClient.transcriptionURL(port: managedPort) {
            if await CohereTranscribeClient.probeServer(baseURL: baseURL, timeout: Self.externalProbeTimeout) {
                activePort = managedPort
                status = .runningManaged(
                    port: managedPort,
                    runtimeName: managedSnapshot.runtimeName ?? "Cohere Local"
                )
                return transcriptionURL
            }
        }

        // 2. preferredPort に既存の外部サーバーが稼働中なら相乗り接続（ownedByApp = false）
        let preferredOwnedByApp = managedSnapshot.ownedByApp && managedSnapshot.isRunning && managedSnapshot.port == preferredPort
        if !preferredOwnedByApp,
           let preferredBaseURL = CohereTranscribeClient.baseURL(port: preferredPort),
           let preferredTranscriptionURL = CohereTranscribeClient.transcriptionURL(port: preferredPort) {
            if await CohereTranscribeClient.probeServer(baseURL: preferredBaseURL, timeout: Self.externalProbeTimeout) {
                if managedSnapshot.ownedByApp {
                    stopSynchronously(gracePeriod: 0.4)
                }
                processLock.withLock { state in
                    state.ownedByApp = false
                    state.port = preferredPort
                }
                activePort = preferredPort
                status = .runningExternal(port: preferredPort)
                appendLogLine("既存の外部サーバー（localhost:\(preferredPort)）に接続しました。")
                return preferredTranscriptionURL
            }
        }

        // 3. フォールバックポート上で同一モデルの自前管理プロセスが稼働中なら即返却
        if managedSnapshot.ownedByApp,
           managedSnapshot.isRunning,
           let managedPort = managedSnapshot.port,
           let validatedRepo,
           managedSnapshot.modelRepo == validatedRepo,
           let baseURL = CohereTranscribeClient.baseURL(port: managedPort),
           let transcriptionURL = CohereTranscribeClient.transcriptionURL(port: managedPort) {
            if await CohereTranscribeClient.probeServer(baseURL: baseURL, timeout: Self.externalProbeTimeout) {
                activePort = managedPort
                status = .runningManaged(
                    port: managedPort,
                    runtimeName: managedSnapshot.runtimeName ?? "Cohere Local"
                )
                return transcriptionURL
            }
        }

        guard let modelRepo = validatedRepo else {
            let reason = "無効なモデルIDが指定されました: \(modelID)"
            status = .unavailable(reason: reason)
            appendLogLine(reason)
            return nil
        }

        if environmentReport.detectedCandidate == nil {
            environmentReport = CohereEnvironmentDetector.detect()
        }
        guard let candidate = environmentReport.detectedCandidate else {
            let reason = environmentReport.summary.isEmpty
                ? "Cohere ローカルサーバーの実行環境が見つかりません。"
                : environmentReport.summary
            status = .unavailable(reason: reason)
            appendLogLine("起動不可: \(reason)")
            return nil
        }

        if managedSnapshot.ownedByApp {
            stopSynchronously(gracePeriod: 0.4)
        }

        guard let selectedPort = Self.selectAvailablePort(startingAt: preferredPort) else {
            let reason = "利用可能なポートが見つかりませんでした（\(preferredPort)...\(preferredPort + 10)）。"
            status = .unavailable(reason: reason)
            appendLogLine(reason)
            return nil
        }

        guard let baseURL = CohereTranscribeClient.baseURL(port: selectedPort),
              let transcriptionURL = CohereTranscribeClient.transcriptionURL(port: selectedPort) else {
            let reason = "サーバーURLの構築に失敗しました（port: \(selectedPort)）。"
            status = .unavailable(reason: reason)
            appendLogLine(reason)
            return nil
        }

        activePort = selectedPort
        status = .starting(port: selectedPort, detail: "\(candidate.displayName) を起動中...")

        guard let generation = launchManagedProcess(
            candidate: candidate,
            modelRepo: modelRepo,
            port: selectedPort
        ) else {
            return nil
        }

        let clampedTimeout = max(1.0, timeoutSeconds)
        let deadline = ContinuousClock.now + .seconds(clampedTimeout)

        while ContinuousClock.now < deadline {
            if Task.isCancelled {
                stopSynchronously(gracePeriod: 0.4)
                status = .stopped
                return nil
            }

            if !isManagedProcessAlive(generation: generation) {
                let reason = "\(candidate.displayName) が起動完了前に終了しました。"
                status = .unavailable(reason: reason)
                appendLogLine(reason)
                return nil
            }

            if await CohereTranscribeClient.probeServer(baseURL: baseURL, timeout: Self.externalProbeTimeout) {
                if isCurrentGeneration(generation) {
                    activePort = selectedPort
                    status = .runningManaged(port: selectedPort, runtimeName: candidate.displayName)
                    appendLogLine("\(candidate.displayName) の起動を確認しました（localhost:\(selectedPort)）。")
                    return transcriptionURL
                }
                return nil
            }

            do {
                try await Task.sleep(nanoseconds: Self.healthPollIntervalNanoseconds)
            } catch {
                stopSynchronously(gracePeriod: 0.4)
                status = .stopped
                return nil
            }
        }

        stopSynchronously(gracePeriod: 0.4)
        let reason = "\(candidate.displayName) の起動がタイムアウトしました（\(Int(clampedTimeout))秒）。"
        status = .unavailable(reason: reason)
        appendLogLine(reason)
        return nil
    }

    private func launchManagedProcess(
        candidate: CohereLaunchCandidate,
        modelRepo: String,
        port: Int
    ) -> UInt64? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: candidate.executablePath)
        process.arguments = candidate.arguments(modelRepo: modelRepo, port: port)

        let executableDir = URL(fileURLWithPath: candidate.executablePath)
            .deletingLastPathComponent()
            .path
        process.environment = CohereSecurityValidator.sanitizedEnvironment(extraPathDirs: [executableDir])

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let generation = processLock.withLock { state -> UInt64 in
            state.generation &+= 1
            state.process = process
            state.stdoutPipe = stdoutPipe
            state.stderrPipe = stderrPipe
            state.port = port
            state.modelRepo = modelRepo
            state.runtimeName = candidate.displayName
            state.ownedByApp = true
            return state.generation
        }

        installPipeReader(pipe: stdoutPipe, label: "stdout")
        installPipeReader(pipe: stderrPipe, label: "stderr")

        process.terminationHandler = { [weak self] terminatedProcess in
            guard let self else { return }
            let exitStatus = terminatedProcess.terminationStatus
            let exitReason = terminatedProcess.terminationReason

            let detachedPipes: (Pipe?, Pipe?) = self.processLock.withLock { state in
                guard state.generation == generation else {
                    return (nil, nil)
                }
                let pipes = (state.stdoutPipe, state.stderrPipe)
                state.process = nil
                state.stdoutPipe = nil
                state.stderrPipe = nil
                state.port = nil
                state.modelRepo = nil
                state.runtimeName = nil
                state.ownedByApp = false
                return pipes
            }
            Self.clearPipeHandlers(stdout: detachedPipes.0, stderr: detachedPipes.1)

            Task { @MainActor [weak self] in
                self?.handleManagedProcessTerminated(
                    generation: generation,
                    terminationStatus: exitStatus,
                    terminationReason: exitReason
                )
            }
        }

        do {
            try process.run()
            appendLogLine("プロセスを起動しました: \(candidate.displayName) [\(candidate.kindLabel)] (port: \(port))")
            return generation
        } catch {
            Self.clearPipeHandlers(stdout: stdoutPipe, stderr: stderrPipe)
            processLock.withLock { state in
                if state.generation == generation {
                    state.process = nil
                    state.stdoutPipe = nil
                    state.stderrPipe = nil
                    state.port = nil
                    state.modelRepo = nil
                    state.runtimeName = nil
                    state.ownedByApp = false
                }
            }
            let reason = "\(candidate.displayName) の起動に失敗しました: \(error.localizedDescription)"
            status = .unavailable(reason: reason)
            appendLogLine(reason)
            return nil
        }
    }

    private func handleManagedProcessTerminated(
        generation: UInt64,
        terminationStatus: Int32,
        terminationReason: Process.TerminationReason
    ) {
        let reasonLabel = (terminationReason == .uncaughtSignal) ? "signal" : "exit"
        appendLogLine("ローカルサーバープロセスが終了しました（\(reasonLabel): \(terminationStatus)）。")

        if case .runningManaged = status, isCurrentGeneration(generation) {
            status = .stopped
        }
    }

    // MARK: - Sleep / Wake Handling

    private func registerWakeObserver() {
        let token = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.handleSystemWake()
            }
        }
        wakeObserverLock.withLock { box in
            box.token = token
        }
    }

    private func handleSystemWake() async {
        switch status {
        case .runningManaged(let port, _):
            appendLogLine("スリープ復帰を検知しました。管理下サーバー（localhost:\(port)）のヘルスを再確認します。")
            let isAlive = processLock.withLock { state in
                state.ownedByApp && (state.process?.isRunning ?? false) && state.port == port
            }
            guard isAlive, let baseURL = CohereTranscribeClient.baseURL(port: port) else {
                stopSynchronously(gracePeriod: 0.2)
                status = .stopped
                appendLogLine("スリープ復帰時に管理下サーバープロセスが停止していました。")
                return
            }
            let healthy = await CohereTranscribeClient.probeServer(baseURL: baseURL, timeout: Self.wakeProbeTimeout)
            if !healthy {
                appendLogLine("スリープ復帰後のヘルスチェックに失敗したため、管理下サーバーを停止します。")
                stopSynchronously(gracePeriod: 0.4)
                status = .stopped
            }

        case .runningExternal(let port):
            guard let baseURL = CohereTranscribeClient.baseURL(port: port) else {
                status = .stopped
                return
            }
            let healthy = await CohereTranscribeClient.probeServer(baseURL: baseURL, timeout: Self.wakeProbeTimeout)
            if !healthy {
                status = .stopped
                appendLogLine("スリープ復帰後に外部サーバー（localhost:\(port)）へ接続できなくなりました。")
            }

        case .stopped, .starting, .unavailable:
            break
        }
    }

    // MARK: - Pipe & Logging Helpers

    private func installPipeReader(pipe: Pipe, label: String) {
        let handle = pipe.fileHandleForReading
        handle.readabilityHandler = { [weak self] fileHandle in
            let data = fileHandle.availableData
            if data.isEmpty {
                fileHandle.readabilityHandler = nil
                return
            }
            guard let text = String(data: data, encoding: .utf8), !text.isEmpty else {
                return
            }
            Task { @MainActor [weak self] in
                self?.appendLogChunk(text, streamLabel: label)
            }
        }
    }

    private func appendLogChunk(_ chunk: String, streamLabel: String) {
        let lines = chunk
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
        guard !lines.isEmpty else { return }

        for line in lines {
            let safe = CohereSecurityValidator.redactLogLine(String(line))
            recentLogs.append("[\(streamLabel)] \(safe)")
        }
        if recentLogs.count > Self.maxLogLines {
            recentLogs.removeFirst(recentLogs.count - Self.maxLogLines)
        }
    }

    private func appendLogLine(_ message: String) {
        let safe = CohereSecurityValidator.redactLogLine(message)
        recentLogs.append("[manager] \(safe)")
        if recentLogs.count > Self.maxLogLines {
            recentLogs.removeFirst(recentLogs.count - Self.maxLogLines)
        }
    }

    private func isManagedProcessAlive(generation: UInt64) -> Bool {
        processLock.withLock { state in
            state.generation == generation && state.ownedByApp && (state.process?.isRunning ?? false)
        }
    }

    private func isCurrentGeneration(_ generation: UInt64) -> Bool {
        processLock.withLock { state in
            state.generation == generation
        }
    }

    // MARK: - Nonisolated Low-Level Utilities

    private nonisolated static func clearPipeHandlers(stdout: Pipe?, stderr: Pipe?) {
        stdout?.fileHandleForReading.readabilityHandler = nil
        stderr?.fileHandleForReading.readabilityHandler = nil
    }

    private nonisolated static func terminateProcessSynchronously(
        _ process: Process,
        gracePeriod: TimeInterval
    ) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()

        let deadline = Date().addingTimeInterval(max(0, gracePeriod))
        while process.isRunning && Date() < deadline {
            Darwin.usleep(20_000)
        }

        if process.isRunning && pid > 0 {
            _ = Darwin.kill(pid, SIGKILL)
            let killDeadline = Date().addingTimeInterval(0.1)
            while process.isRunning && Date() < killDeadline {
                Darwin.usleep(10_000)
            }
        }
    }

    private nonisolated static func selectAvailablePort(startingAt preferredPort: Int) -> Int? {
        let lower = max(1024, preferredPort)
        let upper = min(65535, preferredPort + 10)
        guard lower <= upper else { return nil }
        for port in lower...upper {
            if isPortAvailable(port) {
                return port
            }
        }
        return nil
    }

    private nonisolated static func isPortAvailable(_ port: Int) -> Bool {
        guard port > 0, port <= Int(UInt16.max) else { return false }
        let portUInt16 = UInt16(port)
        return canBindIPv4Loopback(port: portUInt16) && canBindIPv6Loopback(port: portUInt16)
    }

    private nonisolated static func canBindIPv4Loopback(port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    private nonisolated static func canBindIPv6Loopback(port: UInt16) -> Bool {
        let fd = Darwin.socket(AF_INET6, SOCK_STREAM, 0)
        guard fd >= 0 else { return true }
        defer { Darwin.close(fd) }

        var v6Only: Int32 = 1
        _ = Darwin.setsockopt(
            fd,
            IPPROTO_IPV6,
            IPV6_V6ONLY,
            &v6Only,
            socklen_t(MemoryLayout<Int32>.size)
        )

        var addr = sockaddr_in6()
        addr.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        addr.sin6_family = sa_family_t(AF_INET6)
        addr.sin6_port = port.bigEndian
        addr.sin6_addr = in6addr_loopback

        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_in6>.size))
            }
        }
        return result == 0
    }
}
