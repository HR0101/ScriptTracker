import SwiftUI
import AppKit

/// 本番3秒即答用の構造化Q&Aデッキドロワーセクション．
/// 認知負荷を最小化するため，常時表示は「コード・質問・15秒口頭回答・見る所」に限定し，
/// 30秒詳細版・追い質問・関連コードはクリック展開の2段階開示とする．
public struct StructuredQADrawerSectionView: View {
    @ObservedObject public var knowledgeStore: SessionKnowledgeStore
    @ObservedObject public var displayMonitor: DisplayMirroringMonitor
    public let accent: Color
    public let onImportQADeckFile: () -> Void
    public let onImportListenerFile: () -> Void

    @State private var searchQuery: String = ""
    @State private var selectedCategory: StructuredQACategory? = nil
    @State private var expandedCardIDs: Set<StructuredQACard.ID> = []

    public init(
        knowledgeStore: SessionKnowledgeStore,
        displayMonitor: DisplayMirroringMonitor,
        accent: Color,
        onImportQADeckFile: @escaping () -> Void,
        onImportListenerFile: @escaping () -> Void
    ) {
        self._knowledgeStore = ObservedObject(wrappedValue: knowledgeStore)
        self._displayMonitor = ObservedObject(wrappedValue: displayMonitor)
        self.accent = accent
        self.onImportQADeckFile = onImportQADeckFile
        self.onImportListenerFile = onImportListenerFile
    }

