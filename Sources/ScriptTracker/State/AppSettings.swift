import Combine
import Foundation

@MainActor
public final class AppSettings: ObservableObject {
    public static let fontSizeRange: ClosedRange<Double> = 18...56
    public static let editorFontSizeRange: ClosedRange<Double> = 12...32
    public static let lineSpacingRange: ClosedRange<Double> = 4...32
    public static let maxCharsPerLineRange: ClosedRange<Double> = 14...40
    public static let overlayOpacityRange: ClosedRange<Double> = 0.45...1.0
    public static let targetDurationMinutesRange: ClosedRange<Double> = 1...60

    public enum Defaults {
        public static let fontSize: Double = 30
        public static let editorFontSize: Double = 15.5
        static let lineSpacing: Double = 14
        static let maxCharsPerLine: Double = 22
        static let language: ScriptLanguage = .japanese
        static let theme: HighlightTheme = .purple
        static let speechEngine: SpeechEngineType = .appleSpeech
        static let cohereModelID: String = "cohere-transcribe-2.0-nano"
        static let cohereLocalPort: Int = 8000
        static let cohereCredential: String = ""
        static let autoStartLocalCohere: Bool = true
        static let autoFallbackToAppleSpeech: Bool = true
        static let allowCloudFallback: Bool = false
        static let preferOnDevice: Bool = false
        static let autoScrollEnabled: Bool = true
        static let overlayOpacity: Double = 0.90
        static let showSidebar: Bool = true
        static let showRecognizedTranscript: Bool = true
        static let targetDurationMinutes: Double = 5.0
        static let enableTimerSoundAlert: Bool = false
        static let mirrorMode: Bool = false
        static let recordingRetentionPolicy: RecordingRetentionPolicy = .keepSevenDays
        static let hudPlacementPreset: HUDPlacementPreset = .standard
        static let autoAdvanceSlidesOnCue: Bool = false
        static let strictOnDeviceMode: Bool = false
        static let isInterviewCueMode: Bool = false
        static let hudClickThroughEnabled: Bool = false
        static let hideAllWindowsFromCapture: Bool = true
        public static let hasCompletedOnboardingTutorial: Bool = false
        public static let autoCheckForUpdates: Bool = true
        public static let installUpdatesOnQuit: Bool = false
        public static let skippedUpdateTag: String = ""
    }

    private enum Keys {
        static let fontSize = "scriptTracker.settings.fontSize"
        static let editorFontSize = "scriptTracker.settings.editorFontSize"
        static let lineSpacing = "scriptTracker.settings.lineSpacing"
        static let maxCharsPerLine = "scriptTracker.settings.maxCharsPerLine"
        static let language = "scriptTracker.settings.language"
        static let theme = "scriptTracker.settings.theme.v2"
        static let speechEngine = "scriptTracker.settings.speechEngine"
        static let cohereModelID = "scriptTracker.settings.cohereModelID"
        static let cohereLocalPort = "scriptTracker.settings.cohereLocalPort"
        static let cohereCredential = "scriptTracker.settings.cohereCredential"
        static let autoStartLocalCohere = "scriptTracker.settings.autoStartLocalCohere"
        static let autoFallbackToAppleSpeech = "scriptTracker.settings.autoFallbackToAppleSpeech"
        static let allowCloudFallback = "scriptTracker.settings.allowCloudFallback"
        static let preferOnDevice = "scriptTracker.settings.preferOnDevice"
        static let autoScrollEnabled = "scriptTracker.settings.autoScrollEnabled"
        static let overlayOpacity = "scriptTracker.settings.overlayOpacity"
        static let showSidebar = "scriptTracker.settings.showSidebar"
        static let showRecognizedTranscript = "scriptTracker.settings.showRecognizedTranscript"
        static let targetDurationMinutes = "scriptTracker.settings.targetDurationMinutes"
        static let enableTimerSoundAlert = "scriptTracker.settings.enableTimerSoundAlert"
        static let mirrorMode = "scriptTracker.settings.mirrorMode"
        static let recordingRetentionPolicy = "scriptTracker.settings.recordingRetentionPolicy"
        static let hudPlacementPreset = "scriptTracker.settings.hudPlacementPreset"
        static let autoAdvanceSlidesOnCue = "scriptTracker.settings.autoAdvanceSlidesOnCue"
        static let strictOnDeviceMode = "scriptTracker.settings.strictOnDeviceMode"
        static let isInterviewCueMode = "scriptTracker.settings.isInterviewCueMode"
        static let hudClickThroughEnabled = "scriptTracker.settings.hudClickThroughEnabled"
        static let hideAllWindowsFromCapture = "scriptTracker.settings.hideAllWindowsFromCapture"
        static let hasCompletedOnboardingTutorial = "scriptTracker.settings.hasCompletedOnboardingTutorial"
        static let autoCheckForUpdates = "scriptTracker.settings.autoCheckForUpdates"
        static let installUpdatesOnQuit = "scriptTracker.settings.installUpdatesOnQuit"
        static let skippedUpdateTag = "scriptTracker.settings.skippedUpdateTag"
    }

