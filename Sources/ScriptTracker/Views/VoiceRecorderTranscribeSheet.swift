import AppKit
import SwiftUI
import UniformTypeIdentifiers

public struct VoiceRecorderTranscribeSheet: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings
    public var onClose: () -> Void

    @StateObject private var service = FullAudioTranscriptionService()
    @State private var copied = false

    public init(
        viewModel: ScriptTrackerViewModel,
        settings: AppSettings,
        onClose: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self.onClose = onClose
    }

    private var accent: Color { settings.theme.accentColor }

    public var body: some View {
        VStack(spacing: 0) {
            // MARK: - Header
            HStack(spacing: 12) {
                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 2) {
                    StudioSectionLabel("VOICE TRANSCRIBER • \(viewModel.activeEngineTag)")
                    Text("録音して全文を文字起こし")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                }

                Spacer()

                Button("閉じる") {
                    service.cancelAll()
                    onClose()
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .keyboardShortcut(.cancelAction)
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

                    // Timecode
                    VStack(alignment: .leading, spacing: 1) {
                        Text(service.isRecording ? "RECORDING" : (service.isTranscribing ? "TRANSCRIBING" : "DURATION"))
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .tracking(1.1)
                            .foregroundStyle(service.isRecording ? accent : StudioPalette.inkTertiary)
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
                    if service.isTranscribing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)
                    } else {
                        Circle()
                            .fill(service.errorMessage != nil ? StudioPalette.signalAmber : (service.isRecording ? accent : StudioPalette.inkTertiary))
                            .frame(width: 6, height: 6)
                    }
                    Text(service.errorMessage ?? service.statusMessage)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(service.errorMessage != nil ? StudioPalette.signalAmber : StudioPalette.inkSecondary)
                        .lineLimit(2)
                    Spacer()
                    if !service.transcribedText.isEmpty {
                        Text("\(service.transcribedText.count) CHARS")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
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
                        .foregroundStyle(StudioPalette.inkTertiary)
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
                Button("クリア") {
                    service.transcribedText = ""
                    copied = false
                }
                .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))
                .disabled(service.transcribedText.isEmpty)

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
                        duration: max(service.recordingDuration, 1.0)
                    )
                    service.cancelAll()
                    onClose()
                } label: {
                    Label("スピーチ診断", systemImage: "chart.bar.doc.horizontal")
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .disabled(service.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button {
                    viewModel.createScriptFromTranscript(service.transcribedText)
                    service.cancelAll()
                    onClose()
                } label: {
                    Label("新規原稿として取り込む", systemImage: "arrow.right.doc.on.clipboard")
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accent, compact: true))
                .disabled(service.transcribedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(StudioPalette.shellSurface)
        }
        .frame(width: 720, height: 560)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
        .onDisappear {
            service.cancelAll()
        }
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