    private var filteredCards: [StructuredQACard] {
        StructuredQADeckParser.search(
            knowledgeStore.qaDeckCards,
            query: searchQuery,
            hideDuplicates: knowledgeStore.hideDuplicateQuestions,
            categoryFilter: selectedCategory
        )
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let warningMessage = externalExposureWarningMessage, !warningMessage.isEmpty {
                externalDisplayWarningBanner(message: warningMessage)
            }

            topActionBar

            if !knowledgeStore.qaDeckCards.isEmpty {
                compactFilterAndOffsetBar

                if !knowledgeStore.passiveASRSuggestions.isEmpty {
                    passiveASRSuggestionStrip
                }

                StudioDivider(.horizontal, style: .hairline)

                cardListSection
            } else {
                StudioDivider(.horizontal, style: .hairline)
                emptyDeckStateView
            }
        }
        .padding(12)
        .background(StudioPalette.canvasSurface)
    }

    // MARK: - 1. 外部投影・ミラーリング警告バー

    private var externalExposureWarningMessage: String? {
        KnowledgeFileSecurityGuard.shouldWarnExternalDisplayExposure(
            isMirroring: displayMonitor.isMirroringActive,
            connectedScreenCount: displayMonitor.connectedScreenCount,
            hasSensitiveQADeckLoaded: !knowledgeStore.qaDeckCards.isEmpty
        )
    }

    private func externalDisplayWarningBanner(message: String) -> some View {
        let isCritical = displayMonitor.isMirroringActive
        let badgeColor = isCritical ? StudioPalette.onAirRed : StudioPalette.signalAmber

        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: isCritical ? "exclamationmark.triangle.fill" : "display.trianglebadge.exclamationmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(badgeColor)

            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioPalette.inkPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(badgeColor.opacity(0.14))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(badgeColor.opacity(0.55), lineWidth: 1)
        )
    }

    // MARK: - 2. 上部操作バー

    private var topActionBar: some View {
        HStack(spacing: 8) {
            StudioSearchField(
                text: $searchQuery,
                placeholder: "コード(S1)・図6.21・式・キーワードで即検索..."
            )

            Button(action: onImportQADeckFile) {
                Label("Q&A読込", systemImage: "doc.badge.plus")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
            .help("構造化Q&AデッキMarkdownを読み込む")

            Button(action: onImportListenerFile) {
                Label("聴講質問", systemImage: "ear.badge.waveform")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
            .help("他メンバー発表の聴講質問メモを読み込む")
        }
    }

    // MARK: - 3. コンパクトフィルタ＆PDFページ補正バー

    private var compactFilterAndOffsetBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    categoryFilterPill(title: "すべて", category: nil)
                    categoryFilterPill(title: "事前送付", category: .preSubmitted)
                    categoryFilterPill(title: "重要 ★", category: .priority)
                    categoryFilterPill(title: "逆質問", category: .reverseQuestion)

                    Rectangle()
                        .fill(StudioPalette.hairline)
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 2)

                    duplicateTogglePill
                }
                .padding(.vertical, 1)
            }

            Spacer(minLength: 4)

            pdfPageOffsetStepper
        }
    }

    private func categoryFilterPill(title: String, category: StructuredQACategory?) -> some View {
        let isSelected = selectedCategory == category
        let activeColor = (category == .priority) ? StudioPalette.signalAmber : accent

        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? StudioPalette.inkPrimary : StudioPalette.inkSecondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? activeColor.opacity(0.24) : StudioPalette.shellSurface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            isSelected ? activeColor.opacity(0.75) : StudioPalette.hairline,
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var duplicateTogglePill: some View {
        let isOn = knowledgeStore.hideDuplicateQuestions

        return Button {
            knowledgeStore.hideDuplicateQuestions.toggle()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isOn ? StudioPalette.signalEmerald : StudioPalette.inkTertiary)
                Text("重複非表示")
                    .font(.system(size: 11, weight: isOn ? .semibold : .medium))
                    .foregroundStyle(isOn ? StudioPalette.inkPrimary : StudioPalette.inkSecondary)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isOn ? StudioPalette.signalEmerald.opacity(0.16) : StudioPalette.shellSurface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        isOn ? StudioPalette.signalEmerald.opacity(0.55) : StudioPalette.hairline,
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var pdfPageOffsetStepper: some View {
        HStack(spacing: 4) {
            Text("PDF補正:")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(StudioPalette.inkTertiary)

            Button {
                knowledgeStore.adjustPageOffset(by: -1)
            } label: {
                Text("-1")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.elevatedSurface)
                    )
            }
            .buttonStyle(.plain)
            .help("PDFページ補正を1ページ戻す")

            Button {
                knowledgeStore.resetPageOffset()
            } label: {
                Text(formattedPageOffset(knowledgeStore.pageOffset))
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(
                        knowledgeStore.pageOffset == 0
                            ? StudioPalette.inkSecondary
                            : StudioPalette.signalAmber
                    )
                    .frame(minWidth: 30)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.chassisBase)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .help("クリックでPDFページ補正を0pにリセット")

            Button {
                knowledgeStore.adjustPageOffset(by: 1)
            } label: {
                Text("+1")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.elevatedSurface)
                    )
            }
            .buttonStyle(.plain)
            .help("PDFページ補正を1ページ進める")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(StudioPalette.shellSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
        )
    }

    private func formattedPageOffset(_ offset: Int) -> String {
        offset > 0 ? "+\(offset)p" : "\(offset)p"
    }

    // MARK: - 4. 受動ASR候補ストリップ（自動ジャンプ禁止・クリック確定のみ）

    private var passiveASRSuggestionStrip: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(StudioPalette.inkTertiary)
                Text("音声候補")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }
            .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(knowledgeStore.passiveASRSuggestions.prefix(3))) { suggestion in
                        Button {
                            searchQuery = suggestion.code
                        } label: {
                            HStack(spacing: 5) {
                                Text(suggestion.code)
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(accent)

                                Text(suggestion.question)
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(StudioPalette.inkSecondary)
                                    .lineLimit(1)
                                    .frame(maxWidth: 160, alignment: .leading)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(StudioPalette.elevatedSurface)
                            )
                            .overlay(
                                Capsule(style: .continuous)
                                    .strokeBorder(StudioPalette.specularBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("クリックで \(suggestion.code) を検索欄にセット")
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(StudioPalette.shellSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
        )
    }

    // MARK: - 5. 2段階開示カード一覧

    private var cardListSection: some View {
        let cards = filteredCards
        return Group {
            if cards.isEmpty {
                noMatchesStateView
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(cards) { card in
                            StructuredQACardRowView(
                                card: card,
                                referenceLocation: formattedReferenceLocation(for: card),
                                isExpanded: expandedCardIDs.contains(card.id),
                                accent: accent,
                                onToggleExpand: {
                                    toggleCardExpansion(card.id)
                                },
                                onSelectRelatedCode: { code in
                                    jumpToRelatedCode(code)
                                }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    private func formattedReferenceLocation(for card: StructuredQACard) -> String? {
        guard let formatted = StructuredQADeckParser.formatReferenceLocation(
            card,
            pageOffset: knowledgeStore.pageOffset
        ), !formatted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return formatted
    }

    private func toggleCardExpansion(_ id: StructuredQACard.ID) {
        withAnimation(.easeOut(duration: 0.14)) {
            if expandedCardIDs.contains(id) {
                expandedCardIDs.remove(id)
            } else {
                expandedCardIDs.insert(id)
            }
        }
    }

    private func jumpToRelatedCode(_ code: String) {
        searchQuery = code
        if let target = knowledgeStore.qaDeckCards.first(where: {
            $0.code.caseInsensitiveCompare(code) == .orderedSame
        }) {
            expandedCardIDs.insert(target.id)
        }
    }

    // MARK: - 6. エンプティステート / 絞り込み0件ステート

    private var emptyDeckStateView: some View {
        VStack(alignment: .leading, spacing: 10) {
            StudioSectionLabel("構造化Q&Aデッキ未読込")

            Text("想定質問ノート（15秒口頭回答・見る所・追い質問）や他メンバーの聴講質問メモを読み込むと，本番中に3秒以内で即答カードを引き出せます．")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(StudioPalette.inkSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(action: onImportQADeckFile) {
                    Label("Q&Aデッキを読み込む", systemImage: "doc.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accent, compact: true))

                Button(action: onImportListenerFile) {
                    Label("聴講質問を読み込む", systemImage: "ear.badge.waveform")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
        )
    }

    private var noMatchesStateView: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("一致するQ&Aカードがありません")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                Text("検索語またはカテゴリフィルタを解除すると全件を表示します．")
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }

            Spacer(minLength: 0)

            Button {
                searchQuery = ""
                selectedCategory = nil
                knowledgeStore.hideDuplicateQuestions = false
            } label: {
                Text("条件をリセット")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
        )
    }
}

// MARK: - 2段階開示カード単体ビュー

private struct StructuredQACardRowView: View {
    let card: StructuredQACard
    let referenceLocation: String?
    let isExpanded: Bool
    let accent: Color
    let onToggleExpand: () -> Void
    let onSelectRelatedCode: (String) -> Void

    private var hasSecondTierContent: Bool {
        let hasDetail = !(card.detailedOralAnswer?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasFollowUp = !(card.followUpPrompt?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return hasDetail || hasFollowUp || !card.relatedCodes.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: onToggleExpand) {
                VStack(alignment: .leading, spacing: 7) {
                    headerRow

                    Text(card.question)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(card.shortOralAnswer)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .lineSpacing(5)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(StudioPalette.elevatedSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                        )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded && hasSecondTierContent {
                secondTierContent
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isExpanded ? StudioPalette.specularBorder : StudioPalette.hairline,
                    lineWidth: 1
                )
        )
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 6) {
            codeBadge

            if card.isStarred {
                Text("★")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(StudioPalette.signalAmber)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.signalAmber.opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(StudioPalette.signalAmber.opacity(0.45), lineWidth: 1)
                    )
            }

            if card.isDuplicateWarning {
                Text("重複注意")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(StudioPalette.onAirRed)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.onAirRed.opacity(0.16))
                    )
            }

            if let referenceLocation {
                referenceLocationBadge(referenceLocation)
            }

            Spacer(minLength: 4)

            if hasSecondTierContent {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }
        }
    }

    private var codeBadge: some View {
        Text(card.code)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .foregroundStyle(StudioPalette.inkPrimary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(accent.opacity(0.24))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(accent.opacity(0.65), lineWidth: 1)
            )
    }

    private func referenceLocationBadge(_ location: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(StudioPalette.signalEmerald)
            Text(location)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StudioPalette.inkPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(StudioPalette.signalEmerald.opacity(0.15))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(StudioPalette.signalEmerald.opacity(0.45), lineWidth: 1)
        )
    }

    private var secondTierContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            StudioDivider(.horizontal, style: .hairline)

            if let detail = card.detailedOralAnswer?.trimmingCharacters(in: .whitespacesAndNewlines),
               !detail.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    StudioSectionLabel("30秒詳細版")
                    Text(detail)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let followUp = card.followUpPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
               !followUp.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    StudioSectionLabel("追い質問")
                    Text(followUp)
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !card.relatedCodes.isEmpty {
                HStack(spacing: 6) {
                    Text("関連:")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkTertiary)

                    ForEach(card.relatedCodes, id: \.self) { code in
                        Button {
                            onSelectRelatedCode(code)
                        } label: {
                            Text(code)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(accent.opacity(0.14))
                                )
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
