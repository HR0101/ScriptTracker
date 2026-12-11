import AppKit
import Combine
import SwiftUI

final class ScriptTrackerAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}

@main
struct ScriptTrackerApp: App {
    @NSApplicationDelegateAdaptor(ScriptTrackerAppDelegate.self) private var appDelegate
    @StateObject private var settings: AppSettings
    @StateObject private var viewModel: ScriptTrackerViewModel
    @State private var overlayCoordinator: OverlayCoordinator?
    @State private var didConfigureASRLifecycle = false

    init() {
        let appSettings = AppSettings()
        let vm = ScriptTrackerViewModel(settings: appSettings)
        _settings = StateObject(wrappedValue: appSettings)
        _viewModel = StateObject(wrappedValue: vm)
    }

    var body: some Scene {
        WindowGroup("ScriptTracker") {
            MainContentView(viewModel: viewModel, settings: settings)
                .background(WindowChromeConfigurator())
                .preferredColorScheme(.dark)
                .tint(settings.theme.accentColor)
                .onAppear {
                    if overlayCoordinator == nil {
                        overlayCoordinator = OverlayCoordinator(
                            viewModel: viewModel,
                            settings: settings
                        )
                    }
                    if !didConfigureASRLifecycle {
                        didConfigureASRLifecycle = true
                        let vm = viewModel
                        appDelegate.onWillTerminate = { [weak vm, weak settings = settings] in
                            guard let vm else { return }
                            vm.flushPendingSave()
                            vm.purgeAllEphemeralSpeechCaches()
                            vm.asrCoordinator.serverManager.stopSynchronously()
                            vm.updateManager.prepareForQuit(installUpdate: settings?.installUpdatesOnQuit == true)
                        }
                        vm.asrCoordinator.prewarmIfNeeded(settings: settings)
                        if settings.autoCheckForUpdates {
                            Task { @MainActor in
                                do {
                                    try await Task.sleep(for: .seconds(3))
                                } catch {
                                    return
                                }
                                await vm.checkForUpdates(userInitiated: false)
                            }
                        }
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("アップデートを確認...") {
                    Task {
                        await viewModel.checkForUpdates(userInitiated: true)
                    }
                }
            }

            CommandGroup(replacing: .help) {
                Button("初回チュートリアルをもう一度見る") {
                    viewModel.replayOnboardingTutorial()
                }
                Divider()
                Button("アップデートを確認...") {
                    Task {
                        await viewModel.checkForUpdates(userInitiated: true)
                    }
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("新しい原稿を作成") {
                    viewModel.createNewBlankScript(openEditor: true)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("クリップボードから新規原稿を作成") {
                    viewModel.createScriptFromClipboard()
                }
                .keyboardShortcut("n", modifiers: [.command, .option])

                Divider()

                Button("外部原稿ファイルを開く...") {
                    viewModel.openScriptFile()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("現在の原稿を複製") {
                    viewModel.duplicateCurrentScript()
                }
                .keyboardShortcut("d", modifiers: .command)

                Button("スライド (.pptx / Marp .md) から取り込み...") {
                    viewModel.importSlideDeckPanel()
                }

                Button("起動中の Keynote から発表者ノートを取り込み") {
                    viewModel.importFromKeynote()
                }

                Divider()

                Button("保存") {
                    viewModel.saveCurrentScript()
                }
                .keyboardShortcut("s", modifiers: .command)

                Button("別名で保存...") {
                    viewModel.saveScriptFileAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .shift])

                Button("タイムスタンプ付きMarkdownを書き出し...") {
                    viewModel.exportTimedScript()
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            }

            // 標準の ⌘Z / ⌘⇧Z（取り消す / やり直す）はシステムに委譲し、検索・置換系を追加
            CommandGroup(after: .undoRedo) {
                Divider()

                Button("原稿内を検索") {
                    viewModel.openFindBar(withReplace: false)
                }
                .keyboardShortcut("f", modifiers: .command)

                Button("検索と置換") {
                    viewModel.openFindBar(withReplace: true)
                }
                .keyboardShortcut("f", modifiers: [.command, .option])

                Button("次を検索") {
                    viewModel.findNext()
                }
                .keyboardShortcut("g", modifiers: .command)

                Button("前を検索") {
                    viewModel.findPrevious()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Divider()

                Button("サイドバー原稿検索にフォーカス") {
                    viewModel.focusSidebarSearch()
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            }

            CommandMenu("表示") {
                Button("文字サイズを拡大") {
                    viewModel.zoomIn()
                }
                .keyboardShortcut("=", modifiers: .command)

                Button("文字サイズを縮小") {
                    viewModel.zoomOut()
                }
                .keyboardShortcut("-", modifiers: .command)

                Button("文字サイズをリセット") {
                    viewModel.zoomReset()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button(viewModel.isEditing ? "発表表示へ切替" : "原稿編集へ切替") {
                    viewModel.isEditing.toggle()
                }
                .keyboardShortcut("e", modifiers: [.command, .option])

                Button(viewModel.isShowingInspector ? "インスペクターを隠す" : "インスペクターを表示") {
                    viewModel.isShowingInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])

                Button(viewModel.isFloatingOverlayVisible ? "最前面HUDを閉じる" : "最前面HUDを表示") {
                    viewModel.toggleOverlay()
                }
                .keyboardShortcut("u", modifiers: [.command, .option])

                Button(viewModel.isZenMode ? "Zenモードを解除" : "Zen（集中）モード") {
                    viewModel.toggleZenMode()
                }
                .keyboardShortcut("z", modifiers: [.command, .option])
            }

            CommandMenu("プレゼン追従") {
                Button(viewModel.trackingState.isListening ? "音声追従を一時停止" : "音声追従を開始") {
                    viewModel.toggleListening()
                }
                .keyboardShortcut(.return, modifiers: .command)

                Button(viewModel.isDemoRunning ? "デモ再生を停止" : "デモ再生を開始") {
                    viewModel.toggleDemoMode()
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button(viewModel.isTimerActive ? "カウントダウンを一時停止" : "カウントダウンを開始") {
                    viewModel.toggleCountdown()
                }
                .keyboardShortcut("t", modifiers: .command)

                Divider()

                Button("前の文へ") {
                    viewModel.previousSentence()
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])

                Button("次の文へ") {
                    viewModel.nextSentence()
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])

                Button("先頭にリセット") {
                    viewModel.resetProgress()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("リハーサルを記録してリセット") {
                    viewModel.recordRehearsalAndReset()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                Button("録音して全文文字起こし...") {
                    viewModel.isShowingVoiceTranscriber = true
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])

                Button("本番前プリフライトチェック...") {
                    viewModel.isShowingPreflight = true
                }
                .keyboardShortcut("p", modifiers: [.command, .option])

                Button("想定Q&A・パニック要約...") {
                    viewModel.isShowingQADrawer.toggle()
                }
                .keyboardShortcut("q", modifiers: [.command, .option])

                Button(settings.isInterviewCueMode ? "通常プロンプターHUDへ切替" : "要点キューモード（カメラ直下）") {
                    viewModel.setInterviewCueMode(!settings.isInterviewCueMode)
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            }
        }
    }
}

@MainActor
private final class OverlayCoordinator {
    private let controller = FloatingPrompterController()
    private var cancellables = Set<AnyCancellable>()

    init(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        controller.onClose = { [weak viewModel] in
            viewModel?.setOverlayVisible(false)
        }

        viewModel.onOverlayVisibilityChanged = { [weak self, weak viewModel, weak settings] visible in
            guard let self, let viewModel, let settings else { return }
            if visible {
                self.controller.show(viewModel: viewModel, settings: settings)
                let preset: HUDPlacementPreset = settings.isInterviewCueMode ? .interviewNotchMinimal : settings.hudPlacementPreset
                self.controller.applyPreset(preset)
                viewModel.windowPrivacyGuard.enforceAllAppWindows()
            } else {
                self.controller.hide(notify: false)
            }
        }

        viewModel.onSnapHUDToNotch = { [weak self, weak viewModel, weak settings] in
            guard let self, let viewModel, let settings else { return }
            if !viewModel.isFloatingOverlayVisible {
                viewModel.setOverlayVisible(true)
            }
            let preset: HUDPlacementPreset = settings.isInterviewCueMode ? .interviewNotchMinimal : .cameraNotchLock
            self.controller.applyPreset(preset)
            settings.hudPlacementPreset = preset
        }

        viewModel.displayMonitor.onScreenParametersChanged = { [weak self] in
            self?.controller.clampToVisibleScreens()
        }

        settings.$overlayOpacity
            .receive(on: RunLoop.main)
            .sink { [weak self] opacity in
                self?.controller.updateOpacity(opacity)
            }
            .store(in: &cancellables)

        settings.$hudPlacementPreset
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] preset in
                self?.controller.applyPreset(preset)
            }
            .store(in: &cancellables)

        settings.$isInterviewCueMode
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self, weak viewModel, weak settings] _ in
                guard let self, let viewModel, let settings else { return }
                self.controller.refreshContent(viewModel: viewModel, settings: settings)
            }
            .store(in: &cancellables)

        settings.$hudClickThroughEnabled
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                self?.controller.updateClickThrough(enabled)
            }
            .store(in: &cancellables)
    }
}
