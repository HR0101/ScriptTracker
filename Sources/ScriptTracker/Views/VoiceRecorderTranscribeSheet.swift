import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct VoiceRecorderTranscribeSheet: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings
    public var onClose: () -> Void

    @ObservedObject private var service: FullAudioTranscriptionService
    @State private var copied = false
    @State private var isConfirmingDiscard = false
    @State private var isConfirmingStop = false

    public init(
        viewModel: ScriptTrackerViewModel,
        settings: AppSettings,
        onClose: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self.onClose = onClose
        self.service = viewModel.voiceTranscription
    }

    private var accent: Color { settings.theme.accentColor }

    public var body: some View {
        VStack(spacing: 0) {
            // MARK: - Header
            HStack(spacing: 12) {
                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(accent)

                HStack(spacing: 8) {
                    Text("録音して全文を文字起こし")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                    VisualEngineBadge(
                        engineType: settings.speechEngine,
                        isListening: service.isRecording,
                        isStarting: service.isTranscribing,
                        isFallback: viewModel.asrCoordinator.isFallbackActive
                    )
                }

                Spacer()

                Button("閉じる") {
                    if service.isRecording || service.isTranscribing {
                        isConfirmingStop = true
                    } else {
                        close()
                    }
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .keyboardShortcut(.cancelAction)
                .panelCloseFocus()
                .confirmationDialog("進行中の録音・文字起こしを中止しますか？", isPresented: $isConfirmingStop, titleVisibility: .visible) {
                    Button("中止して閉じる", role: .destructive, action: close)
                    Button("続ける", role: .cancel) {}
                } message: {
                    Text("文字起こし済みの下書きは残ります。")
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            StudioDivider(.horizontal, style: .etched)

            // MARK: - Recording Deck
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    // Main Record / Stop & Transcribe CTA
                    Button {
                        if service.isRecording {
                            service.stopAndTranscribe(settings: settings, coordinator: viewModel.asrCoordinator)
                        } else {
                            viewModel.stopListening()
                            service.startRecording()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: service.isRecording ? 2 : 6, style: .continuous)
                                .fill(service.isRecording ? StudioPalette.inkPrimary : StudioPalette.chassisBase)
                                .frame(width: 10, height: 10)
                            Text(service.isRecording ? "停止して全文文字起こし" : "録音を開始")
                        }
                        .frame(minWidth: 185)
                    }
                    .buttonStyle(StudioButtonStyle(service.isRecording ? .destructive : .primary, accent: accent))
                    .disabled(service.isTranscribing)

                    // Timecode (text-free status beacon + clock)
                    HStack(spacing: 6) {
                        VisualStatusBeacon(
                            state: service.isRecording ? .live : (service.isTranscribing ? .starting : .idle),
                            accent: accent,
                            size: 6.5
                        )
                        Text(formatClock(service.recordingDuration))
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(StudioPalette.inkPrimary)
                    }

                    // Live Oscilloscope
                    LiveAudioOscilloscope(
                        audioLevel: service.audioLevel,
                        isActive: service.isRecording,
                        accent: accent
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(StudioPalette.chassisBase))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 1))

                    // Import existing audio file
                    Button {
                        openAudioFilePanel()
                    } label: {
                        Label("音声ファイル", systemImage: "folder")
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                    .disabled(service.isRecording || service.isTranscribing)
                    .help(".wav / .m4a / .mp3 ファイルを読み込んで全文文字起こし")
                }

                // Status / Progress strip
                HStack(spacing: 8) {
                    VisualStatusBeacon(
                        state: service.errorMessage != nil ? .warning : (service.isTranscribing ? .starting : (service.isRecording ? .live : .idle)),
                        accent: accent,
                        size: 6
                    )
                    Text(service.errorMessage ?? service.statusMessage)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(service.errorMessage != nil ? StudioPalette.signalAmber : StudioPalette.inkSecondary)
                        .lineLimit(2)
                    Spacer()
                    if !service.transcribedText.isEmpty {
                        Text("\(service.transcribedText.count)字")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(StudioPalette.inkTertiary)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(StudioPalette.cardSurface)

            StudioDivider(.horizontal, style: .hairline)

            // MARK: - Transcribed Text Editor
            ZStack(alignment: .topLeading) {
                if service.transcribedText.isEmpty {
                    Text("ここに文字起こし結果が表示されます。\n\n• 録音→停止でそのまま全文テキスト化\n• 複数回続けて録音すると下に追記されます\n• 完成したテキストは「新規原稿として取り込む」でそのままプロンプターへ送れます")
                        .font(.system(size: 13.5))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .lineSpacing(6)
                        .padding(20)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $service.transcribedText)
                    .font(.system(size: 14.5))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .lineSpacing(6)
                    .scrollContentBackground(.hidden)
                    .focusEffectDisabled()
                    .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StudioPalette.canvasSurface)

            StudioDivider(.horizontal, style: .etched)

            // MARK: - Action Footer
            HStack(spacing: 8) {
                Button("下書きを破棄", role: .destructive) {
                    isConfirmingDiscard = true
                }
                .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))
                .disabled(service.transcribedText.isEmpty || service.isRecording || service.isTranscribing)
                .confirmationDialog("文字起こしの下書きを破棄しますか？", isPresented: $isConfirmingDiscard, titleVisibility: .visible) {
                    Button("破棄", role: .destructive) {
                        service.transcribedText = ""
                        copied = false
                    }
                    Button("キャンセル", role: .cancel) {}
                }

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(service.transcribedText, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "コピー済み" : "全文コピー", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .disabled(service.transcribedText.isEmpty)

                Button {
                    _ = ScriptDocumentIO.saveScriptPanel(
                        content: service.transcribedText,
                        suggestedName: "transcript_\(timestampTag()).txt"
                    )
                } label: {
                    Label("テキスト保存", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .disabled(service.transcribedText.isEmpty)

                Button {
                    viewModel.openSpeechCoachReport(
                        transcript: service.transcribedText,
                        duration: service.transcriptDuration ?? 0
                    )
                    close()
                } label: {
                    Label("スピーチ診断", systemImage: "chart.bar.doc.horizontal")
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .disabled(service.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isRecording || service.isTranscribing)

                Button {
                    viewModel.createScriptFromTranscript(service.transcribedText)
                    close()
                } label: {
                    Label("新規原稿として取り込む", systemImage: "arrow.right.doc.on.clipboard")
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accent, compact: true))
                .disabled(service.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isRecording || service.isTranscribing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(StudioPalette.shellSurface)
        }
        .frame(width: 720, height: 560)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
        .onChange(of: service.transcribedText) { _, _ in copied = false }
        .onDisappear {
            service.cancelAll()
        }
    }

    private func close() {
        service.cancelAll()
        onClose()
    }

    private func openAudioFilePanel() {
        let panel = NSOpenPanel()
        panel.title = "文字起こしする音声ファイルを選択"
        panel.allowedContentTypes = [.wav, .mpeg4Audio, .mp3, .aiff, .audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            service.transcribeImportedAudio(url: url, settings: settings, coordinator: viewModel.asrCoordinator)
        }
    }

    private func formatClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.towardZero)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private func timestampTag() -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd_HHmm"
        return df.string(from: Date())
    }
}
