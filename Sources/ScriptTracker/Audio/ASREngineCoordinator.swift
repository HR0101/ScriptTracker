import Combine
import Foundation

/// 解決済みの音声認識エンジンと実行時設定・フォールバック通知を表す値型。
public enum ResolvedASREngine: Equatable, Sendable {
    case appleSpeech(fallbackNotice: String?)
    case cohereLocal(CohereTranscribeConfig)
    case cohereAPI(CohereTranscribeConfig, fallbackNotice: String?)

    public var effectiveType: SpeechEngineType {
        switch self {
        case .appleSpeech:
            return .appleSpeech
        case .cohereLocal:
            return .cohereNanoLocal
        case .cohereAPI:
            return .cohereAPI
        }
    }

    public var consoleTag: String {
        switch self {
        case .appleSpeech(let notice):
            return notice == nil ? "APPLE ASR" : "APPLE ASR • FALLBACK"
        case .cohereLocal:
            return "COHERE 2 NANO • LOCAL"
        case .cohereAPI(_, let notice):
            return notice == nil ? "COHERE 2 • API" : "COHERE 2 • API FALLBACK"
        }
    }

    public var fallbackNotice: String? {
        switch self {
        case .appleSpeech(let notice):
            return notice
        case .cohereLocal:
            return nil
        case .cohereAPI(_, let notice):
            return notice
        }
    }
}

/// Cohere Transcribe 2 Nano の自動起動・既存ローカルサーバー相乗り・多段フェイルオーバー・
/// サーキットブレーカーを一元管理するコーディネーター。
@MainActor
public final class ASREngineCoordinator: ObservableObject {
    public let serverManager: CohereLocalServerManager

    @Published public private(set) var activeStatusTag: String = "APPLE ASR"
    @Published public private(set) var isFallbackActive: Bool = false
    @Published public private(set) var lastFallbackReason: String?

    private let failureThreshold: Int
    private let cooldownInterval: TimeInterval
    private let now: @Sendable () -> Date

    private var consecutiveLocalFailures: Int = 0
    private var circuitBreakerOpenUntil: Date?
    private var cachedLocalPort: Int?
    private var prewarmTask: Task<Void, Never>?

    public init(
        serverManager: CohereLocalServerManager? = nil,
        failureThreshold: Int = 3,
        cooldownInterval: TimeInterval = 30.0,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.serverManager = serverManager ?? CohereLocalServerManager()
        self.failureThreshold = max(1, failureThreshold)
        self.cooldownInterval = max(1.0, cooldownInterval)
        self.now = now
    }

    deinit {
        prewarmTask?.cancel()
    }

    // MARK: - Circuit Breaker

    public var isCircuitBreakerOpen: Bool {
        guard let openUntil = circuitBreakerOpenUntil else { return false }
        return now() < openUntil
    }

    public func reportCohereSuccess() {
        consecutiveLocalFailures = 0
        circuitBreakerOpenUntil = nil
    }

    @discardableResult
    public func reportCohereFailure(_ reason: String) -> Bool {
        if let openUntil = circuitBreakerOpenUntil, now() >= openUntil {
            circuitBreakerOpenUntil = nil
            consecutiveLocalFailures = 0
        }

        consecutiveLocalFailures += 1
        lastFallbackReason = reason

        if consecutiveLocalFailures >= failureThreshold {
            circuitBreakerOpenUntil = now().addingTimeInterval(cooldownInterval)
            cachedLocalPort = nil
            activeStatusTag = "APPLE ASR • FALLBACK"
            isFallbackActive = true
            return true
        }
        return false
    }

    public func markRuntimeFallback(reason: String) {
        lastFallbackReason = reason
        activeStatusTag = "APPLE ASR • FALLBACK"
        isFallbackActive = true
    }

    public func syncIdleTag(for engine: SpeechEngineType) {
        guard !isFallbackActive else { return }
        activeStatusTag = engine.consoleTag
    }

    public func resetCircuitBreaker() {
        consecutiveLocalFailures = 0
        circuitBreakerOpenUntil = nil
        isFallbackActive = false
        lastFallbackReason = nil
    }

    // MARK: - Session Resolution

    public func resolveForSession(
        settings: AppSettings,
        waitForLocalStartup: Bool
    ) async -> ResolvedASREngine {
        if settings.strictOnDeviceMode {
            return applyResolution(.appleSpeech(fallbackNotice: nil))
        }
        switch settings.speechEngine {
        case .appleSpeech:
            return applyResolution(.appleSpeech(fallbackNotice: nil))

        case .cohereNanoLocal:
            return await resolveLocalCohere(
                settings: settings,
                waitForLocalStartup: waitForLocalStartup
            )

        case .cohereAPI:
            return resolveCloudCohere(settings: settings)
        }
    }

    public func prewarmIfNeeded(settings: AppSettings) {
        guard settings.speechEngine == .cohereNanoLocal else {
            activeStatusTag = settings.speechEngine.consoleTag
            isFallbackActive = false
            return
        }
        guard !isCircuitBreakerOpen else { return }
        guard prewarmTask == nil else { return }

        let preferredPort = settings.cohereLocalPort
        let modelID = CohereSecurityValidator.validatedModelID(settings.cohereModelID)
        let shouldAutoStart = settings.autoStartLocalCohere

        prewarmTask = Task { [weak self] in
            guard let self else { return }
            defer { self.prewarmTask = nil }

            if let port = await self.findRunningLocalPort(preferredPort: preferredPort) {
                guard !Task.isCancelled else { return }
                self.cachedLocalPort = port
                self.activeStatusTag = "COHERE 2 NANO • LOCAL"
                self.isFallbackActive = false
                self.lastFallbackReason = nil
                return
            }

            guard shouldAutoStart, !Task.isCancelled else { return }
            if let startedURL = await self.serverManager.ensureRunning(
                preferredPort: preferredPort,
                modelID: modelID,
                timeoutSeconds: 20.0
            ) {
                guard !Task.isCancelled else { return }
                self.cachedLocalPort = startedURL.port ?? self.serverManager.activePort
                self.reportCohereSuccess()
                self.activeStatusTag = "COHERE 2 NANO • LOCAL"
                self.isFallbackActive = false
                self.lastFallbackReason = nil
            }
        }
    }

