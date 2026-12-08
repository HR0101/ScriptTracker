import SwiftUI
import UniformTypeIdentifiers

public struct MainContentView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings

    @State private var isShowingHistory = false
    @State private var isShowingShortcuts = false
    @State private var isDropTargeted = false

    public init(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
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

                // MARK: - Elevated Inset Main Canvas (Arc / Linear Style)
                ZStack(alignment: .bottom) {
                    VStack(spacing: 0) {
                        if !viewModel.isZenMode {
                            minimalTopHeader
                            StudioDivider(.horizontal, style: .hairline)
                        }

                        if let errorMessage = viewModel.errorMessage, !errorMessage.isEmpty {
                            errorBanner(message: errorMessage)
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
        }
        .frame(minWidth: 960, minHeight: 600)
        .enforceWindowPrivacy(guard: viewModel.windowPrivacyGuard)
        .overlay {
            ElasticSheetOverlay(isPresented: $isShowingHistory, maxWidth: 720, maxHeight: 620) {
                RehearsalHistorySheet(
                    store: viewModel.rehearsalHistory,
                    accentColor: settings.theme.accentColor,
                    onClose: { isShowingHistory = false }
                )
            }
        }
        .overlay {
            ElasticSheetOverlay(isPresented: $isShowingShortcuts, maxWidth: 680, maxHeight: 540) {
                ShortcutsGuideSheet(
                    accentColor: settings.theme.accentColor,
                    onClose: { isShowingShortcuts = false }
                )
            }
        }
        .overlay {
            ElasticSheetOverlay(isPresented: $viewModel.isShowingVoiceTranscriber, maxWidth: 720, maxHeight: 560) {
                VoiceRecorderTranscribeSheet(
                    viewModel: viewModel,
                    settings: settings,
                    onClose: { viewModel.isShowingVoiceTranscriber = false }
                )
            }
        }
        .overlay {
            ElasticSheetOverlay(isPresented: $viewModel.isShowingPreflight, maxWidth: 680, maxHeight: 540) {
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
                    onClose: { viewModel.isShowingPreflight = false }
                )
            }
        }
        .overlay {
            ElasticSheetOverlay(isPresented: $viewModel.isShowingQADrawer, maxWidth: 740, maxHeight: 560) {
                QACopilotDrawerView(
                    viewModel: viewModel,
                    store: viewModel.qaStore,
                    settings: settings,
                    onClose: { viewModel.isShowingQADrawer = false }
                )
            }
        }
        .overlay {
            ElasticSheetOverlay(
                isPresented: Binding(
                    get: { viewModel.activeCoachReport != nil },
                    set: { if !$0 { viewModel.activeCoachReport = nil } }
                ),
                maxWidth: 720,
                maxHeight: 560
            ) {
                if let report = viewModel.activeCoachReport {
                    SpeechCoachReportSheet(
                        report: report,
                        accentColor: settings.theme.accentColor,
                        onJumpToSentence: { idx in viewModel.jumpToSentence(idx) },
                        onClose: { viewModel.activeCoachReport = nil }
                    )
                }
            }
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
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
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.isDemoRunning ? StudioPalette.signalAmber : StudioPalette.onAirRed)
                        .frame(width: 6, height: 6)
                    Text(viewModel.isDemoRunning ? "DEMO" : "ON AIR")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(viewModel.isDemoRunning ? StudioPalette.signalAmber : StudioPalette.onAirRed)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule().fill((viewModel.isDemoRunning ? StudioPalette.signalAmber : StudioPalette.onAirRed).opacity(0.16))
                )
                .overlay(
                    Capsule().strokeBorder(viewModel.isDemoRunning ? StudioPalette.signalAmber : StudioPalette.onAirRed, lineWidth: 1)
                )
                .clipShape(Capsule())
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
        HStack(spacing: 9) {
            Circle()
                .fill(viewModel.trackingState.isListening || viewModel.isDemoRunning ? settings.theme.accentColor : StudioPalette.inkTertiary)
                .frame(width: 6, height: 6)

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
                .lineLimit(2)
            Spacer()
            Button("マイク設定") { viewModel.audioDevices.openPrivacyMicSettings() }
                .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
            Button("閉じる") { viewModel.errorMessage = nil }
                .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(StudioPalette.onAirRed.opacity(0.14))
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    guard let data = item as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil),
                          let content = try? String(contentsOf: url, encoding: .utf8) else { return }
                    let title = url.deletingPathExtension().lastPathComponent
                    Task { @MainActor in
                        viewModel.importDroppedFile(title: title, content: content, filePath: url.path)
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
                    } else if let data = item as? Data, let text = String(data: data, encoding: .utf8) {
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
