import AppKit
import Foundation
import AVFoundation
import Speech
import Combine
import os

@MainActor
public final class SpeechRecognitionService: ObservableObject {

    @Published public var state: TrackingState = .idle
    @Published public var latestTranscript: String = ""
    @Published public var audioLevel: Float = 0
    @Published public var isOnDeviceAvailable: Bool = false
    @Published public var errorMessage: String?

    public var onTranscriptUpdate: ((String, Bool) -> Void)?
    public var onRuntimeFallbackToApple: ((String) -> Void)?
    public var onCohereChunkResult: ((Bool, String?) -> Void)?

    private let sessionRotationInterval: TimeInterval = 50.0
    private let autoRecoveryDelay: TimeInterval = 0.45
    private let maxConsecutiveHardErrors: Int = 5

    private var speechRecognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var configChangeObserver: NSObjectProtocol?

    private var currentLanguage: ScriptLanguage = .japanese
    private var preferOnDevice: Bool = false
    private var strictOnDeviceOnly: Bool = false
    private var currentEngine: SpeechEngineType = .appleSpeech
    private var activeCohereConfig: CohereTranscribeConfig?
    private var autoFallbackToAppleSpeech: Bool = true
    private var didTriggerRuntimeFallback: Bool = false
    private var isTapInstalled: Bool = false
    private nonisolated(unsafe) var sleepObserver: NSObjectProtocol?

    private var taskGeneration: UInt64 = 0
    private var startFlowToken: UUID?
    private var rotationTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var levelPollingTask: Task<Void, Never>?
    private var coherePollingTask: Task<Void, Never>?
    private var consecutiveHardErrorCount: Int = 0

    private let requestBox = AudioBufferRequestBox()
    private let levelBox = AudioLevelBox()
    private let slidingAudioBuffer = SlidingAudioWindowBuffer(windowSeconds: 3.2)
    private let cohereClient = CohereTranscribeClient()

    private static let strictOnDeviceUnavailableMessage =
        "オンデバイス音声認識モデルが未導入のため開始できません。システム設定 > キーボード > 音声入力 でオフラインモデルを有効にするか、矢印キー/Spaceの手動介入モードを使用してください。"

