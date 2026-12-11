import AppKit
import SwiftUI

public struct SettingsPopoverView: View {
    @ObservedObject public var settings: AppSettings
    @ObservedObject public var audioDevices: AudioDeviceManager
    @ObservedObject public var serverManager: CohereLocalServerManager
    public var updateManager: AppUpdateManager?
    public var onReplayTutorial: (() -> Void)?

    @Environment(\.dismiss) private var dismiss

    private let cohereModels: [(id: String, label: String)] = [
        ("cohere-transcribe-2.0-nano", "2.0 Nano (450M)"),
        ("cohere-transcribe-2.0", "2.0 (2B)")
    ]

    public init(
        settings: AppSettings,
        audioDevices: AudioDeviceManager,
        serverManager: CohereLocalServerManager,
        updateManager: AppUpdateManager? = nil,
        onReplayTutorial: (() -> Void)? = nil
    ) {
        self.settings = settings
        self.audioDevices = audioDevices
        self.serverManager = serverManager
        self.updateManager = updateManager
        self.onReplayTutorial = onReplayTutorial
    }

    public var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    HStack(spacing: 7) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(settings.theme.accentColor)
                        Text("表示・音声設定")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                    }
                    Spacer()
                    Button("初期化") {
                        settings.resetToDefaults()
                    }
                    .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
                }

                StudioDivider(.horizontal, style: .etched)

                // ASR エンジン選択（Apple 純正 / Cohere Transcribe 2）
                VStack(alignment: .leading, spacing: 8) {
                    NativeSectionHeader("音声認識エンジン", systemImage: "waveform")
                    StudioSegmentedControl(
                        selection: $settings.speechEngine,
                        items: SpeechEngineType.allCases.map {
                            StudioSegmentedItem($0, label: $0.displayName)
                        },
                        accent: settings.theme.accentColor,
                        compact: true
                    )

                    if settings.speechEngine != .appleSpeech {
                        VStack(alignment: .leading, spacing: 8) {
                            StudioSegmentedControl(
                                selection: $settings.cohereModelID,
                                items: cohereModels.map {
                                    StudioSegmentedItem($0.id, label: $0.label)
                                },
                                accent: settings.theme.accentColor,
                                compact: true
                            )

                            if settings.speechEngine == .cohereNanoLocal {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text("ローカルポート (mlx-audio / vLLM)")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(StudioPalette.inkSecondary)
                                        Spacer()
                                        TextField("8000", value: $settings.cohereLocalPort, format: .number)
                                            .textFieldStyle(.plain)
                                            .focusEffectDisabled()
                                            .multilineTextAlignment(.trailing)
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(StudioPalette.inkPrimary)
                                            .frame(width: 64)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))
                                    }

                                    CohereLocalDiagnosticsCard(
                                        settings: settings,
                                        serverManager: serverManager
                                    )
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Cohere 認証トークン (api.cohere.com/v2)")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(StudioPalette.inkSecondary)
                                    SecureField("トークンを貼り付け...", text: $settings.cohereCredential)
                                        .textFieldStyle(.plain)
                                        .focusEffectDisabled()
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(StudioPalette.inkPrimary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))
                                }
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioPalette.cardSurface))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 1))
                    }
                }

                // 認識言語
                VStack(alignment: .leading, spacing: 7) {
                    NativeSectionHeader("認識言語", systemImage: "globe")
                    StudioSegmentedControl(
                        selection: $settings.language,
                        items: ScriptLanguage.allCases.map {
                            StudioSegmentedItem($0, label: $0.displayName)
                        },
                        accent: settings.theme.accentColor
                    )
                }

                // ハイライトカラー
                VStack(alignment: .leading, spacing: 8) {
                    NativeSectionHeader("アクセントカラー", systemImage: "paintpalette")
                    HStack(spacing: 12) {
                        ForEach(HighlightTheme.allCases) { theme in
                            let isSelected = settings.theme == theme
                            Button {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                                    settings.theme = theme
                                }
                            } label: {
                                VStack(spacing: 5) {
                                    ZStack {
                                        Circle()
                                            .fill(theme.accentColor)
                                            .frame(width: 24, height: 24)
                                        if isSelected {
                                            Circle()
                                                .strokeBorder(StudioPalette.inkPrimary, lineWidth: 2)
                                                .frame(width: 31, height: 31)
                                        }
                                    }
                                    Text(theme.displayName)
                                        .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                                        .foregroundStyle(isSelected ? StudioPalette.inkPrimary : StudioPalette.inkTertiary)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                StudioDivider(.horizontal, style: .etched)

                // ハードウェア・フェーダースライダー群
                VStack(alignment: .leading, spacing: 12) {
                    NativeSectionHeader("表示と時間", systemImage: "textformat.size")
                        .help("スライダーをダブルクリックで初期値に戻せます")

                    StudioFaderSlider(
                        title: "フォントサイズ",
                        value: $settings.fontSize,
                        in: AppSettings.fontSizeRange,
                        step: 1,
                        valueLabel: "\(Int(settings.fontSize)) pt",
                        accent: settings.theme.accentColor,
                        defaultValue: 30
                    )

                    StudioFaderSlider(
                        title: "行間",
                        value: $settings.lineSpacing,
                        in: AppSettings.lineSpacingRange,
                        step: 1,
                        valueLabel: "\(Int(settings.lineSpacing)) pt",
                        accent: settings.theme.accentColor,
                        defaultValue: 14
                    )

                    StudioFaderSlider(
                        title: "1行の横幅（文字数目安）",
                        value: $settings.maxCharsPerLine,
                        in: AppSettings.maxCharsPerLineRange,
                        step: 1,
                        valueLabel: "約 \(Int(settings.maxCharsPerLine)) 文字",
                        accent: settings.theme.accentColor,
                        defaultValue: 22
                    )

                    StudioFaderSlider(
                        title: "最前面HUD透過度",
                        value: $settings.overlayOpacity,
                        in: AppSettings.overlayOpacityRange,
                        step: 0.05,
                        valueLabel: "\(Int(settings.overlayOpacity * 100))%",
                        accent: settings.theme.accentColor,
                        defaultValue: 0.90
                    )

                    StudioFaderSlider(
                        title: "目標発表時間",
                        value: $settings.targetDurationMinutes,
                        in: AppSettings.targetDurationMinutesRange,
                        step: 1,
                        valueLabel: "\(Int(settings.targetDurationMinutes)) 分",
                        accent: settings.theme.accentColor,
                        defaultValue: 5
                    )
                }

                StudioDivider(.horizontal, style: .etched)

                // HUD配置プリセット
                VStack(alignment: .leading, spacing: 7) {
                    NativeSectionHeader("カンペHUD配置", systemImage: "macwindow.on.rectangle")
                    StudioSegmentedControl(
                        selection: $settings.hudPlacementPreset,
                        items: [
                            StudioSegmentedItem(.standard, label: "標準"),
                            StudioSegmentedItem(.cameraNotchLock, label: "ノッチ直下"),
                            StudioSegmentedItem(.compact, label: "コンパクト")
                        ],
                        accent: settings.theme.accentColor,
                        compact: true
                    )
                }

                // LEDロッカースイッチ群
                VStack(alignment: .leading, spacing: 6) {
                    NativeSectionHeader("動作設定", systemImage: "switch.2")
                    Toggle("要点キューモード（カメラ直下ミニマルHUD）", isOn: $settings.isInterviewCueMode)
                    Toggle("オンデバイス音声認識を強制（外部送信遮断）", isOn: $settings.strictOnDeviceMode)
                    Toggle("全ウィンドウを画面共有・録画から非表示", isOn: $settings.hideAllWindowsFromCapture)
                    Toggle("HUD クリック透過（背後UIの操作を優先）", isOn: $settings.hudClickThroughEnabled)
                    Toggle("自動スクロール（中央固定）", isOn: $settings.autoScrollEnabled)
                    Toggle("[スライド切替] キューでスライド自動送り", isOn: $settings.autoAdvanceSlidesOnCue)
                    Toggle("オンデバイス音声認識を優先 (Apple)", isOn: $settings.preferOnDevice)
                    Toggle("ミラー反転（物理プロンプター）", isOn: $settings.mirrorMode)
                    Toggle("カウントダウン00:00で通知音", isOn: $settings.enableTimerSoundAlert)
                    Toggle("左コンソールを表示", isOn: $settings.showSidebar)
                    Toggle("認識テキスト字幕を表示", isOn: $settings.showRecognizedTranscript)
                }
                .toggleStyle(StudioToggleStyle(accent: settings.theme.accentColor))

                StudioDivider(.horizontal, style: .etched)

                // 録音プライバシー設定
                VStack(alignment: .leading, spacing: 8) {
                    NativeSectionHeader("録音データの保持", systemImage: "lock.shield")
                    StudioSegmentedControl(
                        selection: $settings.recordingRetentionPolicy,
                        items: [
                            StudioSegmentedItem(.deleteAfterTranscribe, label: "即時削除"),
                            StudioSegmentedItem(.keepSevenDays, label: "7日保持"),
                            StudioSegmentedItem(.keepManual, label: "手動")
                        ],
                        accent: settings.theme.accentColor,
                        compact: true
                    )
                    Button("保存済み録音データを全削除") {
                        _ = RecordingPrivacyManager.deleteAllRecordings()
                    }
                    .buttonStyle(StudioButtonStyle(.ghost, accent: StudioPalette.signalAmber, compact: true))
                }

                StudioDivider(.horizontal, style: .etched)

                // マイク入力診断
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        NativeSectionHeader("マイク入力", systemImage: "mic")
                        Spacer()
                        Button {
                            audioDevices.refreshDevices()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
                    }

                    HStack(spacing: 7) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(settings.theme.accentColor)
                        Text(audioDevices.defaultInputDeviceName)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(StudioPalette.chassisBase))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 1))

                    HStack(spacing: 6) {
                        Button("サウンド") { audioDevices.openSoundInputSettings() }
                        Button("マイク権限") { audioDevices.openPrivacyMicSettings() }
                        Button("音声認識") { audioDevices.openPrivacySpeechSettings() }
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
                }

                if let updateManager {
                    StudioDivider(.horizontal, style: .etched)
                    SettingsUpdateSectionView(
                        settings: settings,
                        updateManager: updateManager
                    )
                }

                if let onReplayTutorial {
                    StudioDivider(.horizontal, style: .etched)
                    VStack(alignment: .leading, spacing: 8) {
                        NativeSectionHeader("サポート", systemImage: "questionmark.circle")
                        Button {
                            dismiss()
                            onReplayTutorial()
                        } label: {
                            Label("チュートリアルをもう一度見る", systemImage: "sparkles")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 368, height: 640)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
        .onAppear {
            audioDevices.refreshDevices()
            serverManager.refreshEnvironment()
        }
    }
}

private struct CohereLocalDiagnosticsCard: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var serverManager: CohereLocalServerManager

    @State private var isLogsExpanded = false
    @State private var copiedInstall = false
    @State private var copiedLogs = false

    private var accent: Color { settings.theme.accentColor }

    private var statusInfo: (color: Color, label: String, canStop: Bool) {
        switch serverManager.status {
        case .runningManaged(let port, let name):
            return (StudioPalette.signalEmerald, "稼働中 (自動起動 :\(port) • \(name))", true)
        case .runningExternal(let port):
            return (StudioPalette.signalEmerald, "既存サーバー接続中 (:\(port))", false)
        case .starting(let port, let detail):
            return (StudioPalette.signalAmber, "起動中 (:\(port)) • \(detail)", true)
        case .unavailable(let reason):
            return (StudioPalette.signalAmber, reason, false)
        case .stopped:
            return (StudioPalette.inkTertiary, "停止中（使用時に自動起動）", false)
        }
    }

    private var visibleLogs: [String] {
        Array(serverManager.recentLogs.suffix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                VisualStatusBeacon(
                    state: {
                        switch serverManager.status {
                        case .runningManaged, .runningExternal: return .live
                        case .starting: return .starting
                        case .unavailable: return .warning
                        case .stopped: return .idle
                        }
                    }(),
                    accent: StudioPalette.signalEmerald,
                    size: 6.5
                )
                Text(statusInfo.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))

            HStack(spacing: 6) {
                Button("起動 / 再起動") {
                    Task {
                        _ = await serverManager.ensureRunning(
                            preferredPort: settings.cohereLocalPort,
                            modelID: settings.cohereModelID
                        )
                    }
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))

                Button("停止") {
                    serverManager.stopManagedServer()
                }
                .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))
                .disabled(!statusInfo.canStop)

                Button("再診断") {
                    serverManager.refreshEnvironment()
                }
                .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))
            }

            if !serverManager.environmentReport.isRuntimeAvailable {
                VStack(alignment: .leading, spacing: 6) {
                    Text(serverManager.environmentReport.summary)
                        .font(.system(size: 10))
                        .foregroundStyle(StudioPalette.signalAmber)
                        .lineLimit(2)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(serverManager.environmentReport.installCommand, forType: .string)
                        copiedInstall = true
                    } label: {
                        Label(
                            copiedInstall ? "導入コマンドをコピー済み" : "導入コマンドをコピー (\(serverManager.environmentReport.installCommand))",
                            systemImage: copiedInstall ? "checkmark" : "terminal"
                        )
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: StudioPalette.signalAmber, compact: true))
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.signalAmber.opacity(0.6), lineWidth: 1))
            }

            VStack(alignment: .leading, spacing: 4) {
                Toggle("裏で自動起動", isOn: $settings.autoStartLocalCohere)
                Toggle("障害時は Apple 純正へ自動フォールバック", isOn: $settings.autoFallbackToAppleSpeech)
                Toggle("ローカル不可時にクラウド API へ切替", isOn: $settings.allowCloudFallback)
            }
            .toggleStyle(StudioToggleStyle(accent: accent))

            HStack(spacing: 6) {
                Button {
                    isLogsExpanded.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: isLogsExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                        Text("直近ログ (\(serverManager.recentLogs.count))")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(StudioPalette.inkTertiary)
                }
                .buttonStyle(.plain)

                Spacer()

                if !serverManager.recentLogs.isEmpty {
                    Button(copiedLogs ? "コピー済み" : "ログコピー") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(serverManager.recentLogs.joined(separator: "\n"), forType: .string)
                        copiedLogs = true
                    }
                    .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))
                }
            }

            if isLogsExpanded {
                VStack(alignment: .leading, spacing: 2) {
                    if visibleLogs.isEmpty {
                        Text("ログはまだありません")
                            .foregroundStyle(StudioPalette.inkTertiary)
                    } else {
                        ForEach(Array(visibleLogs.enumerated()), id: \.offset) { _, line in
                            Text(line)
                                .foregroundStyle(StudioPalette.inkSecondary)
                                .lineLimit(2)
                        }
                    }
                }
                .font(.system(size: 9.5, design: .monospaced))
                .padding(7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))
            }
        }
    }
}
