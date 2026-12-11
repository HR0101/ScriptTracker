import SwiftUI

public struct TeleprompterView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var settings: AppSettings

    @State private var isHoveringCanvas = false

    public init(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    private enum FlatItem: Identifiable {
        case heading(id: String, index: Int, title: String, targetSentenceID: Int?)
        case sentence(id: String, sentence: ScriptSentence)

        var id: String {
            switch self {
            case .heading(let id, _, _, _): return id
            case .sentence(let id, _): return id
            }
        }
    }

    private var flatItems: [FlatItem] {
        var result: [FlatItem] = []
        let allSentences = viewModel.parsedScript.sentences
        var sectionCounter = 0
        for paragraph in viewModel.parsedScript.paragraphs {
            if paragraph.isHeading {
                sectionCounter += 1
                let title = paragraph.sectionTitle ?? ""
                let nextSentenceID = allSentences.first(where: { $0.paragraphIndex > paragraph.id })?.id
                result.append(.heading(id: "heading-\(paragraph.id)", index: sectionCounter, title: title, targetSentenceID: nextSentenceID))
            } else {
                for sentenceIndex in paragraph.sentenceIndices where sentenceIndex >= 0 && sentenceIndex < allSentences.count {
                    let sentence = allSentences[sentenceIndex]
                    result.append(.sentence(id: "sentence-\(sentence.id)", sentence: sentence))
                }
            }
        }
        return result
    }

    private static func tokenScrollID(_ tokenID: Int) -> String {
        "token-\(tokenID)"
    }

    private var isLive: Bool {
        viewModel.trackingState.isListening || viewModel.isDemoRunning
    }

    public var body: some View {
        ZStack {
            // Studio obsidian canvas
            StudioPalette.canvasSurface

            // Crisp solid 2.5pt ON-AIR top bar (zero gradient)
            if viewModel.trackingState.isListening {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(StudioPalette.onAirRed)
                        .frame(height: 2.5)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            if viewModel.parsedScript.sentences.isEmpty {
                emptyStateView
            } else {
                prompterScrollView
            }

            // Top-right mirror indicator (icon-only visual badge)
            if settings.mirrorMode && (!viewModel.isZenMode || isHoveringCanvas) {
                VStack {
                    HStack {
                        Spacer()
                        Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(settings.theme.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(StudioPalette.elevatedSurface.opacity(0.92)))
                            .overlay(Circle().strokeBorder(settings.theme.accentColor.opacity(0.40), lineWidth: 0.9))
                            .help("ミラー反転表示中")
                            .accessibilityLabel("ミラー反転表示中")
                    }
                    Spacer()
                }
                .padding(16)
            }

            // Zen floating hardware control deck
            if viewModel.isZenMode {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        zenFloatingControls
                            .opacity(isHoveringCanvas ? 1 : 0.16)
                    }
                }
                .padding(24)
                .animation(.easeOut(duration: 0.2), value: isHoveringCanvas)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { isHoveringCanvas = $0 }
        .overlay(alignment: .top) {
            if viewModel.isFindBarPresented {
                EditorFindReplaceBar(
                    query: $viewModel.findQuery,
                    replaceText: $viewModel.replaceQuery,
                    isReplaceExpanded: .constant(false),
                    isCaseSensitive: $viewModel.findCaseSensitive,
                    isRegularExpression: $viewModel.findUseRegex,
                    matchCount: viewModel.activeFindMatchCount,
                    activeIndex: viewModel.activeFindMatchIndex,
                    activeSectionTitle: nil,
                    errorMessage: viewModel.findErrorMessage,
                    allowReplace: false,
                    accentColor: settings.theme.accentColor,
                    focusTrigger: viewModel.findFocusTrigger,
                    onFindNext: { viewModel.findNext() },
                    onFindPrevious: { viewModel.findPrevious() },
                    onReplaceCurrent: {},
                    onReplaceAll: {},
                    onClose: { viewModel.closeFindBar() }
                )
                .frame(maxWidth: 520)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(StudioPalette.specularBorder, lineWidth: 1)
                )
                .padding(.top, 12)
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.16), value: viewModel.isFindBarPresented)
        .onExitCommand {
            if viewModel.isFindBarPresented {
                viewModel.closeFindBar()
            }
        }
    }

    // MARK: - Optical Broadcast Stage

    private var prompterScrollView: some View {
        GeometryReader { geometry in
            let safeHeight = (geometry.size.height.isFinite && geometry.size.height > 0) ? geometry.size.height : 500
            let halfHeight = max(160, safeHeight * 0.48)
            let horizontalPad: CGFloat = viewModel.isZenMode ? 72 : 52
            let optimalMeasure = CGFloat(settings.maxCharsPerLine) * CGFloat(settings.fontSize) * 1.06 + horizontalPad * 2

            ZStack {
                // Fixed center optical reading gate (behind text, zero layout impact)
                opticalReadingGate(height: max(56, CGFloat(settings.fontSize) * 2.15))
                    .position(x: geometry.size.width * 0.5, y: safeHeight * 0.5)
                    .allowsHitTesting(false)

                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: sentenceSpacing) {
                            Color.clear
                                .frame(height: halfHeight)
                                .id("top-spacer")

                            ForEach(flatItems) { item in
                                switch item {
                                case .heading(_, let sectionIndex, let title, let targetSentenceID):
                                    headingView(index: sectionIndex, title: title, targetSentenceID: targetSentenceID)
                                        .id(item.id)
                                case .sentence(_, let sentence):
                                    sentenceBlock(for: sentence)
                                        .id(item.id)
                                }
                            }

                            Color.clear
                                .frame(height: halfHeight)
                                .id("bottom-spacer")
                        }
                        .padding(.horizontal, horizontalPad)
                        .frame(maxWidth: optimalMeasure, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .onAppear {
                        scheduleCenterScroll(using: proxy, animated: false)
                    }
                    .onChange(of: viewModel.currentTokenIndex) { _, _ in
                        guard settings.autoScrollEnabled else { return }
                        scrollToCurrentToken(using: proxy, animated: true)
                    }
                    .onChange(of: settings.autoScrollEnabled) { _, enabled in
                        guard enabled else { return }
                        scrollToCurrentToken(using: proxy, animated: true)
                    }
                    .onChange(of: settings.fontSize) { _, _ in
                        guard settings.autoScrollEnabled else { return }
                        scheduleCenterScroll(using: proxy, animated: false)
                    }
                    .onChange(of: settings.maxCharsPerLine) { _, _ in
                        guard settings.autoScrollEnabled else { return }
                        scheduleCenterScroll(using: proxy, animated: false)
                    }
                    .onChange(of: viewModel.scriptRevision) { _, _ in
                        scheduleCenterScroll(using: proxy, animated: false)
                    }
                    .onChange(of: Int(safeHeight.rounded())) { _, _ in
                        guard settings.autoScrollEnabled else { return }
                        scheduleCenterScroll(using: proxy, animated: false)
                    }
                    .onChange(of: viewModel.teleprompterActiveTokenID) { _, newTokenID in
                        guard let id = newTokenID else { return }
                        withAnimation(.easeInOut(duration: 0.22)) {
                            proxy.scrollTo(Self.tokenScrollID(id), anchor: .center)
                        }
                    }
                }
                .scaleEffect(x: settings.mirrorMode ? -1 : 1, y: 1)

                // Left & right fixed optical eyeline carets (crisp solid, zero blur)
                HStack {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(settings.theme.accentColor)
                        Rectangle()
                            .fill(settings.theme.accentColor)
                            .frame(width: 12, height: 2)
                    }
                    .padding(.leading, 14)

                    Spacer()

                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(settings.theme.accentColor.opacity(0.6))
                            .frame(width: 10, height: 2)
                        Image(systemName: "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(180))
                            .foregroundStyle(settings.theme.accentColor)
                    }
                    .padding(.trailing, 14)
                }
                .position(x: geometry.size.width * 0.5, y: safeHeight * 0.5)
                .allowsHitTesting(false)
            }
        }
    }

    private func opticalReadingGate(height: CGFloat) -> some View {
        ZStack {
            Rectangle()
                .fill(StudioPalette.cardSurface.opacity(0.35))
            VStack {
                Rectangle()
                    .fill(StudioPalette.specularBorder)
                    .frame(height: 1)
                Spacer()
                Rectangle()
                    .fill(StudioPalette.specularBorder)
                    .frame(height: 1)
            }
        }
        .frame(height: height)
    }

    private func scheduleCenterScroll(using proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            scrollToCurrentToken(using: proxy, animated: animated)
        }
    }

    private func scrollToCurrentToken(using proxy: ScrollViewProxy, animated: Bool) {
        let tokens = viewModel.parsedScript.tokens
        guard !tokens.isEmpty else { return }
        let clampedToken = min(max(viewModel.currentTokenIndex, 0), tokens.count - 1)
        let targetID = Self.tokenScrollID(clampedToken)

        if animated {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.94)) {
                proxy.scrollTo(targetID, anchor: .center)
            }
        } else {
            proxy.scrollTo(targetID, anchor: .center)
        }
    }

    // MARK: - Cue-Sheet Section Heading (No pill card clutter)

    private func headingView(index: Int, title: String, targetSentenceID: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            StudioDivider(.horizontal, style: .hairline)
                .padding(.bottom, 4)

            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(settings.theme.accentColor.opacity(0.85))
                    .frame(width: 3, height: max(14, settings.fontSize * 0.56))

                Text(title)
                    .font(.system(size: max(14, settings.fontSize * 0.62), weight: .semibold))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .lineLimit(2)
            }
        }
        .padding(.top, max(24, settings.fontSize * 1.15))
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            if let id = targetSentenceID {
                viewModel.jumpToSentence(id)
            }
        }
    }

    // MARK: - Borderless Continuous Typography Block (Zero Card Boxes)

    private func sentenceBlock(for sentence: ScriptSentence) -> some View {
        let cues = ScriptCueParser.extractCues(from: sentence.text)
        let sentenceTokens = tokens(for: sentence)
        let isPastSentence = sentence.id < viewModel.currentSentenceIndex

        return VStack(alignment: .leading, spacing: 8) {
            if !cues.isEmpty {
                HStack(spacing: 7) {
                    ForEach(cues) { cue in
                        let isAction = (cue.kind == .slide || cue.kind == .demo)
                        let cueColor: Color = isAction ? StudioPalette.signalAmber : StudioPalette.signalCyan
                        HStack(spacing: 4) {
                            Image(systemName: cue.kind.symbolName)
                                .font(.system(size: 10, weight: .bold))
                            Text(cue.label)
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .tracking(0.5)
                        }
                        .foregroundStyle(cueColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(cueColor.opacity(isAction ? 0.16 : 0.09))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .strokeBorder(cueColor.opacity(isAction ? 0.55 : 0.30), lineWidth: 0.75)
                        )
                    }
                }
                .opacity(isPastSentence ? 0.25 : 0.95)
            }

            if sentenceTokens.isEmpty {
                let display = TeXMathParser.replaceMathWithReadableUnicode(
                    in: ScriptCueParser.extractDisplayText(from: sentence.text)
                )
                Text(display.isEmpty ? sentence.text : display)
                    .font(.system(size: settings.fontSize, weight: .medium))
                    .tracking(settings.fontSize * 0.025)
                    .foregroundStyle(StudioPalette.inkPrimary.opacity(isPastSentence ? 0.28 : 0.65))
                    .lineSpacing(settings.lineSpacing)
            } else if sentenceTokens.count == 1,
                      let mathToken = sentenceTokens.first,
                      let latex = mathToken.mathLatex,
                      mathToken.isDisplayMath {
                blueprintMathPlate(token: mathToken, latex: latex)
                    .id(Self.tokenScrollID(mathToken.id))
            } else {
                WordFlowLayout(horizontalSpacing: 0, lineSpacing: max(10, settings.lineSpacing * 1.15)) {
                    ForEach(sentenceTokens) { token in
                        tokenView(token: token)
                            .id(Self.tokenScrollID(token.id))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - Blueprint TeX Formula Plate

    @ViewBuilder
    private func blueprintMathPlate(token: ScriptToken, latex: String) -> some View {
        let currentID = viewModel.currentTokenIndex
        let isCurrent = token.id == currentID
        let isPast = token.id < currentID
        let fgColor = tokenLuminanceColor(tokenID: token.id)

        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: false) {
                MathFormulaView(
                    latex: latex,
                    fontSize: settings.fontSize * 1.06,
                    color: fgColor,
                    isDisplay: true
                )
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .center)
            }

            Image(systemName: "function")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isCurrent ? settings.theme.accentColor : StudioPalette.inkTertiary)
                .frame(width: 22, height: 22)
                .background(StudioPalette.canvasSurface.opacity(0.85), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .padding(8)
                .help("数式ブロック")
                .accessibilityLabel("数式ブロック")
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudioPalette.shellSurface)
        )
        .overlay(alignment: .leading) {
            if isCurrent {
                RoundedRectangle(cornerRadius: 2)
                    .fill(settings.theme.accentColor)
                    .frame(width: 2.5)
                    .padding(.vertical, 6)
                    .shadow(color: settings.theme.accentColor.opacity(0.65), radius: 6)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    viewModel.teleprompterActiveTokenID == token.id
                        ? settings.theme.accentColor
                        : (isCurrent ? settings.theme.accentColor.opacity(0.45) : StudioPalette.hairline),
                    lineWidth: viewModel.teleprompterActiveTokenID == token.id ? 1.5 : 0.75
                )
        )
        .background {
            if viewModel.teleprompterActiveTokenID == token.id {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(settings.theme.accentColor.opacity(0.24))
            } else if viewModel.teleprompterMatchedTokenIDs.contains(token.id) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioPalette.signalAmber.opacity(0.18))
            }
        }
        .opacity(isPast ? 0.35 : 1.0)
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.jumpToToken(token.id)
        }
    }

    // MARK: - Zero-Reflow Optical Word Token

    @ViewBuilder
    private func tokenView(token: ScriptToken) -> some View {
        let currentTokenID = viewModel.currentTokenIndex
        let isCurrentToken = token.id == currentTokenID
        let fgColor = tokenLuminanceColor(tokenID: token.id)

        Group {
            if let latex = token.mathLatex {
                MathFormulaView(
                    latex: latex,
                    fontSize: settings.fontSize * (token.isDisplayMath ? 1.04 : 0.96),
                    color: fgColor,
                    isDisplay: token.isDisplayMath
                )
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.04))
                )
            } else {
                // フォントウェイト(.medium)・サイズ・左右パディング(1.5pt)を完全固定し改行ズレゼロを死守
                Text(token.text)
                    .font(.system(size: settings.fontSize, weight: .medium))
                    .tracking(settings.fontSize * 0.025)
                    .foregroundStyle(fgColor)
                    .padding(.horizontal, 1.5)
                    .padding(.vertical, 2)
            }
        }
        // 改行ズレゼロ厳守の検索ハイライト（幅・フォントウェイト・パディング不変）
        .background {
            if viewModel.teleprompterActiveTokenID == token.id {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(settings.theme.accentColor.opacity(0.38))
            } else if viewModel.teleprompterMatchedTokenIDs.contains(token.id) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(StudioPalette.signalAmber.opacity(0.22))
            }
        }
        .overlay {
            if viewModel.teleprompterActiveTokenID == token.id {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(settings.theme.accentColor.opacity(0.85), lineWidth: 1)
            }
        }
        // レイアウト幅を一切変えないパキッとした3ptソリッドアンダーライン（ぼかし影ゼロ）
        .overlay(alignment: .bottom) {
            if isCurrentToken {
                Rectangle()
                    .fill(settings.theme.accentColor)
                    .frame(height: 3)
                    .offset(y: 3)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.jumpToToken(token.id)
        }
    }

    /// 4段階の非線形明度カーブ（Eye-Voice Span 先読み最適化）
    private func tokenLuminanceColor(tokenID: Int) -> Color {
        let current = viewModel.currentTokenIndex
        if tokenID == current {
            return .white
        }
        if tokenID < current {
            return StudioPalette.inkPrimary.opacity(0.26)
        }
        if tokenID <= current + 8 {
            return StudioPalette.inkPrimary.opacity(0.94)
        }
        return StudioPalette.inkPrimary.opacity(0.48)
    }

    private func tokens(for sentence: ScriptSentence) -> [ScriptToken] {
        let all = viewModel.parsedScript.tokens
        guard sentence.tokenRange.lowerBound >= 0,
              sentence.tokenRange.upperBound <= all.count,
              !sentence.tokenRange.isEmpty else {
            return []
        }
        return Array(all[sentence.tokenRange])
    }

    private var zenFloatingControls: some View {
        HStack(spacing: 6) {
            Button { viewModel.previousSentence() } label: {
                Label("前へ", systemImage: "chevron.up")
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))

            Button { viewModel.nextSentence() } label: {
                Label("次へ", systemImage: "chevron.down")
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))

            Button { viewModel.toggleZenMode() } label: {
                Label("Zen解除", systemImage: "arrow.down.right.and.arrow.up.left")
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: settings.theme.accentColor, compact: true))
        }
        .padding(8)
        .background(
            Capsule(style: .continuous)
                .fill(StudioPalette.shellSurface.opacity(0.94))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(StudioPalette.specularBorder, lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.5), radius: 14, y: 4)
    }

    private var emptyStateView: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(settings.theme.accentColor.opacity(0.12))
                    .frame(width: 68, height: 68)
                    .overlay(Circle().strokeBorder(settings.theme.accentColor.opacity(0.35), lineWidth: 1))
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(settings.theme.accentColor)
            }
            Text("原稿が選択されていません")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(StudioPalette.inkPrimary)
            Text("左サイドバーから新規作成するか、クリップボードからすぐに取り込めます。")
                .font(.system(size: 12.5))
                .foregroundStyle(StudioPalette.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            HStack(spacing: 10) {
                Button("原稿を書き始める") { viewModel.isEditing = true }
                    .buttonStyle(StudioButtonStyle(.primary, accent: settings.theme.accentColor))
                Button("クリップボードから作成") { viewModel.createScriptFromClipboard() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor))
            }
        }
        .padding(32)
    }

    private var sentenceSpacing: CGFloat { max(18, settings.fontSize * 0.56) }
}

