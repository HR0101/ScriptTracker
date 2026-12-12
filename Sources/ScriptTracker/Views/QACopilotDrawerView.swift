import AppKit
import SwiftUI

public struct QACardItem: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var question: String
    public var answer: String
    public var tags: [String]
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        question: String,
        answer: String,
        tags: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.question = question
        self.answer = answer
        self.tags = tags
        self.updatedAt = updatedAt
    }
}

@MainActor
public final class QACardStore: ObservableObject {
    @Published public private(set) var items: [QACardItem] = []
    @Published public private(set) var storageError: String?
    @Published private(set) var canUndoDeletion = false
    @Published var draftQuestion = ""
    @Published var draftAnswer = ""
    @Published var draftTags = ""

    private let fileURL: URL
    private var isReadOnly = false
    private var lastDeletion: (index: Int, card: QACardItem)?

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let fm = FileManager.default
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("ScriptTracker", isDirectory: true)
                .appendingPathComponent("qa_cards.json")
        }
        load()
    }

    @discardableResult
    public func add(question: String, answer: String, tags: [String] = []) -> Bool {
        let trimmedQ = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedA = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQ.isEmpty else { return false }
        let cleanedTags = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let card = QACardItem(question: trimmedQ, answer: trimmedA, tags: cleanedTags)
        return persist([card] + items)
    }

    public func update(_ item: QACardItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        var updated = item
        updated.updatedAt = Date()
        var updatedItems = items
        updatedItems[index] = updated
        persist(updatedItems)
    }

    public func delete(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var updatedItems = items
        let removed = updatedItems.remove(at: index)
        guard persist(updatedItems) else { return }
        lastDeletion = (index, removed)
        canUndoDeletion = true
    }

    func undoDeletion() {
        guard let lastDeletion else { return }
        var updatedItems = items
        updatedItems.insert(lastDeletion.card, at: min(lastDeletion.index, updatedItems.count))
        guard persist(updatedItems) else { return }
        self.lastDeletion = nil
        canUndoDeletion = false
    }

    public func search(query: String) -> [QACardItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return items }
        let keywords = trimmed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        return items.filter { item in
            let haystack = (item.question + " " + item.answer + " " + item.tags.joined(separator: " ")).lowercased()
            return keywords.allSatisfy { haystack.contains($0) }
        }
    }

    private func load() {
        do {
            let data = try Data(contentsOf: fileURL)
            items = try JSONDecoder().decode([QACardItem].self, from: data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            items = Self.defaultCards()
        } catch {
            let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
            if underlying?.domain == NSPOSIXErrorDomain, underlying?.code == Int(POSIXErrorCode.ENOTDIR.rawValue) {
                items = Self.defaultCards()
                return
            }
            isReadOnly = true
            storageError = "Q&A を読み込めません。元のファイルを確認してからアプリを開き直してください。"
        }
    }

    @discardableResult
    private func persist(_ updatedItems: [QACardItem]) -> Bool {
        guard !isReadOnly else { return false }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(updatedItems)
            try data.write(to: fileURL, options: .atomic)
            items = updatedItems
            storageError = nil
            return true
        } catch {
            storageError = "Q&A を保存できません。保存先を確認して再試行してください。\n\(error.localizedDescription)"
            return false
        }
    }

    private static func defaultCards() -> [QACardItem] {
        [
            QACardItem(
                question: "既存手法との最大の違いは何ですか？",
                answer: "遅延と精度のトレードオフを、ローカル推論と自動フェイルオーバーのハイブリッド構成で解消した点です。",
                tags: ["比較", "技術"]
            ),
            QACardItem(
                question: "今後の課題や拡張予定はありますか？",
                answer: "多言語対応の強化と、発表後の自動フィードバック精度のさらなる向上を予定しています。",
                tags: ["将来", "ロードマップ"]
            )
        ]
    }
}

