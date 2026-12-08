import AVFoundation
import SwiftUI

public struct PreflightCheckSheet: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings
    @ObservedObject public var displayMonitor: DisplayMirroringMonitor
    @ObservedObject public var director: PresentationDirectorService
    public var onSnapNotchHUD: () -> Void
    public var onStartPresentation: () -> Void
    public var onClose: () -> Void

    @State private var micAuthorized: Bool = false

    public init(
        viewModel: ScriptTrackerViewModel,
        settings: AppSettings,
        displayMonitor: DisplayMirroringMonitor,
        director: PresentationDirectorService,
        onSnapNotchHUD: @escaping () -> Void,
        onStartPresentation: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self.displayMonitor = displayMonitor
        self.director = director
        self.onSnapNotchHUD = onSnapNotchHUD
        self.onStartPresentation = onStartPresentation
        self.onClose = onClose
    }

    private var accent: Color { settings.theme.accentColor }

    private enum CheckStatus {
        case ok, warn, error

        var color: Color {
            switch self {
            case .ok: return StudioPalette.signalEmerald
            case .warn: return StudioPalette.signalAmber
            case .error: return StudioPalette.onAirRed
            }
        }

        var label: String {
            switch self {
            case .ok: return "READY"
            case .warn: return "CHECK"
            case .error: return "ACTION"
            }
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "checklist.checked")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 2) {
                    StudioSectionLabel("PRE-FLIGHT STAGE CHECK")
                    Text("本番前 4項目プリフライトチェック")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                }

                Spacer()

                Button("再チェック") {
                    refreshAll()
                }
                .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))

                Button("閉じる") { onClose() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            StudioDivider(.horizontal, style: .etched)

            ScrollView {
                VStack(spacing: 12) {
                    // 1. Display & Mirroring
                    checkCard(
                        index: "01",
                        title: "画面ミラーリング & ノッチ視線ロック",
                        status: displayMonitor.isMirroringActive ? .warn : .ok,
                        detail: displayMonitor.isMirroringActive
                            ? "ミラーリングが有効です！プロジェクターにカンペが映る恐れがあります。拡張ディスプレイへ切替を推奨します。"
                            : displayMonitor.activeDisplaySummary
                    ) {
                        HStack(spacing: 8) {
                            Button("ノッチ直下にスナップ") {
                                settings.hudPlacementPreset = .cameraNotchLock
                                onSnapNotchHUD()
                            }
                            .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                        }
                    }

                    // 2. Microphone & Input Level
                    checkCard(
                        index: "02",
                        title: "マイク権限 & 入力レベル",
                        status: micAuthorized ? .ok : .error,
                        detail: micAuthorized
                            ? "マイク入力は許可されています。話し始めた際に下のレベルメーターが反応するか確認してください。"
                            : "マイクアクセスが未許可です。システム設定から ScriptTracker を許可してください。"
                    ) {
                        HStack(spacing: 10) {
                            LiveAudioOscilloscope(
                                audioLevel: viewModel.audioLevel,
                                isActive: viewModel.trackingState.isListening,
                                accent: accent
                            )
                            .frame(width: 140, height: 22)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))

                            if !micAuthorized {
                                Button("マイク設定を開く") {
                                    viewModel.audioDevices.openPrivacyMicSettings()
                                }
                                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                            }
                        }
                    }

                    // 3. ASR Engine Readiness
                    let localReady: Bool = {
                        switch viewModel.asrCoordinator.serverManager.status {
                        case .runningManaged, .runningExternal: return true
                        default: return false
                        }
                    }()
                    let engineReady = viewModel.activeEngineTag.contains("APPLE") || localReady || !settings.cohereCredential.isEmpty
                    checkCard(
                        index: "03",
                        title: "音声認識エンジン準備状態",
                        status: engineReady ? .ok : .warn,
                        detail: "現在の構成: \(viewModel.activeEngineTag)（自動フェイルオーバー: \(settings.autoFallbackToAppleSpeech ? "ON" : "OFF")）"
                    ) {
                        Button("ローカルサーバー再確認") {
                            viewModel.asrCoordinator.prewarmIfNeeded(settings: settings)
                        }
                        .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                    }

                    // 4. Accessibility & Global Hotkeys
                    checkCard(
                        index: "04",
                        title: "グローバルショートカット & スライド連携",
                        status: director.isAccessibilityTrusted ? .ok : .warn,
                        detail: director.isAccessibilityTrusted
                            ? "アクセシビリティ権限あり。Keynote/PowerPoint が前面でも ⌥⌘Space / ⌥⌘→ / ⌥⌘Q が動作します。"
                            : "任意機能: Keynote 等が前面の状態でグローバルショートカットを使うにはアクセシビリティ権限が必要です。"
                    ) {
                        HStack(spacing: 8) {
                            if !director.isAccessibilityTrusted {
                                Button("アクセシビリティ設定") {
                                    director.openAccessibilitySettings()
                                }
                                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                            } else if !director.isGlobalMonitorActive {
                                Button("ホットキー監視を有効化") {
                                    director.startGlobalMonitoring()
                                }
                                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(StudioPalette.canvasSurface)

            StudioDivider(.horizontal, style: .etched)

            HStack {
                Text(displayMonitor.isMirroringActive ? "注意: ミラーリング検出中" : "本番開始の準備が整っています")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(displayMonitor.isMirroringActive ? StudioPalette.signalAmber : StudioPalette.inkSecondary)

                Spacer()

                Button {
                    onStartPresentation()
                    onClose()
                } label: {
                    Label("HUD表示＋音声追従で本番開始", systemImage: "play.fill")
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accent))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(StudioPalette.shellSurface)
        }
        .frame(width: 680, height: 540)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
        .onAppear { refreshAll() }
    }

    private func refreshAll() {
        displayMonitor.refresh()
        _ = director.refreshAccessibilityTrust()
        micAuthorized = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    private func checkCard<Accessory: View>(
        index: String,
        title: String,
        status: CheckStatus,
        detail: String,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(index)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
                Text(title)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(status.color).frame(width: 6, height: 6)
                    Text(status.label)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(status.color)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(status.color.opacity(0.15)))
            }

            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(StudioPalette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)

            accessory()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioPalette.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 1))
    }
}