// MARK: - Wrapping Word Flow Layout (Finite-Width Safe)

private struct WordFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 0
    var lineSpacing: CGFloat = 8

    private func sanitizeWidth(_ width: CGFloat?) -> CGFloat {
        guard let width, width.isFinite, width > 1 else { return 820 }
        return width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = sanitizeWidth(proposal.width)
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        let totalHeight = rows.reduce(CGFloat(0)) { $0 + $1.height }
            + CGFloat(max(0, rows.count - 1)) * lineSpacing
        let safeHeight = totalHeight.isFinite && totalHeight >= 0 ? totalHeight : 0
        return CGSize(width: maxWidth, height: safeHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = sanitizeWidth(bounds.width)
        let rows = computeRows(maxWidth: maxWidth, subviews: subviews)
        var y = bounds.minY.isFinite ? bounds.minY : 0
        let startX = bounds.minX.isFinite ? bounds.minX : 0

        for row in rows {
            var x = startX
            for item in row.items {
                let yOffset = (row.height - item.size.height) / 2
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + yOffset),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + horizontalSpacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct RowItem {
        let index: Int
        let size: CGSize
    }

    private struct Row {
        var items: [RowItem] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func computeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var currentRow = Row()

        for index in subviews.indices {
            let rawSize = subviews[index].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            let safeW = (rawSize.width.isFinite && rawSize.width >= 0) ? min(rawSize.width, maxWidth) : 0
            let safeH = (rawSize.height.isFinite && rawSize.height >= 0) ? rawSize.height : 0
            let size = CGSize(width: safeW, height: safeH)

            let addW = currentRow.items.isEmpty ? size.width : horizontalSpacing + size.width
            if !currentRow.items.isEmpty && currentRow.width + addW > maxWidth {
                rows.append(currentRow)
                currentRow = Row(items: [RowItem(index: index, size: size)], width: size.width, height: size.height)
            } else {
                currentRow.items.append(RowItem(index: index, size: size))
                currentRow.width += addW
                currentRow.height = max(currentRow.height, size.height)
            }
        }
        if !currentRow.items.isEmpty {
            rows.append(currentRow)
        }
        return rows
    }
}
