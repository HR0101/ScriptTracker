import Combine
import Foundation

/// セッション限定の構造化原稿・Q&Aデッキ・Read-Freeze状態・ペースヒントを一元管理するストア．
/// 本番中の意図しない再パースによる行ズレを防ぎつつ，既存UIへ最小の責務で状態を提供する．
@MainActor
public final class SessionKnowledgeStore: ObservableObject {
    nonisolated private static let pageOffsetRange: ClosedRange<Int> = -5...5
    private static let pacingHintThresholdSeconds: Double = 30.0

    @Published public private(set) var structuredDocument: StructuredScriptDocument? = nil
    @Published public private(set) var qaDeckCards: [StructuredQACard] = []
    @Published public private(set) var qaDeckSourceName: String? = nil
    @Published public private(set) var isReadFrozen: Bool = false
    @Published public var pageOffset: Int = 0 {
        didSet {
            let clamped = Self.clampPageOffset(pageOffset)
            if pageOffset != clamped {
                pageOffset = clamped
            }
        }
    }
    @Published public var hideDuplicateQuestions: Bool = true
    @Published public private(set) var passiveASRSuggestions: [StructuredQACard] = []

    public init() {}

    /// 構造化済み原稿を適用する．Read-Freeze中は本番中の行ズレ防止のため更新を無視する．
    public func applyStructuredDocument(_ doc: StructuredScriptDocument?) {
        guard !isReadFrozen else { return }
        structuredDocument = doc
    }

    /// 想定質問または聴講質問MarkdownをパースしてQ&Aデッキを更新し，読み込んだカード件数を返す．
    @discardableResult
    public func loadQADeck(
        from rawMarkdown: String,
        sourceName: String,
        isListenerMode: Bool = false
    ) -> Int {
        let parsedCards = isListenerMode
            ? StructuredQADeckParser.parseListenerQuestions(rawMarkdown)
            : StructuredQADeckParser.parseQADeck(rawMarkdown)

        qaDeckCards = parsedCards
        qaDeckSourceName = sourceName
        passiveASRSuggestions = []
        pageOffset = 0
        return parsedCards.count
    }

    /// 読み込み済みのQ&Aデッキおよび関連する一時状態をクリアする．
    public func clearQADeck() {
        qaDeckCards = []
        qaDeckSourceName = nil
        passiveASRSuggestions = []
        pageOffset = 0
    }

    /// Read-Freeze状態を切り替える．
    public func setReadFrozen(_ frozen: Bool) {
        isReadFrozen = frozen
    }

    /// 資料ページ番号のオフセットを相対調整する（-5...5 にクランプ）．
    public func adjustPageOffset(by delta: Int) {
        pageOffset = Self.clampPageOffset(pageOffset + delta)
    }

    /// 資料ページ番号のオフセットを0にリセットする．
    public func resetPageOffset() {
        pageOffset = 0
    }

    /// 音声認識トランスクリプトからQ&Aカードの受動サジェストを更新する．
    public func updatePassiveSuggestions(transcript: String) {
        guard !qaDeckCards.isEmpty else {
            if !passiveASRSuggestions.isEmpty {
                passiveASRSuggestions = []
            }
            return
        }

        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            if !passiveASRSuggestions.isEmpty {
                passiveASRSuggestions = []
            }
            return
        }

        passiveASRSuggestions = StructuredQADeckParser.suggestFromTranscript(
            qaDeckCards,
            recentTranscript: trimmed,
            limit: 3
        )
    }

    /// 現在のペース差分（秒）に応じた時間調整ヒントを返す．
    /// - Parameter paceDeltaSeconds: 負値で遅れ（巻く必要あり），正値で進み（余りあり）．
    public func activePacingHint(
        paceDeltaSeconds: Double
    ) -> (label: String, hint: String, isBehind: Bool)? {
        guard let pacingHints = structuredDocument?.pacingHints else {
            return nil
        }

        if paceDeltaSeconds <= -Self.pacingHintThresholdSeconds {
            guard let hint = pacingHints.speedUpHints.first(where: {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else {
                return nil
            }
            return (label: "巻くヒント", hint: hint, isBehind: true)
        }

        if paceDeltaSeconds >= Self.pacingHintThresholdSeconds {
            guard let hint = pacingHints.slowDownHints.first(where: {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) else {
                return nil
            }
            return (label: "余りヒント", hint: hint, isBehind: false)
        }

        return nil
    }

    /// 現在のセクション名に対応する時間配分と残り時間（秒）を返す．
    public func sectionBudgetDelta(
        for sectionTitle: String?,
        elapsedTime: TimeInterval
    ) -> (budget: SectionTimeBudget, remainingSeconds: TimeInterval)? {
        guard let rawTitle = sectionTitle else {
            return nil
        }

        let query = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty,
              let budgets = structuredDocument?.sectionBudgets,
              !budgets.isEmpty else {
            return nil
        }

        if let exactMatch = budgets.first(where: {
            $0.sectionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(query) == .orderedSame
        }) {
            return (budget: exactMatch, remainingSeconds: exactMatch.endSeconds - elapsedTime)
        }

        if let partialMatch = budgets.first(where: { budget in
            let normalizedBudgetTitle = budget.sectionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalizedBudgetTitle.isEmpty else { return false }
            return normalizedBudgetTitle.localizedCaseInsensitiveContains(query)
                || query.localizedCaseInsensitiveContains(normalizedBudgetTitle)
        }) {
            return (budget: partialMatch, remainingSeconds: partialMatch.endSeconds - elapsedTime)
        }

        return nil
    }

    nonisolated private static func clampPageOffset(_ value: Int) -> Int {
        min(max(value, pageOffsetRange.lowerBound), pageOffsetRange.upperBound)
    }
}