    public init() {
        configureRecognizer(for: currentLanguage)
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stop()
            }
        }
    }

    deinit {
        rotationTask?.cancel()
        recoveryTask?.cancel()
        levelPollingTask?.cancel()
        coherePollingTask?.cancel()
        if let observer = configChangeObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
        slidingAudioBuffer.reset()
    }

    public func start(
        language: ScriptLanguage,
        preferOnDevice: Bool,
        engine: SpeechEngineType = .appleSpeech,
        cohereConfig: CohereTranscribeConfig? = nil,
        autoFallbackToAppleSpeech: Bool = true,
        strictOnDeviceOnly: Bool = false
    ) {
        self.currentLanguage = language
        self.strictOnDeviceOnly = strictOnDeviceOnly
        self.preferOnDevice = strictOnDeviceOnly ? true : preferOnDevice
        self.currentEngine = strictOnDeviceOnly ? .appleSpeech : engine
        self.activeCohereConfig = strictOnDeviceOnly ? nil : cohereConfig
        self.autoFallbackToAppleSpeech = strictOnDeviceOnly ? false : autoFallbackToAppleSpeech
        self.didTriggerRuntimeFallback = false
        self.errorMessage = nil
        self.consecutiveHardErrorCount = 0

        cleanupResources()
        configureRecognizer(for: language)

        if strictOnDeviceOnly {
            guard let recognizer = speechRecognizer, recognizer.supportsOnDeviceRecognition else {
                fail(with: Self.strictOnDeviceUnavailableMessage)
                return
            }
        }

        let flowToken = UUID()
        self.startFlowToken = flowToken
        self.state = .requestingPermission

        Task { [weak self] in
            guard let self else { return }
            await self.requestPermissionsAndBeginListening(flowToken: flowToken)
        }
    }

    public func pause() {
        startFlowToken = nil
        cleanupResources()
        purgeEphemeralCache()
        state = .paused
    }

    public func stop() {
        startFlowToken = nil
        cleanupResources()
        purgeEphemeralCache()
        state = .idle
    }

    public func purgeEphemeralCache() {
        latestTranscript = ""
        audioLevel = 0
        slidingAudioBuffer.reset()
    }

    public func updateLanguage(_ language: ScriptLanguage) {
        let languageChanged = currentLanguage.locale.identifier != language.locale.identifier
        currentLanguage = language
        configureRecognizer(for: language)

        if let cfg = activeCohereConfig {
            activeCohereConfig = CohereTranscribeConfig(
                endpointURL: cfg.endpointURL,
                modelID: cfg.modelID,
                apiKey: cfg.apiKey,
                languageCode: language.iso639Code
            )
        }

        guard languageChanged else { return }

        if case .listening = state, currentEngine == .appleSpeech {
            rotateRecognitionSession()
        }
    }

    private func configureRecognizer(for language: ScriptLanguage) {
        let recognizer = SFSpeechRecognizer(locale: language.locale)
        self.speechRecognizer = recognizer
        self.isOnDeviceAvailable = recognizer?.supportsOnDeviceRecognition ?? false
    }

    private func requestPermissionsAndBeginListening(flowToken: UUID) async {
        if currentEngine == .appleSpeech {
            let speechStatus = await requestSpeechAuthorization()
            guard startFlowToken == flowToken else { return }

            switch speechStatus {
            case .authorized:
                break
            case .denied:
                fail(with: "音声認識の権限が拒否されています。「システム設定 > プライバシーとセキュリティ > 音声認識」からこのアプリを許可してください。")
                return
            case .restricted:
                fail(with: "この Mac では音声認識の利用が制限されています。「システム設定 > プライバシーとセキュリティ > 音声認識」の設定を確認してください。")
                return
            case .notDetermined:
                fail(with: "音声認識の権限を確認できませんでした。「システム設定 > プライバシーとセキュリティ > 音声認識」から許可してください。")
                return
            @unknown default:
                fail(with: "音声認識の権限状態を取得できませんでした。「システム設定 > プライバシーとセキュリティ > 音声認識」を確認してください。")
                return
            }
        }

        let micGranted = await requestMicrophoneAccess()
        guard startFlowToken == flowToken else { return }

        guard micGranted else {
            fail(with: "マイクへのアクセスが拒否されています。「システム設定 > プライバシーとセキュリティ > マイク」からこのアプリを許可してください。")
            return
        }

        startAudioAndRecognition()
    }

    private func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            let resumed = OSAllocatedUnfairLock(initialState: false)
            SFSpeechRecognizer.requestAuthorization { status in
                let shouldResume = resumed.withLock { alreadyResumed -> Bool in
                    if alreadyResumed { return false }
                    alreadyResumed = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: status)
                }
            }
        }
    }

    private func requestMicrophoneAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    private func startAudioAndRecognition() {
        if currentEngine == .appleSpeech {
            guard let recognizer = speechRecognizer else {
                fail(with: "選択された言語（\(currentLanguage.locale.identifier)）の音声認識エンジンを初期化できませんでした。")
                return
            }
            guard recognizer.isAvailable else {
                fail(with: "音声認識サービスが現在利用できません。ネットワーク接続またはオンデバイス音声認識の設定を確認してください。")
                return
            }
        } else {
            guard activeCohereConfig != nil else {
                fail(with: "Cohere Transcribe の接続設定が未入力です。設定パネルでエンドポイントまたは API キーを確認してください。")
                return
            }
        }

        cleanupResources()

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.inputFormat(forBus: 0)

        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            fail(with: "有効なマイク入力デバイスが見つかりません。「システム設定 > サウンド > 入力」でマイクが選択されているか確認してください。")
            return
        }

        self.audioEngine = engine
        self.latestTranscript = ""
        self.errorMessage = nil
        self.levelBox.reset()
        self.slidingAudioBuffer.reset()

        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, case .listening = self.state else { return }
                self.handleAudioConfigurationChange()
            }
        }

        let feedCohereBuffer = (currentEngine != .appleSpeech)
        Self.installAudioTap(
            on: inputNode,
            requestBox: requestBox,
            levelBox: levelBox,
            slidingBuffer: feedCohereBuffer ? slidingAudioBuffer : nil
        )
        self.isTapInstalled = true

        do {
            engine.prepare()
            try engine.start()
        } catch {
            cleanupResources()
            fail(with: "オーディオエンジンの起動に失敗しました: \(error.localizedDescription)")
            return
        }

        self.state = .listening
        startLevelPolling()

        if currentEngine == .appleSpeech {
            beginRecognitionTask()
        } else {
            startCohereChunkLoop()
        }
    }

    private func startCohereChunkLoop() {
        coherePollingTask?.cancel()
        let client = self.cohereClient
        let windowBuffer = self.slidingAudioBuffer

        coherePollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_050_000_000)
                guard !Task.isCancelled, let self else { break }
                guard case .listening = self.state else { continue }
                guard let cfg = self.activeCohereConfig else { continue }

                guard let wavData = windowBuffer.consumeWAVSnapshotIfActive(minNewSamples: 7_200, vadThreshold: 0.015) else {
                    continue
                }

                do {
                    let transcript = try await client.transcribe(wavData: wavData, config: cfg)
                    guard !Task.isCancelled, case .listening = self.state, self.currentEngine != .appleSpeech else { break }
                    self.consecutiveHardErrorCount = 0
                    self.onCohereChunkResult?(true, nil)
                    if !transcript.isEmpty {
                        self.latestTranscript = transcript
                        self.onTranscriptUpdate?(transcript, false)
                    }
                } catch is CancellationError {
                    break
                } catch {
                    guard !Task.isCancelled, case .listening = self.state, self.currentEngine != .appleSpeech else { break }
                    self.consecutiveHardErrorCount += 1
                    self.onCohereChunkResult?(false, error.localizedDescription)
                    if self.consecutiveHardErrorCount >= 3 {
                        if self.attemptRuntimeFallbackToAppleSpeech() {
                            break
                        } else {
                            self.cleanupResources()
                            self.fail(with: "Cohere Transcribe への接続に失敗しました: \(error.localizedDescription)")
                            break
                        }
                    }
                }
            }
        }
    }

    private func attemptRuntimeFallbackToAppleSpeech() -> Bool {
        guard case .listening = state, !didTriggerRuntimeFallback, currentEngine != .appleSpeech else {
            return false
        }
        guard autoFallbackToAppleSpeech else { return false }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else { return false }

        didTriggerRuntimeFallback = true
        coherePollingTask?.cancel()
        coherePollingTask = nil
        currentEngine = .appleSpeech
        activeCohereConfig = nil
        consecutiveHardErrorCount = 0

        // AVAudioEngine と入力タップの requestBox は生かしたまま Apple Speech へ無停止切替
        beginRecognitionTask()
        onRuntimeFallbackToApple?("Cohere 応答エラーのため Apple 純正へ無停止フォールバックしました")
        return true
    }

    private func handleAudioConfigurationChange() {
        cleanupResources()
        recoveryTask?.cancel()
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, let self else { return }
            guard case .listening = self.state else { return }
            self.startAudioAndRecognition()
        }
    }

    private func startLevelPolling() {
        levelPollingTask?.cancel()
        levelPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 33_000_000)
                guard !Task.isCancelled, let self else { break }
                guard case .listening = self.state else { continue }
                let latest = self.levelBox.read()
                if latest.isFinite {
                    self.audioLevel = (self.audioLevel * 0.65) + (latest * 0.35)
                }
            }
        }
    }

    private func beginRecognitionTask() {
        guard case .listening = state, currentEngine == .appleSpeech else { return }
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            scheduleAutoRecovery()
            return
        }

        cancelRecognitionTaskOnly()

        if strictOnDeviceOnly && !recognizer.supportsOnDeviceRecognition {
            fail(with: Self.strictOnDeviceUnavailableMessage)
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if strictOnDeviceOnly {
            request.requiresOnDeviceRecognition = true
        } else if preferOnDevice && recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }

        taskGeneration &+= 1
        let generation = taskGeneration
        self.recognitionRequest = request
        self.requestBox.replaceRequest(with: request)

        let task = Self.makeRecognitionTask(
            recognizer: recognizer,
            request: request
        ) { [weak self] transcript, isFinal, error in
            DispatchQueue.main.async { [weak self] in
                self?.handleRecognitionCallback(
                    generation: generation,
                    transcript: transcript,
                    isFinal: isFinal,
                    error: error
                )
            }
        }
        self.recognitionTask = task

        scheduleSessionRotation(for: generation)
    }

    private func handleRecognitionCallback(
        generation: UInt64,
        transcript: String?,
        isFinal: Bool,
        error: Error?
    ) {
        guard taskGeneration == generation else { return }
        guard case .listening = state else { return }

        if let transcript {
            consecutiveHardErrorCount = 0
            latestTranscript = transcript
            onTranscriptUpdate?(transcript, isFinal)

            if isFinal {
                rotateRecognitionSession()
                return
            }
        }

        if let error {
            handleRecognitionError(error)
        }
    }

    private func handleRecognitionError(_ error: Error) {
        guard case .listening = state else { return }

        let nsError = error as NSError
        let isExpectedTransientError =
            nsError.domain == "kAFAssistantErrorDomain" &&
            [1110, 203, 216, 301, 1101].contains(nsError.code)

        if !isExpectedTransientError {
            consecutiveHardErrorCount += 1
            if consecutiveHardErrorCount >= maxConsecutiveHardErrors {
                cleanupResources()
                fail(with: "音声認識でエラーが継続したため停止しました: \(error.localizedDescription)")
                return
            }
        }

        cancelRecognitionTaskOnly()
        scheduleAutoRecovery()
    }

    private func scheduleSessionRotation(for generation: UInt64) {
        rotationTask?.cancel()
        let intervalNanoseconds = UInt64(sessionRotationInterval * 1_000_000_000)

        rotationTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: intervalNanoseconds)
            guard !Task.isCancelled else { return }
            guard let self, self.taskGeneration == generation else { return }
            guard case .listening = self.state else { return }
            self.rotateRecognitionSession()
        }
    }

    private func rotateRecognitionSession() {
        guard case .listening = state else { return }
        beginRecognitionTask()
    }

    private func scheduleAutoRecovery() {
        recoveryTask?.cancel()
        let delayNanoseconds = UInt64(autoRecoveryDelay * 1_000_000_000)

        recoveryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            guard case .listening = self.state else { return }
            self.beginRecognitionTask()
        }
    }

    private func cancelRecognitionTaskOnly() {
        taskGeneration &+= 1
        rotationTask?.cancel()
        rotationTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        coherePollingTask?.cancel()
        coherePollingTask = nil

        requestBox.finishAndClear()
        recognitionRequest = nil

        recognitionTask?.cancel()
        recognitionTask = nil
    }

    private func cleanupResources() {
        cancelRecognitionTaskOnly()

        levelPollingTask?.cancel()
        levelPollingTask = nil
        levelBox.reset()
        slidingAudioBuffer.reset()

        if let observer = configChangeObserver {
            NotificationCenter.default.removeObserver(observer)
            configChangeObserver = nil
        }

        if let engine = audioEngine {
            if isTapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                isTapInstalled = false
            }
            if engine.isRunning {
                engine.stop()
            }
            engine.reset()
        }
        audioEngine = nil
    }

    private func fail(with message: String) {
        purgeEphemeralCache()
        errorMessage = message
        state = .error(message)
    }

    // MARK: - Nonisolated Audio / Speech Factories (Swift 6 Safe)

    private nonisolated static func installAudioTap(
        on inputNode: AVAudioInputNode,
        requestBox: AudioBufferRequestBox,
        levelBox: AudioLevelBox,
        slidingBuffer: SlidingAudioWindowBuffer?
    ) {
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            requestBox.append(buffer)
            slidingBuffer?.append(buffer: buffer)
            let normalizedLevel = computeNormalizedRMS(from: buffer)
            levelBox.update(normalizedLevel)
        }
    }

    private nonisolated static func makeRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        handler: @escaping @Sendable (String?, Bool, Error?) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let transcript = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            handler(transcript, isFinal, error)
        }
    }

    private nonisolated static func computeNormalizedRMS(from buffer: AVAudioPCMBuffer) -> Float {
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        var sumOfSquares: Float = 0

        if let floatData = buffer.floatChannelData?[0] {
            for index in 0..<frameLength {
                let sample = floatData[index]
                if sample.isFinite {
                    sumOfSquares += sample * sample
                }
            }
        } else if let int16Data = buffer.int16ChannelData?[0] {
            let scale: Float = 1.0 / Float(Int16.max)
            for index in 0..<frameLength {
                let sample = Float(int16Data[index]) * scale
                sumOfSquares += sample * sample
            }
        } else if let int32Data = buffer.int32ChannelData?[0] {
            let scale: Float = 1.0 / Float(Int32.max)
            for index in 0..<frameLength {
                let sample = Float(int32Data[index]) * scale
                sumOfSquares += sample * sample
            }
        } else {
            return 0
        }

        let rms = sqrt(sumOfSquares / Float(frameLength))
        guard rms.isFinite, rms > 0 else { return 0 }

        let decibels = 20.0 * log10(max(rms, 1e-6))
        guard decibels.isFinite else { return 0 }
        let minDb: Float = -55.0
        let maxDb: Float = -5.0
        let normalized = (decibels - minDb) / (maxDb - minDb)
        return min(max(normalized, 0.0), 1.0)
    }
}

private final class AudioBufferRequestBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<SFSpeechAudioBufferRecognitionRequest?>(initialState: nil)

    func replaceRequest(with newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        let old = lock.withLock { current -> SFSpeechAudioBufferRecognitionRequest? in
            let previous = current
            current = newRequest
            return previous
        }
        old?.endAudio()
    }

    func finishAndClear() {
        replaceRequest(with: nil)
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { current in
            current?.append(buffer)
        }
    }
}

private final class AudioLevelBox: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock<Float>(initialState: 0)

    func update(_ level: Float) {
        guard level.isFinite else { return }
        lock.withLock { $0 = level }
    }

    func read() -> Float {
        lock.withLock { $0 }
    }

    func reset() {
        lock.withLock { $0 = 0 }
    }
}
