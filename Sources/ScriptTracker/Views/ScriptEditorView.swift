import AppKit
import SwiftUI

public struct ScriptEditorView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings

    @StateObject private var editorController = StudioTextEditorController()
    @State private var selectedNSRange: NSRange = NSRange(location: 0, length: 0)
    @State private var selectionMetrics: EditorSelectionMetrics = .empty
    @State private var sectionOffsets: [EditorSectionOffset] = []
    @State private var pendingOverwrite: PendingOverwriteRequest?

    private struct PendingOverwriteRequest: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let confirmLabel: String
        let newText: String
        let actionName: String
    }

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
        ZStack {
            VStack(spacing: 0) {
                saveAndActionBar
                StudioDivider(.horizontal, style: .hairline)

                if viewModel.library.isReadOnlyRecoveryMode {
                    readOnlyRecoveryBanner
                    StudioDivider(.horizontal, style: .hairline)
                }

                cueInsertionBar
                StudioDivider(.horizontal, style: .hairline)

                HStack(spacing: 0) {
                    editorMainColumn
                        .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                    if viewModel.isShowingInspector {
                        StudioDivider(.vertical)
                        timingInspector
                            .frame(width: 272)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
            .background(StudioPalette.canvasSurface)

            if let request = pendingOverwrite {
                StudioConfirmOverwriteModal(
                    title: request.title,
                    message: request.message,
                    confirmLabel: request.confirmLabel,
                    onConfirm: {
                        let target = request
                        pendingOverwrite = nil
                        applyUndoableFullReplace(target.newText, actionName: target.actionName)
                    },
                    onCancel: {
                        pendingOverwrite = nil
                    }
                )
                .zIndex(100)
            }
        }
        .onAppear {
            recalculateMetrics()
            syncSearchHighlights()
        }
        .onChange(of: viewModel.rawScript) { _, _ in
            recalculateMetrics()
            if viewModel.isFindBarPresented {
                viewModel.refreshFindMatches()
            }
        }
        .onChange(of: settings.language) { _, _ in
            recalculateMetrics()
        }
        .onChange(of: viewModel.findMatches) { _, _ in
            syncSearchHighlights()
        }
        .onChange(of: viewModel.activeFindMatchIndex) { _, newIndex in
            syncSearchHighlights()
            if let idx = newIndex, idx >= 0, idx < viewModel.findMatches.count {
                editorController.scrollToAndSelect(viewModel.findMatches[idx].nsRange)
            }
        }
        .onChange(of: viewModel.isFindBarPresented) { _, presented in
            if presented {
                syncSearchHighlights()
            } else {
                editorController.clearSearchHighlights()
                editorController.focusEditor()
            }
        }
    }

    // MARK: - Top Status & Icon Actions

    private var saveAndActionBar: some View {
        HStack(spacing: 10) {
            saveStatusBadge

            if let fileName = viewModel.linkedFileName {
                Label(fileName, systemImage: "link")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                if viewModel.isFindBarPresented {
                    viewModel.closeFindBar()
                } else {
                    viewModel.openFindBar(withReplace: false)
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(viewModel.isFindBarPresented ? settings.theme.accentColor : StudioPalette.inkSecondary)
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("原稿内を検索 (⌘F)")

            Button {
                viewModel.saveCurrentScript()
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("今すぐ保存（連携先に変更があれば確認）⌘S")

            Menu {
                Button("現在の原稿を複製 (⌘D)") {
                    viewModel.duplicateCurrentScript()
                }
                Button("別名で保存... (⌘⇧S)") {
                    viewModel.saveScriptFileAs()
                }
                Button("時刻付きMarkdownを書き出し... (⌘⇧E)") {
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
            .help("複製・別名保存・時刻付き出力")

            Button {
                let opening = !viewModel.isShowingInspector
                withAnimation(opening ? ElasticMotion.elasticArchOpen : ElasticMotion.liquidClose) {
                    viewModel.isShowingInspector.toggle()
                }
            } label: {
                Image(systemName: "sidebar.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(viewModel.isShowingInspector ? settings.theme.accentColor : StudioPalette.inkSecondary)
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("時間配分インスペクターの表示切替 (⌘⌥I)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(StudioPalette.shellSurface.opacity(0.6))
    }

    @ViewBuilder
    private var saveStatusBadge: some View {
        switch viewModel.library.saveStatus {
        case .saved:
            statusPill(dotColor: StudioPalette.signalEmerald, text: viewModel.saveStatusLabel, isError: false)
        case .saving, .unsaved:
            statusPill(dotColor: StudioPalette.signalAmber, text: viewModel.saveStatusLabel, isError: false)
        case .error:
            Button {
                viewModel.saveCurrentScript()
            } label: {
                statusPill(dotColor: StudioPalette.onAirRed, text: "\(viewModel.saveStatusLabel)（クリックで再試行）", isError: true)
            }
            .buttonStyle(.plain)
            .help("クリックして保存を再試行します")
        }
    }

    private func statusPill(dotColor: Color, text: String, isError: Bool) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(dotColor)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 10.5, weight: isError ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(isError ? StudioPalette.onAirRed : StudioPalette.inkSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(isError ? StudioPalette.onAirRed.opacity(0.14) : StudioPalette.chassisBase))
        .overlay(Capsule().strokeBorder(isError ? StudioPalette.onAirRed.opacity(0.6) : StudioPalette.hairline, lineWidth: 0.75))
    }

    private var readOnlyRecoveryBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(StudioPalette.signalAmber)

            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.library.lastCorruptedBackupURL == nil
                     ? "読み取り専用リカバリモード（元データの退避が必要です）"
                     : "読み取り専用リカバリモード（元データを退避済み）")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                Text("scripts.json の読み込みに失敗したため既存ファイルを保護しています。退避ファイルを確認するか、ライブラリを初期化して続行してください。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if let backupURL = viewModel.library.lastCorruptedBackupURL {
                Button("退避フォルダを開く") {
                    NSWorkspace.shared.activateFileViewerSelecting([backupURL])
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
            }

            Button("新規初期化して編集再開") {
                viewModel.library.exitRecoveryModeAndResetLibrary()
                if case .error = viewModel.library.saveStatus {
                    viewModel.errorMessage = viewModel.library.saveStatus.displayLabel
                } else {
                    viewModel.showToast("ライブラリを再初期化しました", icon: "checkmark.circle.fill", tint: StudioPalette.signalEmerald)
                }
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: settings.theme.accentColor, compact: true))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(StudioPalette.signalAmber.opacity(0.12))
    }

    // MARK: - Compact Cue & TeX Insertion Strip

    private var cueInsertionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudioPalette.inkTertiary)
                    .padding(.trailing, 4)
                    .help("キュー・数式を挿入")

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
                    .disabled(viewModel.library.isReadOnlyRecoveryMode)
                    .help("カーソル位置に「\(chip.label)」を挿入")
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
            if viewModel.isFindBarPresented {
                EditorFindReplaceBar(
                    query: $viewModel.findQuery,
                    replaceText: $viewModel.replaceQuery,
                    isReplaceExpanded: $viewModel.isReplaceBarExpanded,
                    isCaseSensitive: $viewModel.findCaseSensitive,
                    isRegularExpression: $viewModel.findUseRegex,
                    matchCount: viewModel.findMatches.count,
                    activeIndex: viewModel.activeFindMatchIndex,
                    activeSectionTitle: viewModel.activeFindMatchSectionTitle,
                    errorMessage: viewModel.findErrorMessage,
                    allowReplace: !viewModel.library.isReadOnlyRecoveryMode,
                    accentColor: settings.theme.accentColor,
                    focusTrigger: viewModel.findFocusTrigger,
                    onFindNext: { viewModel.findNext() },
                    onFindPrevious: { viewModel.findPrevious() },
                    onReplaceCurrent: { performReplaceCurrent() },
                    onReplaceAll: { performReplaceAll() },
                    onClose: { viewModel.closeFindBar() }
                )
            }

            HStack(spacing: 10) {
                TextField("発表タイトルを入力...", text: $viewModel.currentTitle)
                    .textFieldStyle(.plain)
                    .focusEffectDisabled()
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .disabled(viewModel.library.isReadOnlyRecoveryMode)
                    .onChange(of: viewModel.currentTitle) { _, _ in
                        viewModel.handleTitleChanged()
                    }

                Menu {
                    Button("5分LT構成テンプレートを挿入") {
                        requestOverwrite(
                            with: SampleScripts.ltTemplate,
                            title: "5分LTテンプレートを適用しますか？",
                            message: "現在の本文はテンプレートで置き換えられます。適用後も ⌘Z で元に戻せます。",
                            confirmLabel: "置き換える",
                            actionName: "テンプレート適用"
                        )
                    }
                    Button("研究・卒論発表テンプレートを挿入") {
                        requestOverwrite(
                            with: SampleScripts.researchTemplate,
                            title: "研究発表テンプレートを適用しますか？",
                            message: "現在の本文はテンプレートで置き換えられます。適用後も ⌘Z で元に戻せます。",
                            confirmLabel: "置き換える",
                            actionName: "テンプレート適用"
                        )
                    }
                    Divider()
                    Button("クリップボードの内容で置き換え") {
                        pasteFromClipboardWithConfirmation()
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
                .disabled(viewModel.library.isReadOnlyRecoveryMode)
            }
            .padding(.horizontal, 28)
            .padding(.top, 18)
            .padding(.bottom, 12)

            StudioDivider(.horizontal, style: .fade)
                .padding(.horizontal, 28)

            ZStack(alignment: .topLeading) {
                if viewModel.rawScript.isEmpty {
                    Text("ここに発表原稿を書いてください。\n\n• 「## セクション名」で見出し区切り\n• 「$E = mc^2$」「$$...$$」でTeX数式を自動レンダリング\n• 「[ゆっくり]」「[スライド切替]」で演出キュー（音声追従を邪魔しません）")
                        .font(.system(size: CGFloat(settings.editorFontSize)))
                        .foregroundStyle(StudioPalette.inkTertiary)
                        .lineSpacing(8)
                        .padding(.horizontal, 30)
                        .padding(.vertical, 16)
                        .allowsHitTesting(false)
                }

                StudioTextEditor(
                    text: $viewModel.rawScript,
                    configuration: StudioTextEditorConfiguration(
                        fontSize: CGFloat(settings.editorFontSize),
                        lineSpacing: 8
                    ),
                    controller: editorController,
                    isEditable: !viewModel.library.isReadOnlyRecoveryMode,
                    onSelectionChange: { newRange in
                        selectedNSRange = newRange
                        recalculateMetrics()
                    }
                )
                .onChange(of: viewModel.rawScript) { _, _ in
                    viewModel.handleEditorContentChanged()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            EditorStatusBar(
                metrics: selectionMetrics,
                editorFontSize: settings.editorFontSize,
                accentColor: settings.theme.accentColor,
                onZoomOut: { viewModel.zoomOut() },
                onZoomIn: { viewModel.zoomIn() },
                onZoomReset: { viewModel.zoomReset() }
            )
        }
        .background(StudioPalette.canvasSurface)
    }

    // MARK: - Right Telemetry Timing Inspector

    private var timingInspector: some View {
        let estimated = viewModel.parsedScript.estimatedTotalDuration
        let target = settings.targetDurationMinutes * 60.0
        let diff = estimated - target
        let isOver = diff > 10

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                NativeSectionHeader("発表時間の目安", systemImage: "clock", accent: settings.theme.accentColor)

                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("推定合計")
                            .font(.system(size: 10))
                            .foregroundStyle(StudioPalette.inkTertiary)
                        Text(EditorMetricsCalculator.formatClock(estimated))
                            .font(.system(size: 26, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(StudioPalette.inkPrimary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("目標")
                            .font(.system(size: 10))
                            .foregroundStyle(StudioPalette.inkTertiary)
                        Text(EditorMetricsCalculator.formatClock(target))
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
                         ? "目標より約 \(EditorMetricsCalculator.formatClock(diff)) オーバー"
                         : "目標内（余裕 \(EditorMetricsCalculator.formatClock(max(0, -diff)))）")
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
                    Label("\(viewModel.parsedScript.totalCharacters)字", systemImage: "character.cursor.ibeam")
                    Spacer()
                    Label("\(viewModel.parsedScript.sentences.count)文", systemImage: "text.alignleft")
                }
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(StudioPalette.inkTertiary)
            }
            .padding(14)

            StudioDivider(.horizontal, style: .etched)

            HStack {
                NativeSectionHeader("セクション", systemImage: "list.bullet.indent")
                Spacer()
                Text("\(sectionOffsets.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)

            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 7) {
                    ForEach(Array(sectionOffsets.enumerated()), id: \.element.id) { idx, sec in
                        let pct = estimated > 0 ? min(1, sec.estimatedDuration / estimated) : 0
                        let isActive = selectionMetrics.currentSectionTitle == sec.title
                        JellyRubberCard(appearIndex: idx) {
                            Button {
                                editorController.scrollToAndSelect(sec.nsRange)
                                editorController.focusEditor()
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(String(format: "%02d %@", idx + 1, sec.title))
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(isActive ? StudioPalette.inkPrimary : StudioPalette.inkPrimary.opacity(0.9))
                                            .lineLimit(1)
                                        Spacer()
                                        Text(EditorMetricsCalculator.formatClock(sec.estimatedDuration))
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(settings.theme.accentColor)
                                    }
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule().fill(Color.white.opacity(0.06))
                                            Capsule().fill(settings.theme.accentColor.opacity(isActive ? 1.0 : 0.75))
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
                                        .fill(isActive ? StudioPalette.elevatedSurface : StudioPalette.cardSurface)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(isActive ? settings.theme.accentColor : StudioPalette.hairline, lineWidth: isActive ? 1.2 : 0.75)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.02, pressScaleY: 0.96, enableHaptic: false))
                            .help("「\(sec.title)」へジャンプ")
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 14)
            }
        }
        .background(StudioPalette.shellSurface)
    }

    // MARK: - Actions

    private func insertSnippet(_ chip: CueChip) {
        guard !viewModel.library.isReadOnlyRecoveryMode else { return }
        editorController.insertSnippetAtCaret(
            chip.snippet,
            needsNewline: chip.needsNewline,
            actionName: "キュー挿入"
        )
    }

    private func pasteFromClipboardWithConfirmation() {
        guard !viewModel.library.isReadOnlyRecoveryMode else { return }
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            return
        }
        requestOverwrite(
            with: text,
            title: "クリップボードの内容で置き換えますか？",
            message: "現在の本文はクリップボードのテキストで置き換えられます。適用後も ⌘Z で元に戻せます。",
            confirmLabel: "置き換える",
            actionName: "クリップボード貼付"
        )
    }

    private func requestOverwrite(
        with newText: String,
        title: String,
        message: String,
        confirmLabel: String,
        actionName: String
    ) {
        guard !viewModel.library.isReadOnlyRecoveryMode else { return }
        if viewModel.rawScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyUndoableFullReplace(newText, actionName: actionName)
        } else {
            pendingOverwrite = PendingOverwriteRequest(
                title: title,
                message: message,
                confirmLabel: confirmLabel,
                newText: newText,
                actionName: actionName
            )
        }
    }

    private func applyUndoableFullReplace(_ newText: String, actionName: String) {
        let fullRange = NSRange(location: 0, length: (viewModel.rawScript as NSString).length)
        editorController.replaceRange(fullRange, with: newText, actionName: actionName)
    }

    private func performReplaceCurrent() {
        guard !viewModel.library.isReadOnlyRecoveryMode else { return }
        guard let idx = viewModel.activeFindMatchIndex,
              idx >= 0,
              idx < viewModel.findMatches.count else {
            return
        }
        let match = viewModel.findMatches[idx]
        editorController.replaceRange(match.nsRange, with: viewModel.replaceQuery, actionName: "置換")
        viewModel.refreshFindMatches()
    }

    private func performReplaceAll() {
        guard !viewModel.library.isReadOnlyRecoveryMode else { return }
        let ranges = viewModel.findMatches.map(\.nsRange)
        guard !ranges.isEmpty else { return }
        editorController.replaceAllMatches(ranges: ranges, replacement: viewModel.replaceQuery, actionName: "すべて置換")
        viewModel.showToast("\(ranges.count)件を置換しました（⌘Z で元に戻せます）", icon: "checkmark.circle.fill", tint: StudioPalette.signalEmerald)
        viewModel.refreshFindMatches()
    }

    private func syncSearchHighlights() {
        guard viewModel.isFindBarPresented else {
            editorController.clearSearchHighlights()
            return
        }
        editorController.applySearchHighlights(
            matches: viewModel.findMatches.map(\.nsRange),
            activeIndex: viewModel.activeFindMatchIndex
        )
    }

    private func recalculateMetrics() {
        selectionMetrics = EditorMetricsCalculator.calculate(
            in: viewModel.rawScript,
            selectedNSRange: selectedNSRange,
            language: settings.language
        )
        sectionOffsets = EditorMetricsCalculator.computeSections(
            in: viewModel.rawScript,
            language: settings.language
        )
    }
}