public struct QACopilotDrawerView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var store: QACardStore
    @ObservedObject public var settings: AppSettings
    public var onClose: () -> Void

    private enum Mode: String, CaseIterable, Hashable {
        case structuredDeck = "構造化デッキ"
        case qa = "メモ Q&A"
        case panicOutline = "パニック要約"
    }

    @State private var selectedMode: Mode = .structuredDeck
    @State private var searchQuery: String = ""
    @State private var isAddingCard: Bool = false

    public init(
        viewModel: ScriptTrackerViewModel,
        store: QACardStore,
        settings: AppSettings,
        onClose: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.store = store
        self.settings = settings
        self.onClose = onClose
    }

    private var accent: Color { settings.theme.accentColor }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: "questionmark.bubble.fill")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(accent)

                Text("想定Q&A・即時ジャンプ要約")
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)

                Spacer()

                StudioSegmentedControl(
                    selection: $selectedMode,
                    items: Mode.allCases.map { StudioSegmentedItem($0, label: $0.rawValue) },
                    accent: accent,
                    compact: true
                )
                .frame(width: 310)

                Button("閉じる") { onClose() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                    .keyboardShortcut(.cancelAction)
                    .panelCloseFocus()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            StudioDivider(.horizontal, style: .etched)

            switch selectedMode {
            case .structuredDeck:
                StructuredQADrawerSectionView(
                    knowledgeStore: viewModel.knowledgeStore,
                    displayMonitor: viewModel.displayMonitor,
                    accent: accent,
                    onImportQADeckFile: { viewModel.importQADeckPanel(isListenerMode: false) },
                    onImportListenerFile: { viewModel.importQADeckPanel(isListenerMode: true) }
                )
            case .qa:
                qaTabContent
            case .panicOutline:
                panicOutlineContent
            }
        }
        .frame(width: 760, height: 560)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
    }

    private var qaTabContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                StudioSearchField(text: $searchQuery, placeholder: "質問・キーワード・タグで瞬時に検索...")
                Button {
                    isAddingCard.toggle()
                } label: {
                    Label(isAddingCard ? "キャンセル" : "カード追加", systemImage: isAddingCard ? "xmark" : "plus")
                }
                .buttonStyle(StudioButtonStyle(isAddingCard ? .ghost : .primary, accent: accent, compact: true))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(StudioPalette.cardSurface)

            if isAddingCard {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("想定質問（例: 学習データの規模は？）", text: $store.draftQuestion)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))

                    TextEditor(text: $store.draftAnswer)
                        .font(.system(size: 13))
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(height: 68)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))

                    HStack(spacing: 8) {
                        TextField("タグ（カンマ区切り）", text: $store.draftTags)
                            .textFieldStyle(.plain)
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudioPalette.inkSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 6).fill(StudioPalette.chassisBase))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StudioPalette.hairline, lineWidth: 1))

                        Button("保存") {
                            let tags = store.draftTags.split(separator: ",").map(String.init)
                            guard store.add(question: store.draftQuestion, answer: store.draftAnswer, tags: tags) else { return }
                            store.draftQuestion = ""
                            store.draftAnswer = ""
                            store.draftTags = ""
                            isAddingCard = false
                        }
                        .buttonStyle(StudioButtonStyle(.primary, accent: accent, compact: true))
                        .disabled(store.draftQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
                .background(StudioPalette.cardSurface)
            }

            StudioDivider(.horizontal, style: .hairline)

            if let error = store.storageError {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(StudioPalette.signalAmber)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }

            if store.canUndoDeletion {
                Button("直前の削除を取り消す") { store.undoDeletion() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }

            let filtered = store.search(query: searchQuery)
            ScrollView {
                LazyVStack(spacing: 10) {
                    if filtered.isEmpty {
                        Text("一致するQ&Aカードがありません。「カード追加」から想定問答を登録できます。")
                            .font(.system(size: 13))
                            .foregroundStyle(StudioPalette.inkTertiary)
                            .padding(.vertical, 40)
                    } else {
                        ForEach(filtered) { card in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 8) {
                                    Text("Q.")
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundStyle(accent)
                                    Text(card.question)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(StudioPalette.inkPrimary)
                                    Spacer()
                                    Button {
                                        store.delete(id: card.id)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.system(size: 11))
                                            .foregroundStyle(StudioPalette.inkTertiary)
                                    }
                                    .buttonStyle(.plain)
                                    .help("このQ&Aカードを削除")
                                    .accessibilityLabel("Q&A カード「\(card.question)」を削除")
                                }

                                Text(card.answer)
                                    .font(.system(size: 13.5))
                                    .foregroundStyle(StudioPalette.inkSecondary)
                                    .lineSpacing(4)
                                    .textSelection(.enabled)

                                if !card.tags.isEmpty {
                                    HStack(spacing: 6) {
                                        ForEach(card.tags, id: \.self) { tag in
                                            Text("#\(tag)")
                                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(accent)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2)
                                                .background(Capsule().fill(accent.opacity(0.14)))
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioPalette.cardSurface))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 1))
                        }
                    }
                }
                .padding(18)
            }
            .background(StudioPalette.canvasSurface)
        }
        .onAppear {
            if !store.draftQuestion.isEmpty || !store.draftAnswer.isEmpty || !store.draftTags.isEmpty {
                isAddingCard = true
            }
        }
    }

    private var panicOutlineContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(StudioPalette.signalAmber)
                Text("頭が真っ白になっても、セクションをクリックするだけでその冒頭文へ即座に復帰できます。")
                    .font(.system(size: 12))
                    .foregroundStyle(StudioPalette.inkSecondary)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(StudioPalette.cardSurface)

            StudioDivider(.horizontal, style: .hairline)

            let sections = buildOutlineSections()
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(sections) { section in
                        Button {
                            viewModel.jumpToSentence(section.sentenceIndex)
                            onClose()
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Text(String(format: "%02d", section.order))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(section.isCurrent ? StudioPalette.chassisBase : accent)
                                    .frame(width: 28, height: 24)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(section.isCurrent ? accent : accent.opacity(0.15))
                                    )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(section.title)
                                        .font(.system(size: 13.5, weight: .bold))
                                        .foregroundStyle(StudioPalette.inkPrimary)
                                    Text(section.preview)
                                        .font(.system(size: 12))
                                        .foregroundStyle(StudioPalette.inkSecondary)
                                        .lineLimit(2)
                                }

                                Spacer()

                                Image(systemName: "arrow.uturn.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(StudioPalette.inkTertiary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(section.isCurrent ? accent.opacity(0.12) : StudioPalette.cardSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(section.isCurrent ? accent : StudioPalette.hairline, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(18)
            }
            .background(StudioPalette.canvasSurface)
        }
    }

    private struct OutlineSection: Identifiable {
        let id: Int
        let order: Int
        let title: String
        let preview: String
        let sentenceIndex: Int
        let isCurrent: Bool
    }

    private func buildOutlineSections() -> [OutlineSection] {
        let sentences = viewModel.parsedScript.sentences
        guard !sentences.isEmpty else { return [] }

        var result: [OutlineSection] = []
        var lastSectionTitle: String? = nil
        var order = 0

        for (idx, sentence) in sentences.enumerated() {
            let secTitle = sentence.sectionTitle ?? "セクション"
            if lastSectionTitle != secTitle || idx == 0 {
                order += 1
                let cleanPreview = ScriptCueParser.extractDisplayText(from: sentence.text)
                let isCurrent = viewModel.currentSentenceIndex == idx
                result.append(
                    OutlineSection(
                        id: idx,
                        order: order,
                        title: secTitle,
                        preview: cleanPreview.isEmpty ? sentence.text : cleanPreview,
                        sentenceIndex: idx,
                        isCurrent: isCurrent
                    )
                )
                lastSectionTitle = secTitle
            }
        }
        return result
    }
}
