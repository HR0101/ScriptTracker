import SwiftUI
import UniformTypeIdentifiers

enum WorkspacePanel: Hashable {
    case history, shortcuts, voice, preflight, qa, coach, update

    var size: CGSize {
        switch self {
        case .history: CGSize(width: 720, height: 620)
        case .shortcuts, .preflight: CGSize(width: 680, height: 540)
        case .voice, .coach: CGSize(width: 720, height: 560)
        case .qa: CGSize(width: 760, height: 560)
        case .update: CGSize(width: 560, height: 540)
        }
    }
}

private struct WorkspacePanelFocusKey: EnvironmentKey {
    static let defaultValue: FocusState<WorkspacePanel?>.Binding? = nil
}

extension EnvironmentValues {
    var workspacePanelFocus: FocusState<WorkspacePanel?>.Binding? {
        get { self[WorkspacePanelFocusKey.self] }
        set { self[WorkspacePanelFocusKey.self] = newValue }
    }
}

private struct WorkspacePanelTrigger: ViewModifier {
    @Environment(\.workspacePanelFocus) private var focus
    let panel: WorkspacePanel

    func body(content: Content) -> some View {
        if let focus {
            content.focusable().focused(focus, equals: panel)
        } else {
            content
        }
    }
}

extension View {
    func workspacePanelTrigger(_ panel: WorkspacePanel) -> some View {
        modifier(WorkspacePanelTrigger(panel: panel))
    }
}