    // MARK: - Private Resolution Helpers

    private func resolveLocalCohere(
        settings: AppSettings,
        waitForLocalStartup: Bool
    ) async -> ResolvedASREngine {
        let modelID = CohereSecurityValidator.validatedModelID(settings.cohereModelID)

        if let openUntil = circuitBreakerOpenUntil {
            let remaining = openUntil.timeIntervalSince(now())
            if remaining > 0 {
                let seconds = Int(ceil(remaining))
                let reason = "ローカルサーバー連続失敗のため一時スキップ中（残り\(seconds)秒）"
                return resolveLocalFallback(settings: settings, modelID: modelID, customReason: reason)
            } else {
                circuitBreakerOpenUntil = nil
                consecutiveLocalFailures = 0
            }
        }

        // 既に稼働中のローカルサーバー（相乗り含む）を確認
        if let port = await findRunningLocalPort(preferredPort: settings.cohereLocalPort),
           let endpointURL = CohereTranscribeClient.transcriptionURL(port: port) {
            cachedLocalPort = port
            let config = CohereTranscribeConfig(
                endpointURL: endpointURL,
                modelID: modelID,
                apiKey: "",
                languageCode: settings.language.iso639Code
            )
            return applyResolution(.cohereLocal(config))
        }

        // 自動起動が有効なら起動を試みる
        if settings.autoStartLocalCohere {
            let timeoutSeconds: TimeInterval = waitForLocalStartup ? 20.0 : 4.0
            if let startedURL = await serverManager.ensureRunning(
                preferredPort: settings.cohereLocalPort,
                modelID: modelID,
                timeoutSeconds: timeoutSeconds
            ) {
                cachedLocalPort = startedURL.port ?? serverManager.activePort
                reportCohereSuccess()
                let config = CohereTranscribeConfig(
                    endpointURL: startedURL,
                    modelID: modelID,
                    apiKey: "",
                    languageCode: settings.language.iso639Code
                )
                return applyResolution(.cohereLocal(config))
            }
        }

        cachedLocalPort = nil
        return resolveLocalFallback(settings: settings, modelID: modelID, customReason: nil)
    }

    private func resolveLocalFallback(
        settings: AppSettings,
        modelID: String,
        customReason: String?
    ) -> ResolvedASREngine {
        let trimmedCredential = settings.cohereCredential.trimmingCharacters(in: .whitespacesAndNewlines)

        // クラウドフォールバック明示許可 + 認証トークンあり
        if settings.allowCloudFallback && !trimmedCredential.isEmpty {
            let config = CohereTranscribeConfig(
                endpointURL: CohereTranscribeConfig.officialAPIEndpoint,
                modelID: modelID,
                apiKey: trimmedCredential,
                languageCode: settings.language.iso639Code
            )
            let notice = customReason.map { "\($0)のため Cohere API へ切替" }
                ?? "ローカル未接続のため Cohere API へ切替"
            return applyResolution(.cohereAPI(config, fallbackNotice: notice))
        }

        if settings.autoFallbackToAppleSpeech {
            let notice = customReason.map { "\($0)のため Apple 純正へ自動フォールバック" }
                ?? "ローカル未接続のため Apple 純正へ自動フォールバック"
            return applyResolution(.appleSpeech(fallbackNotice: notice))
        }

        let disabledNotice = customReason.map {
            "\($0)（フォールバック無効のため Apple 純正で待機）"
        } ?? "ローカル Cohere 未接続（Apple 純正へ安全退避）"
        return applyResolution(.appleSpeech(fallbackNotice: disabledNotice))
    }

    private func resolveCloudCohere(settings: AppSettings) -> ResolvedASREngine {
        let modelID = CohereSecurityValidator.validatedModelID(settings.cohereModelID)
        let trimmedCredential = settings.cohereCredential.trimmingCharacters(in: .whitespacesAndNewlines)

        if !trimmedCredential.isEmpty {
            let config = CohereTranscribeConfig(
                endpointURL: CohereTranscribeConfig.officialAPIEndpoint,
                modelID: modelID,
                apiKey: trimmedCredential,
                languageCode: settings.language.iso639Code
            )
            return applyResolution(.cohereAPI(config, fallbackNotice: nil))
        }

        return applyResolution(
            .appleSpeech(fallbackNotice: "Cohere 認証トークン未設定のため Apple 純正へ自動フォールバック")
        )
    }

    @discardableResult
    private func applyResolution(_ resolved: ResolvedASREngine) -> ResolvedASREngine {
        activeStatusTag = resolved.consoleTag
        isFallbackActive = resolved.fallbackNotice != nil
        lastFallbackReason = resolved.fallbackNotice
        return resolved
    }

    private func findRunningLocalPort(preferredPort: Int) async -> Int? {
        var ports: [Int] = []
        if let cached = cachedLocalPort {
            ports.append(cached)
        }
        let safePreferred = CohereSecurityValidator.validatedPort(preferredPort)
        if !ports.contains(safePreferred) {
            ports.append(safePreferred)
        }
        for port in ports {
            if let base = CohereTranscribeClient.baseURL(port: port),
               await CohereTranscribeClient.probeServer(baseURL: base, timeout: 0.6) {
                return port
            }
        }
        return nil
    }
}