    private let userDefaults: UserDefaults
    private var isRestoring = false

    @Published public var fontSize: Double {
        didSet {
            let clamped = Self.clamp(fontSize, to: Self.fontSizeRange)
            if clamped != fontSize { fontSize = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.fontSize)
        }
    }

    @Published public var editorFontSize: Double {
        didSet {
            let clamped = Self.clamp(editorFontSize, to: Self.editorFontSizeRange)
            if clamped != editorFontSize { editorFontSize = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.editorFontSize)
        }
    }

    @Published public var lineSpacing: Double {
        didSet {
            let clamped = Self.clamp(lineSpacing, to: Self.lineSpacingRange)
            if clamped != lineSpacing { lineSpacing = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.lineSpacing)
        }
    }

    @Published public var maxCharsPerLine: Double {
        didSet {
            let clamped = Self.clamp(maxCharsPerLine, to: Self.maxCharsPerLineRange)
            if clamped != maxCharsPerLine { maxCharsPerLine = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.maxCharsPerLine)
        }
    }

    @Published public var language: ScriptLanguage {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(language.rawValue, forKey: Keys.language)
        }
    }

    @Published public var theme: HighlightTheme {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(theme.rawValue, forKey: Keys.theme)
        }
    }

    @Published public var speechEngine: SpeechEngineType {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(speechEngine.rawValue, forKey: Keys.speechEngine)
        }
    }

    @Published public var cohereModelID: String {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(cohereModelID, forKey: Keys.cohereModelID)
        }
    }

    @Published public var cohereLocalPort: Int {
        didSet {
            let clamped = min(max(cohereLocalPort, 1024), 65535)
            if clamped != cohereLocalPort { cohereLocalPort = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.cohereLocalPort)
        }
    }

    @Published public var cohereCredential: String {
        didSet {
            guard !isRestoring else { return }
            KeychainCredentialStore.save(cohereCredential)
        }
    }

    @Published public var autoStartLocalCohere: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(autoStartLocalCohere, forKey: Keys.autoStartLocalCohere)
        }
    }

    @Published public var autoFallbackToAppleSpeech: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(autoFallbackToAppleSpeech, forKey: Keys.autoFallbackToAppleSpeech)
        }
    }

    @Published public var allowCloudFallback: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(allowCloudFallback, forKey: Keys.allowCloudFallback)
        }
    }

    @Published public var preferOnDevice: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(preferOnDevice, forKey: Keys.preferOnDevice)
        }
    }

    @Published public var autoScrollEnabled: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(autoScrollEnabled, forKey: Keys.autoScrollEnabled)
        }
    }

    @Published public var overlayOpacity: Double {
        didSet {
            let clamped = Self.clamp(overlayOpacity, to: Self.overlayOpacityRange)
            if clamped != overlayOpacity { overlayOpacity = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.overlayOpacity)
        }
    }

    @Published public var showSidebar: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(showSidebar, forKey: Keys.showSidebar)
        }
    }

    @Published public var showRecognizedTranscript: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(showRecognizedTranscript, forKey: Keys.showRecognizedTranscript)
        }
    }

    @Published public var targetDurationMinutes: Double {
        didSet {
            let clamped = Self.clamp(targetDurationMinutes, to: Self.targetDurationMinutesRange)
            if clamped != targetDurationMinutes { targetDurationMinutes = clamped; return }
            guard !isRestoring else { return }
            userDefaults.set(clamped, forKey: Keys.targetDurationMinutes)
        }
    }

    @Published public var enableTimerSoundAlert: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(enableTimerSoundAlert, forKey: Keys.enableTimerSoundAlert)
        }
    }

    @Published public var mirrorMode: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(mirrorMode, forKey: Keys.mirrorMode)
        }
    }

    @Published public var recordingRetentionPolicy: RecordingRetentionPolicy {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(recordingRetentionPolicy.rawValue, forKey: Keys.recordingRetentionPolicy)
        }
    }

    @Published public var hudPlacementPreset: HUDPlacementPreset {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(hudPlacementPreset.rawValue, forKey: Keys.hudPlacementPreset)
        }
    }

    @Published public var autoAdvanceSlidesOnCue: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(autoAdvanceSlidesOnCue, forKey: Keys.autoAdvanceSlidesOnCue)
        }
    }

    @Published public var strictOnDeviceMode: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(strictOnDeviceMode, forKey: Keys.strictOnDeviceMode)
        }
    }

    @Published public var isInterviewCueMode: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(isInterviewCueMode, forKey: Keys.isInterviewCueMode)
        }
    }

    @Published public var hudClickThroughEnabled: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(hudClickThroughEnabled, forKey: Keys.hudClickThroughEnabled)
        }
    }

    @Published public var hideAllWindowsFromCapture: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(hideAllWindowsFromCapture, forKey: Keys.hideAllWindowsFromCapture)
        }
    }

    @Published public var hasCompletedOnboardingTutorial: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(hasCompletedOnboardingTutorial, forKey: Keys.hasCompletedOnboardingTutorial)
        }
    }

    @Published public var autoCheckForUpdates: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(autoCheckForUpdates, forKey: Keys.autoCheckForUpdates)
        }
    }

    @Published public var installUpdatesOnQuit: Bool {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(installUpdatesOnQuit, forKey: Keys.installUpdatesOnQuit)
        }
    }

    @Published public var skippedUpdateTag: String {
        didSet {
            guard !isRestoring else { return }
            userDefaults.set(skippedUpdateTag, forKey: Keys.skippedUpdateTag)
        }
    }

    public var localCohereEndpointURL: URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "localhost"
        components.port = cohereLocalPort
        components.path = "/v1/audio/transcriptions"
        return components.url
    }

    public convenience init() {
        self.init(userDefaults: .standard)
    }

    public convenience init(userDefaults: UserDefaults) {
        self.init(userDefaults: userDefaults, loadCredential: KeychainCredentialStore.migrateFromUserDefaultsIfNeeded)
    }

    init(userDefaults: UserDefaults, loadCredential: (UserDefaults, String) -> String) {
        self.userDefaults = userDefaults
        self.isRestoring = true

        let storedFontSize = (userDefaults.object(forKey: Keys.fontSize) as? Double) ?? Defaults.fontSize
        let storedEditorFontSize = (userDefaults.object(forKey: Keys.editorFontSize) as? Double) ?? Defaults.editorFontSize
        let storedLineSpacing = (userDefaults.object(forKey: Keys.lineSpacing) as? Double) ?? Defaults.lineSpacing
        let storedMaxChars = (userDefaults.object(forKey: Keys.maxCharsPerLine) as? Double) ?? Defaults.maxCharsPerLine
        let storedOpacity = (userDefaults.object(forKey: Keys.overlayOpacity) as? Double) ?? Defaults.overlayOpacity
        let storedDuration = (userDefaults.object(forKey: Keys.targetDurationMinutes) as? Double) ?? Defaults.targetDurationMinutes
        let storedPort = (userDefaults.object(forKey: Keys.cohereLocalPort) as? Int) ?? Defaults.cohereLocalPort

        self.fontSize = Self.clamp(storedFontSize, to: Self.fontSizeRange)
        self.editorFontSize = Self.clamp(storedEditorFontSize, to: Self.editorFontSizeRange)
        self.lineSpacing = Self.clamp(storedLineSpacing, to: Self.lineSpacingRange)
        self.maxCharsPerLine = Self.clamp(storedMaxChars, to: Self.maxCharsPerLineRange)
        self.language = userDefaults.string(forKey: Keys.language)
            .flatMap(ScriptLanguage.init(rawValue:)) ?? Defaults.language
        self.theme = userDefaults.string(forKey: Keys.theme)
            .flatMap(HighlightTheme.init(rawValue:)) ?? Defaults.theme
        self.speechEngine = userDefaults.string(forKey: Keys.speechEngine)
            .flatMap(SpeechEngineType.init(rawValue:)) ?? Defaults.speechEngine
        self.cohereModelID = userDefaults.string(forKey: Keys.cohereModelID) ?? Defaults.cohereModelID
        self.cohereLocalPort = min(max(storedPort, 1024), 65535)
        self.cohereCredential = loadCredential(userDefaults, Keys.cohereCredential)
        self.autoStartLocalCohere = (userDefaults.object(forKey: Keys.autoStartLocalCohere) as? Bool) ?? Defaults.autoStartLocalCohere
        self.autoFallbackToAppleSpeech = (userDefaults.object(forKey: Keys.autoFallbackToAppleSpeech) as? Bool) ?? Defaults.autoFallbackToAppleSpeech
        self.allowCloudFallback = (userDefaults.object(forKey: Keys.allowCloudFallback) as? Bool) ?? Defaults.allowCloudFallback
        self.preferOnDevice = (userDefaults.object(forKey: Keys.preferOnDevice) as? Bool) ?? Defaults.preferOnDevice
        self.autoScrollEnabled = (userDefaults.object(forKey: Keys.autoScrollEnabled) as? Bool) ?? Defaults.autoScrollEnabled
        self.overlayOpacity = Self.clamp(storedOpacity, to: Self.overlayOpacityRange)
        self.showSidebar = (userDefaults.object(forKey: Keys.showSidebar) as? Bool) ?? Defaults.showSidebar
        self.showRecognizedTranscript = (userDefaults.object(forKey: Keys.showRecognizedTranscript) as? Bool) ?? Defaults.showRecognizedTranscript
        self.targetDurationMinutes = Self.clamp(storedDuration, to: Self.targetDurationMinutesRange)
        self.enableTimerSoundAlert = (userDefaults.object(forKey: Keys.enableTimerSoundAlert) as? Bool) ?? Defaults.enableTimerSoundAlert
        self.mirrorMode = (userDefaults.object(forKey: Keys.mirrorMode) as? Bool) ?? Defaults.mirrorMode
        self.recordingRetentionPolicy = userDefaults.string(forKey: Keys.recordingRetentionPolicy)
            .flatMap(RecordingRetentionPolicy.init(rawValue:)) ?? Defaults.recordingRetentionPolicy
        self.hudPlacementPreset = userDefaults.string(forKey: Keys.hudPlacementPreset)
            .flatMap(HUDPlacementPreset.init(rawValue:)) ?? Defaults.hudPlacementPreset
        self.autoAdvanceSlidesOnCue = (userDefaults.object(forKey: Keys.autoAdvanceSlidesOnCue) as? Bool) ?? Defaults.autoAdvanceSlidesOnCue
        self.strictOnDeviceMode = (userDefaults.object(forKey: Keys.strictOnDeviceMode) as? Bool) ?? Defaults.strictOnDeviceMode
        self.isInterviewCueMode = (userDefaults.object(forKey: Keys.isInterviewCueMode) as? Bool) ?? Defaults.isInterviewCueMode
        self.hudClickThroughEnabled = (userDefaults.object(forKey: Keys.hudClickThroughEnabled) as? Bool) ?? Defaults.hudClickThroughEnabled
        self.hideAllWindowsFromCapture = (userDefaults.object(forKey: Keys.hideAllWindowsFromCapture) as? Bool) ?? Defaults.hideAllWindowsFromCapture
        self.hasCompletedOnboardingTutorial = (userDefaults.object(forKey: Keys.hasCompletedOnboardingTutorial) as? Bool) ?? Defaults.hasCompletedOnboardingTutorial
        self.autoCheckForUpdates = (userDefaults.object(forKey: Keys.autoCheckForUpdates) as? Bool) ?? Defaults.autoCheckForUpdates
        self.installUpdatesOnQuit = (userDefaults.object(forKey: Keys.installUpdatesOnQuit) as? Bool) ?? Defaults.installUpdatesOnQuit
        self.skippedUpdateTag = userDefaults.string(forKey: Keys.skippedUpdateTag) ?? Defaults.skippedUpdateTag

        self.isRestoring = false
    }

    public func resetToDefaults() {
        fontSize = Defaults.fontSize
        editorFontSize = Defaults.editorFontSize
        lineSpacing = Defaults.lineSpacing
        maxCharsPerLine = Defaults.maxCharsPerLine
        language = Defaults.language
        theme = Defaults.theme
        speechEngine = Defaults.speechEngine
        cohereModelID = Defaults.cohereModelID
        cohereLocalPort = Defaults.cohereLocalPort
        autoStartLocalCohere = Defaults.autoStartLocalCohere
        autoFallbackToAppleSpeech = Defaults.autoFallbackToAppleSpeech
        allowCloudFallback = Defaults.allowCloudFallback
        preferOnDevice = Defaults.preferOnDevice
        autoScrollEnabled = Defaults.autoScrollEnabled
        overlayOpacity = Defaults.overlayOpacity
        showSidebar = Defaults.showSidebar
        showRecognizedTranscript = Defaults.showRecognizedTranscript
        targetDurationMinutes = Defaults.targetDurationMinutes
        enableTimerSoundAlert = Defaults.enableTimerSoundAlert
        mirrorMode = Defaults.mirrorMode
        recordingRetentionPolicy = Defaults.recordingRetentionPolicy
        hudPlacementPreset = Defaults.hudPlacementPreset
        autoAdvanceSlidesOnCue = Defaults.autoAdvanceSlidesOnCue
        strictOnDeviceMode = Defaults.strictOnDeviceMode
        isInterviewCueMode = Defaults.isInterviewCueMode
        hudClickThroughEnabled = Defaults.hudClickThroughEnabled
        hideAllWindowsFromCapture = Defaults.hideAllWindowsFromCapture
        autoCheckForUpdates = Defaults.autoCheckForUpdates
        installUpdatesOnQuit = Defaults.installUpdatesOnQuit
        skippedUpdateTag = Defaults.skippedUpdateTag
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}