public struct MainContentView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings

    @State private var isShowingHistory = false
    @State private var isShowingShortcuts = false
    @State private var isDropTargeted = false
    @State private var didScheduleInitialTutorial = false
    @State private var lastPanel: WorkspacePanel?
    @FocusState private var focusedPanelTrigger: WorkspacePanel?

    public init(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
        workspaceWithPanel
            .overlay { dropTargetOverlay }
            .overlayPreferenceValue(TutorialAnchorBoundsKey.self) { anchors in
                if viewModel.tutorialController.isPresented {
                    OnboardingSpotlightOverlay(
                        controller: viewModel.tutorialController,
                        anchors: anchors,
                        accentColor: settings.theme.accentColor
                    )
                    .transition(.opacity)
                }
            }
            .onAppear(perform: scheduleInitialTutorial)
            .alert("連携先の原稿が変更されています", isPresented: Binding(
                get: { viewModel.externalFileConflict != nil },
                set: { if !$0 { viewModel.externalFileConflict = nil } }
            ), presenting: viewModel.externalFileConflict) { conflict in
                Button("再読み込み") { viewModel.reloadExternalFile(conflict) }
                Button("別名で保存…") { viewModel.saveScriptFileAs() }
                Button("上書き", role: .destructive) { viewModel.overwriteExternalFile(conflict) }
                Button("キャンセル", role: .cancel) {}
            } message: { conflict in
                Text("「\(conflict.url.lastPathComponent)」は別のアプリで変更されています。再読み込みすると、この画面の内容が連携先の内容に置き換わります。")
            }
    }

    private var workspace: some View {
        ZStack {
            // Deep studio chassis base + ultra-subtle hardware dot matrix
            StudioPalette.chassisBase
                .ignoresSafeArea()
            StudioDotGridBackground()
                .ignoresSafeArea()

            HStack(spacing: 0) {
                // MARK: - Unified Left Command Console
                if settings.showSidebar && !viewModel.isZenMode {
                    LibrarySidebarView(
                        viewModel: viewModel,
                        library: viewModel.library,
                        settings: settings,
                        onShowHistory: { isShowingHistory = true },
                        onShowShortcuts: { isShowingShortcuts = true }
                    )
                    .frame(width: 268)
                }

                mainCanvas
            }
        }
        .frame(minWidth: 960, minHeight: 600)
        .enforceWindowPrivacy(guard: viewModel.windowPrivacyGuard)
    }

    private var mainCanvas: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                if !viewModel.isZenMode {
                    minimalTopHeader
                    StudioDivider(.horizontal, style: .hairline)
                    UpdateAvailableBannerView(
                        updateManager: viewModel.updateManager,
                        accentColor: settings.theme.accentColor,
                        onDismissForVersion: { tag in
                            viewModel.skipUpdateTag(tag)
                        }
                    )
                }

                if let errorMessage = viewModel.errorMessage, !errorMessage.isEmpty {
                    errorBanner(message: errorMessage)
                }

                if !viewModel.isZenMode && !viewModel.isEditing {
                    VStack(spacing: 4) {
                        StructuredImportSummaryStrip(
                            knowledgeStore: viewModel.knowledgeStore,
                            accent: settings.theme.accentColor,
                            onOpenQADrawer: { viewModel.isShowingQADrawer = true }
                        )
                        PaceAdjustmentBannerView(
                            knowledgeStore: viewModel.knowledgeStore,
                            metrics: viewModel.metrics,
                            currentSectionTitle: viewModel.currentSentence?.sectionTitle,
                            accent: settings.theme.accentColor
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                }

                if viewModel.isEditing {
                    ScriptEditorView(viewModel: viewModel, settings: settings)
                } else {
                    TeleprompterView(viewModel: viewModel, settings: settings)
                }
            }

            // Floating live transcript pill (whisper-quiet, zero buttons)
            if !viewModel.isZenMode && !viewModel.isEditing && settings.showRecognizedTranscript {
                whisperTranscriptIsland
                    .padding(.bottom, 14)
                    .padding(.horizontal, 24)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioPalette.canvasSurface)
        .clipShape(RoundedRectangle(cornerRadius: viewModel.isZenMode ? 0 : 12, style: .continuous))
        .overlay {
            if !viewModel.isZenMode {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(StudioPalette.specularBorder, lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .padding(viewModel.isZenMode ? 0 : 8)
        .overlay(alignment: .top) {
            JellyToastPill(event: viewModel.toastEvent)
                .padding(.top, viewModel.isZenMode ? 18 : 54)
        }
    }

    private var activePanel: WorkspacePanel? {
        if viewModel.updateManager.isShowingUpdateSheet { return .update }
        if viewModel.activeCoachReport != nil { return .coach }
        if viewModel.isShowingQADrawer { return .qa }
        if viewModel.isShowingPreflight { return .preflight }
        if viewModel.isShowingVoiceTranscriber { return .voice }
        if isShowingShortcuts { return .shortcuts }
        if isShowingHistory { return .history }
        return nil
    }

    private var workspaceWithPanel: some View {
        let visiblePanel = activePanel ?? lastPanel
        return workspace
            .environment(\.workspacePanelFocus, $focusedPanelTrigger)
            .disabled(activePanel != nil)
            .allowsHitTesting(activePanel == nil)
            .accessibilityHidden(activePanel != nil)
            .onDrop(of: [.fileURL, .plainText], isTargeted: $isDropTargeted) { providers in
                guard activePanel == nil else { return false }
                return handleDrop(providers: providers)
            }
            .overlay {
                ElasticSheetOverlay(
                    isPresented: Binding(
                        get: { activePanel != nil },
                        set: { if !$0, let activePanel { closePanel(activePanel) } }
                    ),
                    maxWidth: visiblePanel?.size.width ?? 720,
                    maxHeight: visiblePanel?.size.height ?? 560,
                    dismissOnBackdrop: visiblePanel != .voice
                ) {
                    if let visiblePanel {
                        panelContent(visiblePanel)
                            .id(visiblePanel)
                            .focusSection()
                    }
                }
            }
            .onChange(of: activePanel, initial: true) { previous, current in
                if let current {
                    lastPanel = current
                } else if let previous {
                    focusedPanelTrigger = previous == .coach ? .voice : previous
                }
            }
    }

    private func closePanel(_ panel: WorkspacePanel) {
        switch panel {
        case .history: isShowingHistory = false
        case .shortcuts: isShowingShortcuts = false
        case .voice: viewModel.isShowingVoiceTranscriber = false
        case .preflight: viewModel.isShowingPreflight = false
        case .qa: viewModel.isShowingQADrawer = false
        case .coach: viewModel.activeCoachReport = nil
        case .update: viewModel.updateManager.isShowingUpdateSheet = false
        }
    }

    @ViewBuilder
    private func panelContent(_ panel: WorkspacePanel) -> some View {
        switch panel {
        case .history:
            RehearsalHistorySheet(store: viewModel.rehearsalHistory, accentColor: settings.theme.accentColor) {
                closePanel(.history)
            }
        case .shortcuts:
            ShortcutsGuideSheet(accentColor: settings.theme.accentColor) { closePanel(.shortcuts) }
        case .voice:
            VoiceRecorderTranscribeSheet(viewModel: viewModel, settings: settings) { closePanel(.voice) }
        case .preflight:
            PreflightCheckSheet(
                viewModel: viewModel,
                settings: settings,
                displayMonitor: viewModel.displayMonitor,
                director: viewModel.director,
                onSnapNotchHUD: { viewModel.onSnapHUDToNotch?() },
                onStartPresentation: {
                    viewModel.setOverlayVisible(true)
                    if !viewModel.trackingState.isListening {
                        viewModel.toggleListening()
                    }
                },
                onClose: { closePanel(.preflight) }
            )
        case .qa:
            QACopilotDrawerView(viewModel: viewModel, store: viewModel.qaStore, settings: settings) { closePanel(.qa) }
        case .coach:
            if let report = viewModel.activeCoachReport {
                SpeechCoachReportSheet(
                    report: report,
                    accentColor: settings.theme.accentColor,
                    onJumpToSentence: { viewModel.jumpToSentence($0) },
                    onClose: { closePanel(.coach) }
                )
            }
        case .update:
            UpdateDetailSheetView(updateManager: viewModel.updateManager, accentColor: settings.theme.accentColor) {
                closePanel(.update)
            }
        }
    }

    @ViewBuilder
    private var dropTargetOverlay: some View {
        if isDropTargeted && activePanel == nil {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(settings.theme.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8]))
                .background(settings.theme.accentColor.opacity(0.09))
                .overlay(
                    Text("ここに .txt / .md 原稿をドロップしてマイ原稿へ追加")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(StudioPalette.elevatedSurface))
                        .overlay(Capsule().strokeBorder(settings.theme.accentColor.opacity(0.5), lineWidth: 1))
                )
                .padding(12)
        }
    }

    private func scheduleInitialTutorial() {
        guard !didScheduleInitialTutorial else { return }
        didScheduleInitialTutorial = true
        guard !settings.hasCompletedOnboardingTutorial else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            guard !settings.hasCompletedOnboardingTutorial else { return }
            settings.showSidebar = true
            viewModel.isZenMode = false
            viewModel.tutorialController.startIfNeeded(hasCompleted: settings.hasCompletedOnboardingTutorial)
        }
    }

    // MARK: - Minimal Distraction-Free Canvas Header

    private var minimalTopHeader: some View {
        HStack(spacing: 10) {
            // Reserve space for traffic lights when sidebar is hidden
            if !settings.showSidebar {
                Spacer().frame(width: 66)
            }

            Button {
                let opening = !settings.showSidebar
                withAnimation(opening ? ElasticMotion.elasticArchOpen : ElasticMotion.liquidClose) {
                    settings.showSidebar.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help(settings.showSidebar ? "サイドバーを隠す" : "サイドバーを表示")

            Text(viewModel.currentTitle.isEmpty ? "無題の原稿" : viewModel.currentTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudioPalette.inkPrimary)
                .lineLimit(1)

            if viewModel.trackingState.isListening || viewModel.isDemoRunning {
                VisualLivePill(
                    isDemo: viewModel.isDemoRunning,
                    audioLevel: viewModel.audioLevel,
                    accent: settings.theme.accentColor
                )
                .transition(.scale(scale: 0.78).combined(with: .opacity))
            }

            Spacer(minLength: 8)

            if !viewModel.isEditing {
                PaceCoachStripView(metrics: viewModel.metrics, accentColor: settings.theme.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(StudioPalette.canvasSurface)
        .animation(ElasticMotion.pillExpand, value: viewModel.trackingState.isListening || viewModel.isDemoRunning)
    }

    // MARK: - Floating Live Transcript Island (Zero Buttons)

    private var whisperTranscriptIsland: some View {
        HStack(spacing: 8) {
            VisualStatusBeacon(
                state: viewModel.trackingState.isListening ? .live : (viewModel.isDemoRunning ? .demo : .idle),
                accent: settings.theme.accentColor,
                size: 6
            )

            Text(viewModel.recognizedTail.isEmpty ? "話し始めるとここにリアルタイム認識が表示されます" : viewModel.recognizedTail)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(viewModel.recognizedTail.isEmpty ? StudioPalette.inkTertiary : StudioPalette.inkSecondary)
                .lineLimit(1)
                .truncationMode(.head)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: 580)
        .background(
            Capsule(style: .continuous)
                .fill(StudioPalette.shellSurface)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioPalette.specularBorder, lineWidth: 1)
        )
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(StudioPalette.signalAmber)
            Text(message)
                .font(.system(size: 11.5))
                .foregroundStyle(StudioPalette.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer()
            if case .error(let speechError) = viewModel.trackingState, speechError == message {
                Button("マイク設定") { viewModel.audioDevices.openPrivacyMicSettings() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
            }
            Button("閉じる") { viewModel.errorMessage = nil }
                .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(StudioPalette.onAirRed.opacity(0.14))
    }

    private static let maxDroppedFileSizeBytes: Int = 5 * 1024 * 1024

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                    if let error {
                        Task { @MainActor in
                            viewModel.errorMessage = "ファイルの読み込みに失敗しました: \(error.localizedDescription)"
                        }
                        return
                    }

                    let resolvedURL: URL?
                    if let data = item as? Data {
                        resolvedURL = URL(dataRepresentation: data, relativeTo: nil)
                    } else if let url = item as? URL {
                        resolvedURL = url
                    } else if let nsURL = item as? NSURL {
                        resolvedURL = nsURL as URL
                    } else {
                        resolvedURL = nil
                    }

                    guard let fileURL = resolvedURL, fileURL.isFileURL else {
                        Task { @MainActor in
                            viewModel.errorMessage = "有効なローカルファイルURLを取得できませんでした。"
                        }
                        return
                    }

                    let didStartAccessing = fileURL.startAccessingSecurityScopedResource()
                    defer {
                        if didStartAccessing {
                            fileURL.stopAccessingSecurityScopedResource()
                        }
                    }

                    do {
                        let resourceValues = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                        guard resourceValues.isRegularFile == true else {
                            Task { @MainActor in
                                viewModel.errorMessage = "フォルダや特殊ファイルは読み込めません。通常のテキストファイルをドロップしてください。"
                            }
                            return
                        }
                        guard let fileSize = resourceValues.fileSize else {
                            Task { @MainActor in
                                viewModel.errorMessage = "ファイルサイズを取得できないため読み込みを中止しました。"
                            }
                            return
                        }
                        let urlVerdict = KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: fileURL, fileSize: fileSize)
                        if case .rejected(let reason) = urlVerdict {
                            Task { @MainActor in
                                viewModel.errorMessage = reason
                            }
                            return
                        }

                        let fileData = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
                        let dataVerdict = KnowledgeFileSecurityGuard.validateTextData(fileData)
                        if case .rejected(let reason) = dataVerdict {
                            Task { @MainActor in
                                viewModel.errorMessage = reason
                            }
                            return
                        }
                        guard let content = String(data: fileData, encoding: .utf8) else {
                            Task { @MainActor in
                                viewModel.errorMessage = "UTF-8以外の文字コードのため読み込みを拒否しました。UTF-8形式で保存してから再度お試しください。"
                            }
                            return
                        }

                        let title = fileURL.deletingPathExtension().lastPathComponent
                        Task { @MainActor in
                            viewModel.errorMessage = nil
                            viewModel.importDroppedFile(title: title, content: content, filePath: fileURL.path)
                        }
                    } catch {
                        Task { @MainActor in
                            viewModel.errorMessage = "ファイルの検証または読み込みに失敗しました: \(error.localizedDescription)"
                        }
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    if let text = item as? String {
                        Task { @MainActor in
                            viewModel.importDroppedFile(title: "ドロップされた原稿", content: text, filePath: nil)
                        }
                    } else if let data = item as? Data,
                              data.count <= Self.maxDroppedFileSizeBytes,
                              !data.contains(0x00),
                              let text = String(data: data, encoding: .utf8) {
                        Task { @MainActor in
                            viewModel.importDroppedFile(title: "ドロップされた原稿", content: text, filePath: nil)
                        }
                    }
                }
                return true
            }
        }
        return false
    }
}
