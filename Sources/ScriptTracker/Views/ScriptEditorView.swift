import SwiftUI

public struct ScriptEditorView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings

    @State private var showInspector = true

    private struct CueChip: Identifiable {
        let id = UUID()
        let label: String
        let snippet: String
        let icon: String
        let color: Color
        let needsNewline: Bool
    }

    private let cueChips: [CueChip] = [
        CueChip(label: "## 見出し", snippet: "## 新しいセクション\n", icon: "number", color: StudioPalette.signalCyan, needsNewline: true),
        CueChip(label: "$数式$", snippet: "$E = mc^2$", icon: "function", color: StudioPalette.signalCyan, needsNewline: false),
        CueChip(label: "$$数式ブロック$$", snippet: "$$\n\\frac{1}{N} \\sum_{i=1}^{N} (y_i - \\hat{y}_i)^2\n$$\n", icon: "x.squareroot", color: StudioPalette.signalEmerald, needsNewline: true),
        CueChip(label: "[スライド切替]", snippet: "[スライド切替] ", icon: "rectangle.on.rectangle", color: StudioPalette.signalAmber, needsNewline: false),
        CueChip(label: "[間を空ける]", snippet: "[間を空ける] ", icon: "pause.circle", color: StudioPalette.signalCyan, needsNewline: false),
        CueChip(label: "[ゆっくり]", snippet: "[ゆっくり] ", icon: "tortoise.fill", color: StudioPalette.signalCyan, needsNewline: false),
        CueChip(label: "[強調]", snippet: "[強調] ", icon: "speaker.wave.3.fill", color: StudioPalette.onAirRed, needsNewline: false),
        CueChip(label: "[笑顔]", snippet: "[笑顔] ", icon: "face.smiling.fill", color: StudioPalette.signalEmerald, needsNewline: false),
        CueChip(label: "[デモ開始]", snippet: "[デモ開始] ", icon: "laptopcomputer", color: StudioPalette.signalAmber, needsNewline: false)
    ]

    public init(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public var body: some View {
        VStack(spacing: 0) {
            saveAndActionBar
            StudioDivider(.horizontal, style: .hairline)
            cueInsertionBar
            StudioDivider(.horizontal, style: .hairline)

            HStack(spacing: 0) {
                editorMainColumn
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                if showInspector {
                    StudioDivider(.vertical)
                    timingInspector
                        .frame(width: 272)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .background(StudioPalette.canvasSurface)
    }

    // MARK: - Top Status & Icon Actions

    private var saveAndActionBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.saveStatusLabel.contains("保存中") ? StudioPalette.signalAmber : StudioPalette.signalEmerald)
                    .frame(width: 6, height: 6)
                Text(viewModel.saveStatusLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(StudioPalette.chassisBase))
            .overlay(Capsule().strokeBorder(StudioPalette.hairline, lineWidth: 0.75))

            if let fileName = viewModel.linkedFileName {
                Label(fileName, systemImage: "link")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                viewModel.saveCurrentScript()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("今すぐ保存（外部ファイル連携時は上書き）⌘S")

            Menu {
                Button("別名で保存...") {
                    viewModel.saveScriptFileAs()
                }
                Button("時刻付きMarkdownを書き出し...") {
                    viewModel.exportTimedScript()
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .frame(width: 28, height: 24)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("別名保存・時刻付き出力")

            Button {
                let opening = !showInspector
                withAnimation(opening ? ElasticMotion.elasticArchOpen : ElasticMotion.liquidClose) {
                    showInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(showInspector ? settings.theme.accentColor : StudioPalette.inkSecondary)
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("時間配分インスペクターの表示切替")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(StudioPalette.shellSurface.opacity(0.6))
    }

    // MARK: - Compact Cue & TeX Insertion Strip

    private var cueInsertionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                StudioSectionLabel("INSERT")
                    .padding(.trailing, 4)

                ForEach(cueChips) { chip in
                    Button {
                        insertSnippet(chip)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: chip.icon)
                                .font(.system(size: 9.5, weight: .bold))
                            Text(chip.label)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(chip.color.opacity(0.95))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(chip.color.opacity(0.10))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(chip.color.opacity(0.28), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.07, pressScaleY: 0.90))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6.5)
        }
        .background(StudioPalette.canvasSurface)
    }

    // MARK: - Studio Writing Canvas

    private var editorMainColumn: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("発表タイトルを入力...", text: $viewModel.currentTitle)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .onChange(of: viewModel.currentTitle) { _, _ in
                        viewModel.handleTitleChanged()
                    }

                Menu {
                    Button("5分LT構成テンプレートを挿入") {
                        viewModel.rawScript = SampleScripts.ltTemplate
                        viewModel.handleEditorContentChanged()
                    }
                    Button("研究・卒論発表テンプレートを挿入") {
                        viewModel.rawScript = SampleScripts.researchTemplate
                        viewModel.handleEditorContentChanged()
                    }
                    Button("クリップボードの内容を貼り付け") {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            viewModel.rawScript = text
                            viewModel.handleEditorContentChanged()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 11))
                        Text("テンプレート")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.cardSurface))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 12)

            StudioDivider(.horizontal, style: .fade)
                .padding(.horizontal, 28)

            ZStack(alignment: .topLeading) {
                if viewModel.rawScript.isEmpty {
                    Text("ここに発表原稿を書いてください。\n\n• 「## セクション名」で見出し区切り\n• 「$E = mc^2$」「$$...$$」でTeX数式を自動レンダリング\n• 「[ゆっくり]」「[スライド切替]」で演出キュー（音声追従を邪魔しません）")
                        .font(.system(size: 15))
                        .foregroundStyle(StudioPalette.inkTertiary)
                        .lineSpacing(6)
                        .padding(.horizontal, 32)
                        .padding(.vertical, 20)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $viewModel.rawScript)
                    .font(.system(size: 15.5))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .lineSpacing(8)
                    .scrollContentBackground(.hidden)
                    .focusEffectDisabled()
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .onChange(of: viewModel.rawScript) { _, _ in
                        viewModel.handleEditorContentChanged()
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(StudioPalette.canvasSurface)
    }

    // MARK: - Right Telemetry Timing Inspector

    private var timingInspector: some View {
        let estimated = viewModel.parsedScript.estimatedTotalDuration
        let target = settings.targetDurationMinutes * 60.0
        let diff = estimated - target
        let isOver = diff > 10
        let sections = computeSections()

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                StudioSectionLabel("DURATION TELEMETRY")

                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("推定合計")
                            .font(.system(size: 10))
                            .foregroundStyle(StudioPalette.inkTertiary)
                        Text(formatClock(estimated))
                            .font(.system(size: 26, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(StudioPalette.inkPrimary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("目標")
                            .font(.system(size: 10))
                            .foregroundStyle(StudioPalette.inkTertiary)
                        Text(formatClock(target))
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(StudioPalette.inkSecondary)
                    }
                }

                HStack(spacing: 6) {
                    Circle()
                        .fill(isOver ? StudioPalette.onAirRed : StudioPalette.signalEmerald)
                        .frame(width: 6, height: 6)
                    Text(isOver
                         ? "目標より約 \(formatClock(diff)) オーバー"
                         : "目標内（余裕 \(formatClock(max(0, -diff)))）")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isOver ? StudioPalette.onAirRed : StudioPalette.inkPrimary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((isOver ? StudioPalette.onAirRed : StudioPalette.signalEmerald).opacity(0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder((isOver ? StudioPalette.onAirRed : StudioPalette.signalEmerald).opacity(0.32), lineWidth: 0.75)
                )

                HStack {
                    Text("\(viewModel.parsedScript.totalCharacters) CHARS")
                    Spacer()
                    Text("\(viewModel.parsedScript.sentences.count) LINES")
                }
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(StudioPalette.inkTertiary)
            }
            .padding(14)

            StudioDivider(.horizontal, style: .etched)

            HStack {
                StudioSectionLabel("SECTIONS")
                Spacer()
                Text("\(sections.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 7) {
                    ForEach(Array(sections.enumerated()), id: \.offset) { idx, sec in
                        let pct = estimated > 0 ? min(1, sec.duration / estimated) : 0
                        JellyRubberCard(appearIndex: idx) {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(String(format: "%02d %@", idx + 1, sec.title))
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(StudioPalette.inkPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(formatClock(sec.duration))
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(settings.theme.accentColor)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.06))
                                        Capsule().fill(settings.theme.accentColor.opacity(0.8))
                                            .frame(width: max(4, geo.size.width * pct))
                                    }
                                }
                                .frame(height: 3)

                                HStack {
                                    Text("\(sec.charCount)字")
                                    Spacer()
                                    Text("\(Int((pct * 100).rounded()))%")
                                }
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(StudioPalette.inkTertiary)
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(StudioPalette.cardSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(StudioPalette.hairline, lineWidth: 0.75)
                            )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
        }
        .background(StudioPalette.shellSurface)
    }

    private func insertSnippet(_ chip: CueChip) {
        if chip.needsNewline, !viewModel.rawScript.isEmpty, !viewModel.rawScript.hasSuffix("\n") {
            viewModel.rawScript.append("\n\n")
        }
        viewModel.rawScript.append(chip.snippet)
        viewModel.handleEditorContentChanged()
    }

    private func computeSections() -> [(title: String, charCount: Int, duration: TimeInterval)] {
        var result: [(title: String, charCount: Int, duration: TimeInterval)] = []
        for sentence in viewModel.parsedScript.sentences {
            let title = sentence.sectionTitle ?? "本文"
            let chars = ScriptCueParser.strippingCues(from: sentence.text).count
            if let last = result.last, last.title == title {
                result[result.count - 1].charCount += chars
                result[result.count - 1].duration += sentence.estimatedDuration
            } else {
                result.append((title: title, charCount: chars, duration: sentence.estimatedDuration))
            }
        }
        return result
    }

    private func formatClock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
