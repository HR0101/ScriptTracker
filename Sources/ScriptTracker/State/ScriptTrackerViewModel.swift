import AppKit
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public final class ScriptTrackerViewModel: ObservableObject {
    public let settings: AppSettings
    public let speechService: SpeechRecognitionService
    public let library: ScriptLibraryStore
    public let rehearsalHistory: RehearsalHistoryStore
    public let audioDevices: AudioDeviceManager
    public let asrCoordinator: ASREngineCoordinator
    public let displayMonitor: DisplayMirroringMonitor
    public let director: PresentationDirectorService
    public let qaStore: QACardStore
    public let knowledgeStore: SessionKnowledgeStore
    public let pronunciationStore: PronunciationDictionaryStore
    public let interviewEngine: InterviewCueEngine
    public let windowPrivacyGuard: WindowPrivacyGuard
    public let tutorialController: OnboardingTutorialController
    public let updateManager: AppUpdateManager
    let voiceTranscription = FullAudioTranscriptionService()

    public var activeEngineTag: String {
        if settings.strictOnDeviceMode { return "APPLE ON-DEVICE ONLY" }
        return asrCoordinator.activeStatusTag
    }

    @Published public var currentTitle: String = ""
    @Published public var rawScript: String = ""
    @Published public var parsedScript: ParsedScript = .empty
    @Published public private(set) var scriptRevision: Int = 0
    @Published public private(set) var interviewRevision: Int = 0
    @Published var externalFileConflict: ScriptLibraryStore.ExternalFileConflict?
    @Published public var currentTokenIndex: Int = 0
    @Published public var currentSentenceIndex: Int = 0
    @Published public var matchConfidence: Double = 0
    @Published public var isEditing: Bool = false {
        didSet {
            if isFindBarPresented {
                if !isEditing {
                    isReplaceBarExpanded = false
                }
                refreshFindMatches()
            }
        }
    }
    @Published public var isShowingInspector: Bool = true
    @Published public var isZenMode: Bool = false
    @Published public var isFloatingOverlayVisible: Bool = false
    @Published public var isShowingVoiceTranscriber: Bool = false
    @Published public var isShowingPreflight: Bool = false
    @Published public var isShowingQADrawer: Bool = false
    @Published public var activeCoachReport: SpeechCoachReport?
    @Published public var isDemoRunning: Bool = false
    @Published public var isCountdownRunning: Bool = false
    @Published public var metrics: PresentationPaceMetrics = .zero
    @Published public var recognizedTail: String = ""
    @Published public var audioLevel: Float = 0
    @Published public var trackingState: TrackingState = .idle
    @Published public var errorMessage: String?
    @Published public var toastEvent: ElasticToastEvent?

    // MARK: - Find & Replace / Sidebar Focus State
    @Published public var isFindBarPresented: Bool = false
    @Published public var isReplaceBarExpanded: Bool = false
    @Published public var findQuery: String = "" {
        didSet {
            if isFindBarPresented {
                refreshFindMatches()
            }
        }
    }
    @Published public var replaceQuery: String = ""
    @Published public var findCaseSensitive: Bool = false {
        didSet {
            if isFindBarPresented {
                refreshFindMatches()
            }
        }
    }
    @Published public var findUseRegex: Bool = false {
        didSet {
            if isFindBarPresented {
                refreshFindMatches()
            }
        }
    }
    @Published public var findMatches: [TextSearchMatch] = []
    @Published public var activeFindMatchIndex: Int? = nil
    @Published public var findErrorMessage: String? = nil
    @Published public var findFocusTrigger: Int = 0
    @Published public var sidebarSearchFocusTrigger: Int = 0
    @Published public var teleprompterMatchedTokenIDs: Set<Int> = []
    @Published public var teleprompterActiveTokenID: Int? = nil
    private var orderedTeleprompterMatchTokenIDs: [Int] = []

    public var onOverlayVisibilityChanged: ((Bool) -> Void)?
    public var onSnapHUDToNotch: (() -> Void)?

    public var isTimerActive: Bool {
        trackingState.isListening || isDemoRunning || isCountdownRunning
    }

    public var saveStatusLabel: String {
        library.saveStatus.displayLabel
    }

    public var linkedFileName: String? {
        guard let path = library.selectedScript?.linkedFilePath, !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    public var currentSentence: ScriptSentence? {
        guard currentSentenceIndex >= 0, currentSentenceIndex < parsedScript.sentences.count else { return nil }
        return parsedScript.sentences[currentSentenceIndex]
    }

    public var previousSentenceItem: ScriptSentence? {
        let prev = currentSentenceIndex - 1
        guard prev >= 0, prev < parsedScript.sentences.count else { return nil }
        return parsedScript.sentences[prev]
    }

    public var nextSentenceItem: ScriptSentence? {
        let next = currentSentenceIndex + 1
        guard next >= 0, next < parsedScript.sentences.count else { return nil }
        return parsedScript.sentences[next]
    }

    private let aligner = ScriptAligner()
    private var cancellables = Set<AnyCancellable>()
    private var demoTask: Task<Void, Never>?
    private var reparseDebounceTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var elapsedTime: TimeInterval = 0
    private var hasPlayedOvertimeAlert: Bool = false
    private var sectionElapsedMap: [String: TimeInterval] = [:]
    private var isSyncingFromLibrary = false
    private static let pendingRehearsalSaveMessage = "リハーサル履歴を保存できませんでした。「履歴」を開いて再試行してください。"

    public init(
        settings: AppSettings? = nil,
        speechService: SpeechRecognitionService? = nil,
        library: ScriptLibraryStore? = nil,
        rehearsalHistory: RehearsalHistoryStore? = nil,
        audioDevices: AudioDeviceManager? = nil,
        asrCoordinator: ASREngineCoordinator? = nil,
        displayMonitor: DisplayMirroringMonitor? = nil,
        director: PresentationDirectorService? = nil,
        qaStore: QACardStore? = nil,
        knowledgeStore: SessionKnowledgeStore? = nil,
        pronunciationStore: PronunciationDictionaryStore? = nil,
        interviewEngine: InterviewCueEngine? = nil,
        windowPrivacyGuard: WindowPrivacyGuard? = nil,
        tutorialController: OnboardingTutorialController? = nil,
        updateManager: AppUpdateManager? = nil
    ) {
        let resolvedSettings = settings ?? AppSettings()
        self.settings = resolvedSettings
        self.speechService = speechService ?? SpeechRecognitionService()
        self.library = library ?? ScriptLibraryStore()
        self.rehearsalHistory = rehearsalHistory ?? RehearsalHistoryStore()
        self.audioDevices = audioDevices ?? AudioDeviceManager()
        self.asrCoordinator = asrCoordinator ?? ASREngineCoordinator()
        self.displayMonitor = displayMonitor ?? DisplayMirroringMonitor()
        self.director = director ?? PresentationDirectorService()
        self.qaStore = qaStore ?? QACardStore()
        self.knowledgeStore = knowledgeStore ?? SessionKnowledgeStore()
        self.pronunciationStore = pronunciationStore ?? PronunciationDictionaryStore()
        self.interviewEngine = interviewEngine ?? InterviewCueEngine()
        self.windowPrivacyGuard = windowPrivacyGuard ?? WindowPrivacyGuard(enabled: resolvedSettings.hideAllWindowsFromCapture)
        self.tutorialController = tutorialController ?? OnboardingTutorialController()
        self.updateManager = updateManager ?? AppUpdateManager()

        self.tutorialController.onCompleteOrSkip = { [weak resolvedSettings] in
            resolvedSettings?.hasCompletedOnboardingTutorial = true
        }

        if let initial = self.library.selectedScript ?? self.library.sortedItems.first {
            loadLibraryItemIntoEditor(initial)
        } else {
            let created = self.library.createNewScript(
                title: SampleScripts.defaultScript.title,
                content: SampleScripts.defaultScript.content,
                language: SampleScripts.defaultScript.language,
                targetMinutes: SampleScripts.defaultScript.targetMinutes
            )
            loadLibraryItemIntoEditor(created)
        }

        bindSpeechService()
        bindSettings()
        bindLibrarySaveStatus()
        bindDirector()
        startPaceTimer()
    }

    deinit {
        demoTask?.cancel()
        reparseDebounceTask?.cancel()
        toastDismissTask?.cancel()
    }

    public func showToast(_ message: String, icon: String = "checkmark.circle.fill", tint: Color? = nil) {
        toastDismissTask?.cancel()
        let color = tint ?? settings.theme.accentColor
        toastEvent = ElasticToastEvent(message: message, icon: icon, tint: color)
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2200))
            guard !Task.isCancelled, let self else { return }
            self.toastEvent = nil
        }
    }

    private func bindLibrarySaveStatus() {
        library.$saveStatus
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        rehearsalHistory.$hasUnsavedRecords
            .filter { !$0 }
            .sink { [weak self] _ in
                guard self?.errorMessage == Self.pendingRehearsalSaveMessage else { return }
                self?.errorMessage = nil
            }
            .store(in: &cancellables)

        asrCoordinator.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        asrCoordinator.serverManager.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        tutorialController.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        updateManager.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        asrCoordinator.syncIdleTag(for: settings.speechEngine)
    }

    public func replayOnboardingTutorial() {
        settings.showSidebar = true
        if isZenMode {
            isZenMode = false
        }
        tutorialController.startTour()
    }

    public func checkForUpdates(userInitiated: Bool) async {
        guard userInitiated || settings.autoCheckForUpdates else { return }
        await updateManager.checkForUpdates(
            userInitiated: userInitiated,
            skippedTag: userInitiated ? "" : settings.skippedUpdateTag
        )
        if !userInitiated {
            if settings.autoCheckForUpdates, case .available(let info) = updateManager.state {
                await updateManager.downloadAndVerifyUpdate(info)
            }
            return
        }
        switch updateManager.state {
        case .available, .downloading, .verifying, .readyToInstall:
            updateManager.isShowingUpdateSheet = true
        case .upToDate(let current):
            showToast("ScriptTracker v\(current) は最新です", icon: "checkmark.circle.fill", tint: StudioPalette.signalEmerald)
        case .failed(let message):
            showToast(message, icon: "exclamationmark.triangle.fill", tint: StudioPalette.signalAmber)
        default:
            break
        }
    }

    public func skipUpdateTag(_ tag: String) {
        settings.skippedUpdateTag = tag
        updateManager.dismissAvailableBanner()
    }

    private func bindSpeechService() {
        speechService.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] state in
                self?.trackingState = state
            }
            .store(in: &cancellables)

        speechService.$audioLevel
            .receive(on: RunLoop.main)
            .sink { [weak self] level in
                guard let self, !self.isDemoRunning else { return }
                self.audioLevel = level
            }
            .store(in: &cancellables)

        speechService.$errorMessage
            .receive(on: RunLoop.main)
            .sink { [weak self] message in
                self?.errorMessage = message
            }
            .store(in: &cancellables)

        speechService.onTranscriptUpdate = { [weak self] recognizedText, isFinal in
            self?.handleTranscriptUpdate(recognizedText: recognizedText, isFinal: isFinal)
        }

        speechService.onCohereChunkResult = { [weak self] succeeded, reason in
            guard let self else { return }
            if succeeded {
                self.asrCoordinator.reportCohereSuccess()
            } else {
                _ = self.asrCoordinator.reportCohereFailure(reason ?? "Cohere 応答エラー")
            }
        }

        speechService.onRuntimeFallbackToApple = { [weak self] reason in
            guard let self else { return }
            self.asrCoordinator.markRuntimeFallback(reason: reason)
            self.showToast(reason, icon: "exclamationmark.triangle.fill", tint: StudioPalette.signalAmber)
        }
    }

    private func bindSettings() {
        settings.$language
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] newLanguage in
                guard let self else { return }
                self.reparseScript()
                if !self.isSyncingFromLibrary {
                    self.library.updateCurrentScript(language: newLanguage)
                }
                if self.trackingState.isListening {
                    self.speechService.updateLanguage(newLanguage)
                }
            }
            .store(in: &cancellables)

        settings.$targetDurationMinutes
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] newMinutes in
                guard let self else { return }
                self.hasPlayedOvertimeAlert = false
                if !self.isSyncingFromLibrary {
                    self.library.updateCurrentScript(targetMinutes: newMinutes)
                }
                self.updateMetrics()
            }
            .store(in: &cancellables)

        settings.$speechEngine
            .dropFirst()
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] newEngine in
                guard let self else { return }
                self.asrCoordinator.resetCircuitBreaker()
                self.asrCoordinator.syncIdleTag(for: newEngine)
                if newEngine == .cohereNanoLocal && self.settings.autoStartLocalCohere {
                    self.asrCoordinator.prewarmIfNeeded(settings: self.settings)
                }
            }
            .store(in: &cancellables)
    }

    private func startPaceTimer() {
        Timer.publish(every: 0.5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self else { return }
                guard self.isTimerActive else { return }
                self.elapsedTime += 0.5
                let secName = self.currentSentence?.sectionTitle ?? "本文"
                self.sectionElapsedMap[secName, default: 0] += 0.5
                self.updateMetrics()
                if self.settings.enableTimerSoundAlert,
                   !self.hasPlayedOvertimeAlert,
                   self.metrics.countdownRemaining <= 0 {
                    self.hasPlayedOvertimeAlert = true
                    NSSound.beep()
                }
            }
            .store(in: &cancellables)
    }

    private func handleTranscriptUpdate(recognizedText: String, isFinal: Bool) {
        recognizedTail = String(recognizedText.suffix(60))
        let now = Date().timeIntervalSinceReferenceDate
        if settings.isInterviewCueMode {
            _ = interviewEngine.ingest(transcript: recognizedText, isFinal: isFinal, at: now)
            interviewRevision &+= 1
        }
        if !knowledgeStore.qaDeckCards.isEmpty {
            knowledgeStore.updatePassiveSuggestions(transcript: recognizedText)
        }
        let result = aligner.update(recognizedText: recognizedText, isFinal: isFinal, at: now)
        applyMatchResult(result)
    }

    private func applyMatchResult(_ result: TrackingMatchResult) {
        let maxToken = max(0, parsedScript.tokens.count - 1)
        let maxSentence = max(0, parsedScript.sentences.count - 1)
        currentTokenIndex = parsedScript.tokens.isEmpty ? 0 : min(max(result.tokenIndex, 0), maxToken)
        currentSentenceIndex = parsedScript.sentences.isEmpty ? 0 : min(max(result.sentenceIndex, 0), maxSentence)
        matchConfidence = result.confidence.isFinite ? result.confidence : 0
        updateMetrics()

        if let sentence = currentSentence {
            let hasSlideCue = ScriptCueParser.extractCues(from: sentence.text).contains { $0.kind == .slide }
            director.triggerSlideAdvanceIfNeeded(
                sentenceID: sentence.id,
                hasSlideCue: hasSlideCue,
                autoAdvanceEnabled: settings.autoAdvanceSlidesOnCue && (trackingState.isListening || isDemoRunning)
            )
        }
    }

    private func bindDirector() {
        director.onToggleListening = { [weak self] in self?.toggleListening() }
        director.onNextSentence = { [weak self] in self?.manualStepForward() }
        director.onPreviousSentence = { [weak self] in self?.manualStepBackward() }
        director.onJumpToNextSlideCue = { [weak self] in self?.jumpToNextSlideCue() }
        director.onToggleQADrawer = { [weak self] in self?.isShowingQADrawer.toggle() }
        director.onTogglePanicHideHUD = { [weak self] in self?.toggleOverlay() }
        director.onManualStepForward = { [weak self] in self?.manualStepForward() }
        director.onManualStepBackward = { [weak self] in self?.manualStepBackward() }
        director.onManualSpaceAction = { [weak self] in self?.manualSpaceAction() }
        director.onManualUndoAction = { [weak self] in self?.undoLastInterviewCheckout() }
        director.isManualFallbackEnabled = { [weak self] in
            guard let self else { return false }
            return !self.isEditing
        }
        director.startLocalMonitoring()
        if director.isAccessibilityTrusted {
            director.startGlobalMonitoring()
        }

        settings.$hideAllWindowsFromCapture
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                self?.windowPrivacyGuard.setProtectionEnabled(enabled)
            }
            .store(in: &cancellables)
    }

    public func setInterviewCueMode(_ enabled: Bool) {
        settings.isInterviewCueMode = enabled
        if enabled {
            settings.strictOnDeviceMode = true
            let parsed = InterviewCueParser.parseDecks(from: rawScript)
            if !parsed.isEmpty {
                interviewEngine.loadDecks(parsed)
            }
            interviewRevision &+= 1
            if !isFloatingOverlayVisible {
                setOverlayVisible(true)
            }
            showToast("要点キューモード（オンデバイス限定）を有効にしました", icon: "checklist.checked", tint: StudioPalette.signalEmerald)
        } else {
            showToast("通常プロンプターHUDへ切り替えました", icon: "text.alignleft")
        }
    }

    public func toggleInterviewCueItem(at index: Int) {
        interviewEngine.toggleItem(at: index, at: Date().timeIntervalSinceReferenceDate)
        interviewRevision &+= 1
    }

    public func undoLastInterviewCheckout() {
        if interviewEngine.undoLastManualOrAutoCheckout(at: Date().timeIntervalSinceReferenceDate) {
            interviewRevision &+= 1
            showToast("直前のチェックアウトを取り消しました", icon: "arrow.uturn.backward")
        }
    }

    public func selectPreviousInterviewDeck() {
        interviewEngine.previousDeck()
        interviewRevision &+= 1
    }

    public func selectNextInterviewDeck() {
        interviewEngine.nextDeck()
        interviewRevision &+= 1
    }

    public func resetCurrentInterviewDeck() {
        interviewEngine.resetActiveDeck()
        interviewRevision &+= 1
    }

    public func manualStepForward() {
        let now = Date().timeIntervalSinceReferenceDate
        if settings.isInterviewCueMode {
            interviewEngine.moveFocus(by: 1, at: now)
            interviewRevision &+= 1
        } else {
            aligner.registerManualOverride(until: now + 2.0)
            nextSentence()
        }
    }

    public func manualStepBackward() {
        let now = Date().timeIntervalSinceReferenceDate
        if settings.isInterviewCueMode {
            interviewEngine.moveFocus(by: -1, at: now)
            interviewRevision &+= 1
        } else {
            aligner.registerManualOverride(until: now + 2.0)
            previousSentence()
        }
    }

    public func manualSpaceAction() {
        let now = Date().timeIntervalSinceReferenceDate
        if settings.isInterviewCueMode {
            interviewEngine.toggleFocusedItem(at: now)
            interviewRevision &+= 1
        } else {
            toggleListening()
        }
    }

    public func purgeAllEphemeralSpeechCaches() {
        recognizedTail = ""
        speechService.purgeEphemeralCache()
    }

    public func jumpToNextSlideCue() {
        let sentences = parsedScript.sentences
        guard !sentences.isEmpty else { return }
        let start = min(currentSentenceIndex + 1, sentences.count)
        if let found = sentences[start...].first(where: { s in
            ScriptCueParser.extractCues(from: s.text).contains { $0.kind == .slide }
        }) {
            jumpToSentence(found.id)
            showToast("次のスライドキューへ移動しました", icon: "rectangle.on.rectangle.angled")
        } else {
            nextSentence()
        }
    }

    public func openSpeechCoachReport(transcript: String, duration: TimeInterval) {
        let report = SpeechDiffAnalyzer.analyze(
            script: parsedScript,
            transcript: transcript,
            durationSeconds: duration
        )
        activeCoachReport = report
    }

    public func importSlideDeckPanel() {
        let panel = NSOpenPanel()
        panel.title = "スライドファイル (.pptx / Marp .md) を選択"
        var types: [UTType] = [.plainText]
        if let pptx = UTType(filenameExtension: "pptx") { types.append(pptx) }
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importSlideDeck(from: url)
    }

    public func importSlideDeck(from url: URL) {
        do {
            let imported: ImportedSlideScript
            if url.pathExtension.lowercased() == "pptx" {
                imported = try SlideDeckImporter.importPPTX(from: url)
            } else {
                let raw = try String(contentsOf: url, encoding: .utf8)
                let title = url.deletingPathExtension().lastPathComponent
                imported = SlideDeckImporter.convertMarpMarkdown(raw, title: title)
            }
            stopListening()
            let item = library.createNewScript(
                title: imported.title,
                content: imported.content,
                language: settings.language,
                targetMinutes: settings.targetDurationMinutes
            )
            loadLibraryItemIntoEditor(item)
            isEditing = false
            showToast("\(imported.sourceDescription) から \(imported.slideCount) スライドを取り込みました", icon: "doc.richtext.fill", tint: StudioPalette.signalEmerald)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func importFromKeynote() {
        do {
            let imported = try SlideDeckImporter.importFromFrontmostKeynote()
            stopListening()
            let item = library.createNewScript(
                title: imported.title,
                content: imported.content,
                language: settings.language,
                targetMinutes: settings.targetDurationMinutes
            )
            loadLibraryItemIntoEditor(item)
            isEditing = false
            showToast("Keynote から \(imported.slideCount) スライドの発表者ノートを取り込みました", icon: "play.rectangle.fill", tint: StudioPalette.signalEmerald)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func updateMetrics() {
        let totalTokens = parsedScript.tokens.count
        let totalSentences = parsedScript.sentences.count
        let clampedTokenIndex = min(max(currentTokenIndex, 0), max(totalTokens - 1, 0))

        let progress: Double = totalTokens == 0
            ? 0
            : min(max(Double(clampedTokenIndex + 1) / Double(totalTokens), 0), 1)

        let totalCharacters = parsedScript.totalCharacters
        let spokenCharacters: Int = totalTokens == 0
            ? 0
            : parsedScript.tokens.prefix(clampedTokenIndex + 1).reduce(0) { $0 + $1.text.count }

        let charactersPerMinute: Double = elapsedTime > 0
            ? (Double(spokenCharacters) / elapsedTime) * 60.0
            : 0

        let remainingCharacters = max(totalCharacters - spokenCharacters, 0)
        let estimatedRemainingTime: TimeInterval
        if charactersPerMinute > 10 {
            estimatedRemainingTime = (Double(remainingCharacters) / charactersPerMinute) * 60.0
        } else {
            estimatedRemainingTime = parsedScript.estimatedTotalDuration * (1.0 - progress)
        }

        let targetDuration = settings.targetDurationMinutes * 60.0
        let countdownRemaining = targetDuration - elapsedTime
        let warningThreshold = min(60.0, targetDuration * 0.2)
        let alertLevel: CountdownAlertLevel
        if countdownRemaining <= 0 {
            alertLevel = .overtime
        } else if countdownRemaining <= warningThreshold {
            alertLevel = .warning
        } else {
            alertLevel = .normal
        }

        metrics = PresentationPaceMetrics(
            elapsedTime: elapsedTime,
            progress: progress,
            charactersPerMinute: charactersPerMinute.isFinite ? charactersPerMinute : 0,
            estimatedRemainingTime: estimatedRemainingTime.isFinite ? max(0, estimatedRemainingTime) : 0,
            currentSentenceIndex: currentSentenceIndex,
            totalSentences: totalSentences,
            countdownRemaining: countdownRemaining.isFinite ? countdownRemaining : 0,
            targetDuration: targetDuration.isFinite ? targetDuration : 0,
            alertLevel: alertLevel
        )
    }

    // MARK: - Script Library & Editing Actions

    private func loadLibraryItemIntoEditor(_ item: SavedScriptItem) {
        reparseDebounceTask?.cancel()
        reparseDebounceTask = nil
        isSyncingFromLibrary = true
        library.selectedScriptID = item.id
        currentTitle = item.title
        rawScript = item.content
        settings.language = item.language
        settings.targetDurationMinutes = item.targetMinutes
        isSyncingFromLibrary = false
        reparseScript()
        resetProgress()
    }

    public func clearSelection() {
        stopListening()
        reparseDebounceTask?.cancel()
        reparseDebounceTask = nil
        isSyncingFromLibrary = true
        library.selectedScriptID = nil
        currentTitle = ""
        rawScript = ""
        isSyncingFromLibrary = false
        reparseScript()
        resetProgress()
    }

    public func flushPendingSave() {
        library.flushPendingSave()
    }

    public func duplicateCurrentScript() {
        library.flushPendingSave()
        guard let currentID = library.selectedScriptID,
              let duplicated = library.duplicate(id: currentID) else {
            return
        }
        selectSavedScript(duplicated)
        showToast("「\(duplicated.title)」を複製しました", icon: "doc.on.doc.fill")
    }

    public func selectSavedScript(_ item: SavedScriptItem) {
        library.flushPendingSave()
        stopListening()
        loadLibraryItemIntoEditor(item)
    }

    public func createNewBlankScript(openEditor: Bool = true) {
        library.flushPendingSave()
        stopListening()
        let item = library.createNewScript(
            title: "新しい発表原稿",
            content: "",
            language: settings.language,
            targetMinutes: settings.targetDurationMinutes
        )
        loadLibraryItemIntoEditor(item)
        if openEditor {
            isEditing = true
        }
        showToast("新規原稿を作成しました", icon: "doc.badge.plus")
    }

    // MARK: - Find & Replace / Sidebar Focus / Zoom

    public func openFindBar(withReplace: Bool) {
        isFindBarPresented = true
        isReplaceBarExpanded = isEditing ? withReplace : false
        findFocusTrigger &+= 1
        refreshFindMatches()
    }

    public func closeFindBar() {
        isFindBarPresented = false
        isReplaceBarExpanded = false
        findErrorMessage = nil
        orderedTeleprompterMatchTokenIDs = []
        teleprompterMatchedTokenIDs = []
        teleprompterActiveTokenID = nil
    }

    public func refreshFindMatches() {
        guard !findQuery.isEmpty else {
            findMatches = []
            activeFindMatchIndex = nil
            findErrorMessage = nil
            orderedTeleprompterMatchTokenIDs = []
            teleprompterMatchedTokenIDs = []
            teleprompterActiveTokenID = nil
            return
        }

        let options = TextSearchOptions(
            isCaseSensitive: findCaseSensitive,
            isRegularExpression: findUseRegex,
            isWidthInsensitive: true
        )

        do {
            let matches = try TextSearchEngine.findMatches(in: rawScript, query: findQuery, options: options)
            findMatches = matches
            findErrorMessage = nil

            if isEditing {
                orderedTeleprompterMatchTokenIDs = []
                teleprompterMatchedTokenIDs = []
                teleprompterActiveTokenID = nil
                if matches.isEmpty {
                    activeFindMatchIndex = nil
                } else if let current = activeFindMatchIndex {
                    activeFindMatchIndex = min(max(0, current), matches.count - 1)
                } else {
                    activeFindMatchIndex = 0
                }
            } else {
                let tokenIDs = try TextSearchEngine.findTeleprompterMatchTokenIDs(
                    in: parsedScript.tokens,
                    query: findQuery,
                    options: options
                )
                orderedTeleprompterMatchTokenIDs = tokenIDs
                teleprompterMatchedTokenIDs = Set(tokenIDs)
                if tokenIDs.isEmpty {
                    activeFindMatchIndex = nil
                    teleprompterActiveTokenID = nil
                } else {
                    let nextIndex = activeFindMatchIndex.map { min(max(0, $0), tokenIDs.count - 1) } ?? 0
                    activeFindMatchIndex = nextIndex
                    teleprompterActiveTokenID = tokenIDs[nextIndex]
                }
            }
        } catch {
            findMatches = []
            activeFindMatchIndex = nil
            orderedTeleprompterMatchTokenIDs = []
            teleprompterMatchedTokenIDs = []
            teleprompterActiveTokenID = nil
            findErrorMessage = error.localizedDescription
        }
    }

    public func findNext() {
        if isEditing {
            activeFindMatchIndex = TextSearchEngine.nextMatchIndex(currentIndex: activeFindMatchIndex, totalCount: findMatches.count)
        } else {
            let nextIndex = TextSearchEngine.nextMatchIndex(currentIndex: activeFindMatchIndex, totalCount: orderedTeleprompterMatchTokenIDs.count)
            activeFindMatchIndex = nextIndex
            teleprompterActiveTokenID = nextIndex.map { orderedTeleprompterMatchTokenIDs[$0] }
        }
    }

    public func findPrevious() {
        if isEditing {
            activeFindMatchIndex = TextSearchEngine.previousMatchIndex(currentIndex: activeFindMatchIndex, totalCount: findMatches.count)
        } else {
            let prevIndex = TextSearchEngine.previousMatchIndex(currentIndex: activeFindMatchIndex, totalCount: orderedTeleprompterMatchTokenIDs.count)
            activeFindMatchIndex = prevIndex
            teleprompterActiveTokenID = prevIndex.map { orderedTeleprompterMatchTokenIDs[$0] }
        }
    }

    public var activeFindMatchSectionTitle: String? {
        guard isEditing, let idx = activeFindMatchIndex, idx >= 0, idx < findMatches.count else {
            return nil
        }
        return findMatches[idx].sectionTitle
    }

    public var activeFindMatchCount: Int {
        isEditing ? findMatches.count : orderedTeleprompterMatchTokenIDs.count
    }

    public func focusSidebarSearch() {
        if !settings.showSidebar {
            settings.showSidebar = true
        }
        sidebarSearchFocusTrigger &+= 1
    }

    public func zoomIn() {
        if isEditing {
            settings.editorFontSize = min(settings.editorFontSize + 1.0, AppSettings.editorFontSizeRange.upperBound)
        } else {
            settings.fontSize = min(settings.fontSize + 1.0, AppSettings.fontSizeRange.upperBound)
        }
    }

    public func zoomOut() {
        if isEditing {
            settings.editorFontSize = max(settings.editorFontSize - 1.0, AppSettings.editorFontSizeRange.lowerBound)
        } else {
            settings.fontSize = max(settings.fontSize - 1.0, AppSettings.fontSizeRange.lowerBound)
        }
    }

    public func zoomReset() {
        if isEditing {
            settings.editorFontSize = AppSettings.Defaults.editorFontSize
        } else {
            settings.fontSize = AppSettings.Defaults.fontSize
        }
    }

    public func createScriptFromTemplate(title: String, content: String, targetMinutes: Double = 5.0) {
        stopListening()
        let item = library.createNewScript(
            title: title,
            content: content,
            language: .japanese,
            targetMinutes: targetMinutes
        )
        loadLibraryItemIntoEditor(item)
        isEditing = true
        showToast("テンプレートを読み込みました", icon: "wand.and.stars")
    }

    public func createScriptFromClipboard() {
        guard let pasted = NSPasteboard.general.string(forType: .string),
              !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "クリップボードにテキストがありません。"
            return
        }
        stopListening()
        let firstLine = pasted
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "# ")) }
            .first(where: { !$0.isEmpty }) ?? "貼り付けた原稿"
        let title = String(firstLine.prefix(32))
        let item = library.createNewScript(
            title: title,
            content: pasted,
            language: settings.language,
            targetMinutes: settings.targetDurationMinutes
        )
        loadLibraryItemIntoEditor(item)
        isEditing = true
        showToast("クリップボードから取り込みました", icon: "doc.on.clipboard.fill")
    }

    public func createScriptFromTranscript(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        stopListening()
        let firstLine = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first(where: { !$0.isEmpty }) ?? "録音文字起こし"
        let title = "録音: " + String(firstLine.prefix(24))
        let item = library.createNewScript(
            title: title,
            content: trimmed,
            language: settings.language,
            targetMinutes: settings.targetDurationMinutes
        )
        loadLibraryItemIntoEditor(item)
        isEditing = true
        if case .error = library.saveStatus {
            toastEvent = nil
            errorMessage = "取り込んだ原稿を保存できませんでした。エディタで保存をやり直してください。\n\(library.saveStatus.displayLabel)"
        } else {
            showToast("文字起こしを新規原稿に取り込みました", icon: "waveform.badge.mic", tint: StudioPalette.signalEmerald)
        }
    }

    public func handleEditorContentChanged() {
        guard !isSyncingFromLibrary else { return }
        library.updateCurrentScript(content: rawScript, title: currentTitle)

        // 1文字打つごとの同期パースによる TextEditor 再入を防ぎ、200ms デバウンスで安全に再解析
        reparseDebounceTask?.cancel()
        reparseDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard !Task.isCancelled, let self else { return }
            self.reparseScript()
        }
    }

    public func handleTitleChanged() {
        guard !isSyncingFromLibrary else { return }
        library.updateCurrentScript(title: currentTitle)
    }

    private func syncEditorToLibrary() {
        reparseDebounceTask?.cancel()
        reparseDebounceTask = nil
        reparseScript()
        library.updateCurrentScript(
            content: rawScript,
            title: currentTitle,
            language: settings.language,
            targetMinutes: settings.targetDurationMinutes
        )
    }

    public func saveCurrentScript() {
        syncEditorToLibrary()
        showScriptSaveResult(library.saveNow())
    }

    func overwriteExternalFile(_ conflict: ScriptLibraryStore.ExternalFileConflict) {
        guard library.selectedScriptID == conflict.scriptID else { return }
        syncEditorToLibrary()
        let result = library.saveNow(overwriting: conflict)
        if case .externalFileChanged = result {
            errorMessage = "確認中に連携先の原稿が変更されました。もう一度保存して内容を確認してください。"
        } else {
            showScriptSaveResult(result)
        }
    }

    func reloadExternalFile(_ conflict: ScriptLibraryStore.ExternalFileConflict) {
        do {
            if let item = try library.reloadExternalFile(conflict) {
                loadLibraryItemIntoEditor(item)
                if case .error = library.saveStatus {
                    errorMessage = library.saveStatus.displayLabel
                } else {
                    showToast("連携先の原稿を再読み込みしました")
                }
            }
        } catch {
            errorMessage = "連携先の原稿を読み込めません。ファイルを確認してください。\n\(error.localizedDescription)"
        }
    }

    private func showScriptSaveResult(_ result: ScriptLibraryStore.SaveResult) {
        switch result {
        case .saved:
            errorMessage = nil
            showToast("原稿を保存しました", icon: "checkmark.circle.fill", tint: StudioPalette.signalEmerald)
        case .failed:
            toastEvent = nil
            errorMessage = "保存先を確認し、⌘S で再試行してください。\n\(library.saveStatus.displayLabel)"
        case .externalFileChanged(let conflict):
            toastEvent = nil
            externalFileConflict = conflict
        }
    }

    public func saveScriptFileAs() {
        syncEditorToLibrary()
        let suggested = currentTitle.isEmpty ? "presentation_script" : currentTitle
        if let savedPath = ScriptDocumentIO.saveScriptPanel(content: rawScript, suggestedName: suggested) {
            if library.linkSelectedScript(to: savedPath, savedContent: rawScript) {
                errorMessage = nil
                showToast("別名で保存しました", icon: "square.and.arrow.down.fill", tint: StudioPalette.signalEmerald)
            } else {
                errorMessage = "ファイルは書き出しましたが、原稿ライブラリに保存できませんでした。\n\(library.saveStatus.displayLabel)"
            }
        }
    }

    public func exportTimedScript() {
        if TimedScriptExporter.exportTimedMarkdown(
            parsedScript: parsedScript,
            targetMinutes: settings.targetDurationMinutes
        ) {
            showToast("時刻付きMarkdownを書き出しました", icon: "square.and.arrow.up.fill")
        }
    }

    public func openScriptFile() {
        guard let loaded = ScriptDocumentIO.openScriptPanel() else { return }
        if !loaded.filePath.isEmpty {
            let url = URL(fileURLWithPath: loaded.filePath)
            let verdict = KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: url, fileSize: loaded.content.utf8.count)
            if case .rejected(let reason) = verdict {
                errorMessage = reason
                return
            }
        }
        importStructuredOrPlainScript(title: loaded.title, content: loaded.content, filePath: loaded.filePath, sourceLabel: "外部ファイル")
    }

    public func importDroppedFile(title: String, content: String, filePath: String?) {
        importStructuredOrPlainScript(title: title, content: content, filePath: filePath, sourceLabel: "ドロップ原稿")
    }

    private func importStructuredOrPlainScript(title: String, content: String, filePath: String?, sourceLabel: String) {
        stopListening()
        let doc = StructuredMarkdownImporter.parseScript(content, fallbackTitle: title)
        knowledgeStore.applyStructuredDocument(doc)
        pronunciationStore.setSessionEntries(doc.glossaryEntries)

        let resolvedTitle = doc.title.isEmpty ? title : doc.title
        let resolvedContent = doc.wasStructuredExtraction ? doc.spokenMarkdown : content
        // 構造化抽出時は元の外部ノートを保護するため linkedFilePath を紐付けない（Read-Only Ingestion）
        let resolvedLinkedPath = doc.wasStructuredExtraction ? nil : filePath

        let imported = library.importExternalFile(
            title: resolvedTitle,
            content: resolvedContent,
            filePath: resolvedLinkedPath,
            language: settings.language
        )
        loadLibraryItemIntoEditor(imported)
        if let targetMinutes = doc.targetMinutes, targetMinutes >= 1, targetMinutes <= 60 {
            setTargetMinutes(targetMinutes)
        }
        if doc.wasStructuredExtraction {
            let dictSuffix = doc.glossaryEntries.isEmpty ? "" : "（記号辞書 \(doc.glossaryEntries.count)件）"
            showToast("構造化原稿を抽出しました\(dictSuffix)", icon: "doc.text.magnifyingglass", tint: StudioPalette.signalEmerald)
        } else {
            showToast("\(sourceLabel)を読み込みました", icon: "folder.fill")
        }
    }

    public func importQADeckPanel(isListenerMode: Bool = false) {
        let panel = NSOpenPanel()
        panel.title = isListenerMode ? "聴講質問Markdown (.md / .txt) を選択" : "想定質問Q&Aデッキ (.md / .txt) を選択"
        var types: [UTType] = [.plainText]
        if let md = UTType(filenameExtension: "md") { types.append(md) }
        panel.allowedContentTypes = types
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            let urlVerdict = KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: url, fileSize: values.fileSize)
            if case .rejected(let reason) = urlVerdict {
                errorMessage = reason
                return
            }
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            let dataVerdict = KnowledgeFileSecurityGuard.validateTextData(data)
            if case .rejected(let reason) = dataVerdict {
                errorMessage = reason
                return
            }
            guard let raw = String(data: data, encoding: .utf8) else {
                errorMessage = "UTF-8テキストとして読み込めませんでした。"
                return
            }
            let count = knowledgeStore.loadQADeck(from: raw, sourceName: url.lastPathComponent, isListenerMode: isListenerMode)
            errorMessage = nil
            let label = isListenerMode ? "聴講質問" : "Q&Aデッキ"
            showToast("\(label)を \(count) 件読み込みました", icon: "questionmark.bubble.fill", tint: StudioPalette.signalEmerald)
        } catch {
            errorMessage = "Q&Aファイルの読み込みに失敗しました: \(error.localizedDescription)"
        }
    }

    public func loadSample(_ sample: SampleScript) {
        stopListening()
        let item = library.createNewScript(
            title: sample.title,
            content: sample.content,
            language: sample.language,
            targetMinutes: sample.targetMinutes
        )
        loadLibraryItemIntoEditor(item)
        isEditing = false
    }

    // MARK: - Parsing & Tracking Controls

    public func reparseScript() {
        let parsed = ScriptParser.parse(rawScript, language: settings.language)
        parsedScript = parsed
        aligner.load(script: parsed)

        if parsed.sentences.isEmpty || parsed.tokens.isEmpty {
            currentSentenceIndex = 0
            currentTokenIndex = 0
        } else {
            let clampedToken = min(max(currentTokenIndex, 0), parsed.tokens.count - 1)
            let clampedSentence = min(max(parsed.tokens[clampedToken].sentenceIndex, 0), parsed.sentences.count - 1)
            currentTokenIndex = clampedToken
            currentSentenceIndex = clampedSentence
            aligner.jumpTo(tokenIndex: clampedToken)
        }

        scriptRevision &+= 1
        updateMetrics()
        if isFindBarPresented {
            refreshFindMatches()
        }
    }

    public func toggleListening() {
        if isDemoRunning { stopDemo() }

        switch trackingState {
        case .listening, .requestingPermission:
            speechService.pause()
            knowledgeStore.setReadFrozen(false)
            recognizedTail = ""
        case .idle, .paused, .error:
            errorMessage = nil
            if isEditing {
                syncEditorToLibrary()
                library.flushPendingSave()
                isEditing = false
            }
            knowledgeStore.setReadFrozen(true)
            if settings.strictOnDeviceMode {
                self.speechService.start(
                    language: self.settings.language,
                    preferOnDevice: true,
                    engine: .appleSpeech,
                    cohereConfig: nil,
                    autoFallbackToAppleSpeech: false,
                    strictOnDeviceOnly: true
                )
                return
            }
            trackingState = .requestingPermission
            Task { [weak self] in
                guard let self else { return }
                let resolved = await self.asrCoordinator.resolveForSession(
                    settings: self.settings,
                    waitForLocalStartup: false
                )
                if let notice = resolved.fallbackNotice {
                    self.showToast(notice, icon: "exclamationmark.triangle.fill", tint: StudioPalette.signalAmber)
                }
                switch resolved {
                case .appleSpeech:
                    self.speechService.start(
                        language: self.settings.language,
                        preferOnDevice: self.settings.preferOnDevice,
                        engine: .appleSpeech,
                        cohereConfig: nil,
                        autoFallbackToAppleSpeech: self.settings.autoFallbackToAppleSpeech,
                        strictOnDeviceOnly: false
                    )
                case .cohereLocal(let cfg):
                    self.speechService.start(
                        language: self.settings.language,
                        preferOnDevice: self.settings.preferOnDevice,
                        engine: .cohereNanoLocal,
                        cohereConfig: cfg,
                        autoFallbackToAppleSpeech: self.settings.autoFallbackToAppleSpeech,
                        strictOnDeviceOnly: false
                    )
                case .cohereAPI(let cfg, _):
                    self.speechService.start(
                        language: self.settings.language,
                        preferOnDevice: self.settings.preferOnDevice,
                        engine: .cohereAPI,
                        cohereConfig: cfg,
                        autoFallbackToAppleSpeech: self.settings.autoFallbackToAppleSpeech,
                        strictOnDeviceOnly: false
                    )
                }
            }
        }
    }

    public func stopListening() {
        if isDemoRunning { stopDemo() }
        speechService.stop()
        knowledgeStore.setReadFrozen(false)
        recognizedTail = ""
    }

    public func recordRehearsalAndReset() {
        if elapsedTime >= 5 {
            var orderedSections: [String] = []
            var estimatedBySection: [String: TimeInterval] = [:]
            for sentence in parsedScript.sentences {
                let sec = sentence.sectionTitle ?? "本文"
                if !orderedSections.contains(sec) { orderedSections.append(sec) }
                estimatedBySection[sec, default: 0] += sentence.estimatedDuration
            }
            let sectionTimings = orderedSections.map { sec in
                SectionTiming(
                    sectionTitle: sec,
                    duration: sectionElapsedMap[sec] ?? 0,
                    estimatedDuration: estimatedBySection[sec] ?? 0
                )
            }
            let record = RehearsalRecord(
                scriptTitle: currentTitle.isEmpty ? parsedScript.title : currentTitle,
                actualDuration: elapsedTime,
                targetDuration: settings.targetDurationMinutes * 60.0,
                completionRate: metrics.progress,
                averageCharsPerMinute: metrics.charactersPerMinute,
                sectionTimings: sectionTimings
            )
            if rehearsalHistory.addRecord(record) {
                showToast("リハーサル履歴を記録しました", icon: "checkmark.seal.fill", tint: StudioPalette.signalEmerald)
            } else {
                errorMessage = rehearsalHistory.isReadOnly
                    ? rehearsalHistory.storageError
                    : Self.pendingRehearsalSaveMessage
                if rehearsalHistory.isReadOnly { return }
            }
        }
        resetProgress()
    }

    public func resetProgress() {
        stopDemo()
        isCountdownRunning = false
        aligner.reset()
        currentTokenIndex = 0
        currentSentenceIndex = 0
        matchConfidence = 0
        recognizedTail = ""
        elapsedTime = 0
        hasPlayedOvertimeAlert = false
        sectionElapsedMap.removeAll()
        updateMetrics()
    }

    public func toggleCountdown() {
        isCountdownRunning.toggle()
    }

    public func resetCountdown() {
        elapsedTime = 0
        hasPlayedOvertimeAlert = false
        sectionElapsedMap.removeAll()
        updateMetrics()
    }

    public func setTargetMinutes(_ minutes: Double) {
        settings.targetDurationMinutes = minutes
        hasPlayedOvertimeAlert = false
        updateMetrics()
    }

    public func toggleZenMode() {
        let enteringZen = !isZenMode
        withAnimation(enteringZen ? ElasticMotion.elasticArchOpen : ElasticMotion.liquidClose) {
            isZenMode.toggle()
        }
    }

    public func jumpToSentence(_ index: Int) {
        let result = aligner.jumpTo(sentenceIndex: index)
        applyMatchResult(result)
    }

    public func jumpToToken(_ index: Int) {
        let result = aligner.jumpTo(tokenIndex: index)
        applyMatchResult(result)
    }

    public func nextSentence() {
        let result = aligner.stepSentence(by: 1)
        applyMatchResult(result)
    }

    public func previousSentence() {
        let result = aligner.stepSentence(by: -1)
        applyMatchResult(result)
    }

    public func toggleOverlay() {
        setOverlayVisible(!isFloatingOverlayVisible)
    }

    public func setOverlayVisible(_ visible: Bool) {
        guard isFloatingOverlayVisible != visible else { return }
        isFloatingOverlayVisible = visible
        onOverlayVisibilityChanged?(visible)
    }

    public func toggleDemoMode() {
        if isDemoRunning { stopDemo() } else { startDemo() }
    }

    private func startDemo() {
        if trackingState.isListening || trackingState == .paused {
            speechService.stop()
        }
        if isEditing {
            syncEditorToLibrary()
            library.flushPendingSave()
        }
        guard !parsedScript.tokens.isEmpty else { return }

        isEditing = false
        isDemoRunning = true
        errorMessage = nil

        let startIndex = currentTokenIndex >= parsedScript.tokens.count - 1 ? 0 : currentTokenIndex
        if startIndex == 0 {
            aligner.reset()
            elapsedTime = 0
            hasPlayedOvertimeAlert = false
            sectionElapsedMap.removeAll()
        }

        demoTask?.cancel()
        demoTask = Task { [weak self] in
            guard let self else { return }
            var simulatedTranscript = ""

            for tokenIndex in startIndex..<self.parsedScript.tokens.count {
                if Task.isCancelled { break }
                guard tokenIndex < self.parsedScript.tokens.count else { break }
                let token = self.parsedScript.tokens[tokenIndex]
                simulatedTranscript.append(token.text)
                if simulatedTranscript.count > 80 {
                    simulatedTranscript = String(simulatedTranscript.suffix(80))
                }
                let isSentenceEnd = tokenIndex + 1 == self.parsedScript.tokens.count
                    || self.parsedScript.tokens[tokenIndex + 1].sentenceIndex != token.sentenceIndex

                self.audioLevel = Float.random(in: 0.28...0.78)
                self.handleTranscriptUpdate(recognizedText: simulatedTranscript, isFinal: isSentenceEnd)

                let baseMs = max(130, min(token.text.count * 65, 380))
                let pauseMs = isSentenceEnd ? baseMs + 260 : baseMs
                try? await Task.sleep(nanoseconds: UInt64(pauseMs) * 1_000_000)
            }

            if !Task.isCancelled {
                self.isDemoRunning = false
                self.audioLevel = 0
            }
        }
    }

    private func stopDemo() {
        demoTask?.cancel()
        demoTask = nil
        isDemoRunning = false
        audioLevel = 0
    }
}
