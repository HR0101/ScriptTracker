import Foundation

// MARK: - CueCategory

public enum CueCategory: String, CaseIterable, Codable, Identifiable, Sendable {
    case situation = "S"
    case task = "T"
    case action = "A"
    case result = "R"
    case metric = "#"
    case reverseQuestion = "?"
    case keyword = "•"

    public var id: String { rawValue }
    public var badgeText: String { rawValue }

    public var displayName: String {
        switch self {
        case .situation: return "状況 (S)"
        case .task: return "課題 (T)"
        case .action: return "行動 (A)"
        case .result: return "結果 (R)"
        case .metric: return "数値・KPI"
        case .reverseQuestion: return "逆質問"
        case .keyword: return "キーワード"
        }
    }
}

// MARK: - InterviewCueItem

public struct InterviewCueItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var category: CueCategory
    public var label: String
    public var aliases: [String]
    public var isCheckedOut: Bool
    public var isTentative: Bool
    public var isManuallyLocked: Bool

    public init(
        id: UUID = UUID(),
        category: CueCategory = .keyword,
        label: String,
        aliases: [String] = [],
        isCheckedOut: Bool = false,
        isTentative: Bool = false,
        isManuallyLocked: Bool = false
    ) {
        self.id = id
        self.category = category
        self.label = label
        self.aliases = aliases
        self.isCheckedOut = isCheckedOut
        self.isTentative = isTentative
        self.isManuallyLocked = isManuallyLocked
    }
}

// MARK: - InterviewCueDeck

public struct InterviewCueDeck: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var items: [InterviewCueItem]

    public init(
        id: UUID = UUID(),
        title: String,
        items: [InterviewCueItem]
    ) {
        self.id = id
        self.title = title
        self.items = items
    }

    public var checkedOutCount: Int {
        items.filter(\.isCheckedOut).count
    }

    public var completionRatio: Double {
        guard !items.isEmpty else { return 0.0 }
        return Double(checkedOutCount) / Double(items.count)
    }
}

// MARK: - InterviewCueParser

public enum InterviewCueParser: Sendable {
    private static let defaultDeckTitle = "要点キュー"

    public static func parseDecks(from markdown: String) -> [InterviewCueDeck] {
        let normalizedNewlines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var decks: [InterviewCueDeck] = []
        var currentTitle: String?
        var currentItems: [InterviewCueItem] = []

        func flushCurrentDeck() {
            guard !currentItems.isEmpty else { return }
            let title = (currentTitle?.isEmpty == false) ? currentTitle! : defaultDeckTitle
            decks.append(InterviewCueDeck(title: title, items: currentItems))
            currentItems.removeAll(keepingCapacity: true)
        }

        for rawLine in normalizedNewlines.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("## ") {
                flushCurrentDeck()
                let heading = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                currentTitle = heading.isEmpty ? defaultDeckTitle : heading
                continue
            }

            if line.hasPrefix("# "), currentTitle == nil, currentItems.isEmpty {
                let heading = line.dropFirst(2).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty {
                    currentTitle = heading
                }
                continue
            }

            if let item = parseBulletLine(line) {
                currentItems.append(item)
            }
        }

        flushCurrentDeck()
        return decks
    }

    private static func parseBulletLine(_ line: String) -> InterviewCueItem? {
        let bodySubstring: Substring
        if line.hasPrefix("- ") {
            bodySubstring = line.dropFirst(2)
        } else if line.hasPrefix("* ") {
            bodySubstring = line.dropFirst(2)
        } else if line.hasPrefix("・") {
            bodySubstring = line.dropFirst(1)
        } else {
            return nil
        }

        var remainder = bodySubstring.trimmingCharacters(in: .whitespaces)
        guard !remainder.isEmpty else { return nil }

        var category: CueCategory = .keyword
        if remainder.hasPrefix("["), let closeIndex = remainder.firstIndex(of: "]") {
            let tagStart = remainder.index(after: remainder.startIndex)
            let rawTag = String(remainder[tagStart..<closeIndex])
                .trimmingCharacters(in: .whitespaces)
                .uppercased()

            if let parsedCategory = categoryFromTag(rawTag) {
                category = parsedCategory
                let afterTag = remainder.index(after: closeIndex)
                remainder = remainder[afterTag...].trimmingCharacters(in: .whitespaces)
            }
        }

        guard !remainder.isEmpty else { return nil }

        let (label, aliases) = splitLabelAndAliases(remainder)
        guard !label.isEmpty else { return nil }

        return InterviewCueItem(category: category, label: label, aliases: aliases)
    }

    private static func categoryFromTag(_ tag: String) -> CueCategory? {
        switch tag {
        case "S", "SITUATION": return .situation
        case "T", "TASK": return .task
        case "A", "ACTION": return .action
        case "R", "RESULT": return .result
        case "#", "NUM", "METRIC": return .metric
        case "?", "Q", "QUESTION": return .reverseQuestion
        case "•", "K", "KEYWORD": return .keyword
        default: return nil
        }
    }

    private static func splitLabelAndAliases(_ text: String) -> (String, [String]) {
        let normalizedPipe = text.replacingOccurrences(of: "｜", with: "|")
        guard let pipeIndex = normalizedPipe.firstIndex(of: "|") else {
            return (text.trimmingCharacters(in: .whitespaces), [])
        }

        let label = normalizedPipe[..<pipeIndex].trimmingCharacters(in: .whitespaces)
        let aliasPart = normalizedPipe[normalizedPipe.index(after: pipeIndex)...]
        let separators = CharacterSet(charactersIn: ",、，")
        let aliases = aliasPart
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        return (label, aliases)
    }

    public static var sampleDecks: [InterviewCueDeck] {
        let sampleMarkdown = """
        ## STAR: パフォーマンス改善
        - [S] チーム開発での検索機能遅延|検索が遅い,レスポンス悪化
        - [T] 目標: P95レイテンシを30%改善|30パーセント改善,さんじゅっぱーせんと
        - [A] インデックス最適化とキャッシュ内製|キャッシュ層,DBチューニング
        - [R] 応答時間を84msへ短縮（2倍高速化）|2ばい,にばい
        - [?] 逆質問: 技術的負債の優先度判断|技術的負債,リファクタリング

        ## 技術深掘り（設計・品質）
        - [S] 音声認識とUIの密結合|密結合,テスト困難
        - [A] プロトコル抽象化とモック導入|テストハーネス,DI設計
        - [A] Swift 6 Concurrency対応|Sendable,データ競合防止
        - [#] 異常系テスト20件で回帰を防止|異常系テスト,自動テスト

        ## 逆質問メモ
        - [?] 開発チームのコードレビュー文化|レビュー文化,品質基準
        - [?] 入社後3ヶ月で期待される成果|3ヶ月,オンボーディング
        - [?] 障害検知とオンコール体制の自動化|オンコール,障害検知
        """
        return parseDecks(from: sampleMarkdown)
    }
}

// MARK: - InterviewCueEngine

public final class InterviewCueEngine: @unchecked Sendable {
    private struct UndoSnapshot: Sendable {
        let deckIndex: Int
        let itemID: UUID
        let previousCheckedOut: Bool
        let previousTentative: Bool
        let previousManuallyLocked: Bool
    }

    private struct CandidateScore {
        let index: Int
        let itemID: UUID
        let score: Double
    }

    public private(set) var decks: [InterviewCueDeck]
    public private(set) var activeDeckIndex: Int = 0
    public private(set) var focusedItemIndex: Int = 0
    public var manualOverrideCooldownSeconds: TimeInterval = 2.0

    private var tentativeStreak: [UUID: Int] = [:]
    private var undoStack: [UndoSnapshot] = []
    private var lastManualActionTimestamp: TimeInterval?

    private static let minimumMatchScore: Double = 0.72
    private static let maxTranscriptCharacters: Int = 4000

    public init(decks: [InterviewCueDeck] = InterviewCueParser.sampleDecks) {
        self.decks = decks
        self.activeDeckIndex = 0
        self.focusedItemIndex = 0
    }

    public var activeDeck: InterviewCueDeck? {
        guard decks.indices.contains(activeDeckIndex) else { return nil }
        return decks[activeDeckIndex]
    }

    public func loadDecks(_ decks: [InterviewCueDeck]) {
        self.decks = decks
        self.activeDeckIndex = 0
        self.focusedItemIndex = 0
        self.tentativeStreak.removeAll()
        self.undoStack.removeAll()
        self.lastManualActionTimestamp = nil
    }

    public func selectDeck(index: Int) {
        guard !decks.isEmpty else {
            activeDeckIndex = 0
            focusedItemIndex = 0
            tentativeStreak.removeAll()
            return
        }
        let clamped = max(0, min(index, decks.count - 1))
        clearTentativeFlagsInActiveDeck()
        activeDeckIndex = clamped
        focusedItemIndex = 0
        tentativeStreak.removeAll()
    }

    public func nextDeck() {
        guard !decks.isEmpty else { return }
        selectDeck(index: (activeDeckIndex + 1) % decks.count)
    }

    public func previousDeck() {
        guard !decks.isEmpty else { return }
        selectDeck(index: (activeDeckIndex - 1 + decks.count) % decks.count)
    }

    @discardableResult
    public func ingest(
        transcript: String,
        isFinal: Bool,
        at timestamp: TimeInterval
    ) -> [UUID] {
        guard decks.indices.contains(activeDeckIndex) else { return [] }
        guard !decks[activeDeckIndex].items.isEmpty else { return [] }

        if let lastManual = lastManualActionTimestamp,
           timestamp >= lastManual,
           (timestamp - lastManual) < manualOverrideCooldownSeconds {
            return []
        }

        let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearTentativeFlagsInActiveDeck()
            tentativeStreak.removeAll()
            return []
        }

        let boundedTranscript = trimmed.count > Self.maxTranscriptCharacters
            ? String(trimmed.suffix(Self.maxTranscriptCharacters))
            : trimmed

        let preparedTranscript = PreparedTranscript(raw: boundedTranscript)
        let items = decks[activeDeckIndex].items

        var bestCandidate: CandidateScore?
        for (idx, item) in items.enumerated() {
            guard !item.isCheckedOut, !item.isManuallyLocked else { continue }
            let score = evaluate(item: item, against: preparedTranscript)
            guard score >= Self.minimumMatchScore else { continue }

            if let currentBest = bestCandidate {
                if score > currentBest.score + 0.0001 {
                    bestCandidate = CandidateScore(index: idx, itemID: item.id, score: score)
                } else if abs(score - currentBest.score) <= 0.0001,
                          idx == focusedItemIndex && currentBest.index != focusedItemIndex {
                    bestCandidate = CandidateScore(index: idx, itemID: item.id, score: score)
                }
            } else {
                bestCandidate = CandidateScore(index: idx, itemID: item.id, score: score)
            }
        }

        for idx in decks[activeDeckIndex].items.indices {
            let itemID = decks[activeDeckIndex].items[idx].id
            if itemID != bestCandidate?.itemID {
                if decks[activeDeckIndex].items[idx].isTentative {
                    decks[activeDeckIndex].items[idx].isTentative = false
                }
                tentativeStreak[itemID] = nil
            }
        }

        guard let winner = bestCandidate else { return [] }

        if isFinal {
            confirmAutoCheckout(at: winner.index)
            return [winner.itemID]
        }

        let nextStreak = (tentativeStreak[winner.itemID] ?? 0) + 1
        tentativeStreak[winner.itemID] = nextStreak

        if nextStreak >= 2 {
            confirmAutoCheckout(at: winner.index)
            return [winner.itemID]
        } else {
            decks[activeDeckIndex].items[winner.index].isTentative = true
            return []
        }
    }

    public func toggleItem(at index: Int, at timestamp: TimeInterval) {
        guard decks.indices.contains(activeDeckIndex) else { return }
        guard decks[activeDeckIndex].items.indices.contains(index) else { return }

        let item = decks[activeDeckIndex].items[index]
        undoStack.append(
            UndoSnapshot(
                deckIndex: activeDeckIndex,
                itemID: item.id,
                previousCheckedOut: item.isCheckedOut,
                previousTentative: item.isTentative,
                previousManuallyLocked: item.isManuallyLocked
            )
        )

        decks[activeDeckIndex].items[index].isCheckedOut.toggle()
        decks[activeDeckIndex].items[index].isTentative = false
        decks[activeDeckIndex].items[index].isManuallyLocked = true
        tentativeStreak[item.id] = nil
        focusedItemIndex = index
        lastManualActionTimestamp = timestamp
    }

    public func toggleFocusedItem(at timestamp: TimeInterval) {
        toggleItem(at: focusedItemIndex, at: timestamp)
    }

    @discardableResult
    public func undoLastManualOrAutoCheckout(at timestamp: TimeInterval) -> Bool {
        guard let snapshot = undoStack.popLast() else { return false }
        guard decks.indices.contains(snapshot.deckIndex) else { return false }
        guard let itemIndex = decks[snapshot.deckIndex].items.firstIndex(where: { $0.id == snapshot.itemID }) else {
            return false
        }

        decks[snapshot.deckIndex].items[itemIndex].isCheckedOut = snapshot.previousCheckedOut
        decks[snapshot.deckIndex].items[itemIndex].isTentative = snapshot.previousTentative
        decks[snapshot.deckIndex].items[itemIndex].isManuallyLocked = snapshot.previousManuallyLocked
        tentativeStreak[snapshot.itemID] = nil
        lastManualActionTimestamp = timestamp
        return true
    }

    public func moveFocus(by delta: Int, at timestamp: TimeInterval) {
        guard decks.indices.contains(activeDeckIndex) else { return }
        let count = decks[activeDeckIndex].items.count
        guard count > 0 else {
            focusedItemIndex = 0
            return
        }
        focusedItemIndex = max(0, min(focusedItemIndex + delta, count - 1))
        lastManualActionTimestamp = timestamp
    }

    public func resetActiveDeck() {
        guard decks.indices.contains(activeDeckIndex) else { return }
        for idx in decks[activeDeckIndex].items.indices {
            decks[activeDeckIndex].items[idx].isCheckedOut = false
            decks[activeDeckIndex].items[idx].isTentative = false
            decks[activeDeckIndex].items[idx].isManuallyLocked = false
        }
        focusedItemIndex = 0
        tentativeStreak.removeAll()
        undoStack.removeAll { $0.deckIndex == activeDeckIndex }
        lastManualActionTimestamp = nil
    }

    // MARK: - Private State Helpers

    private func confirmAutoCheckout(at index: Int) {
        let item = decks[activeDeckIndex].items[index]
        undoStack.append(
            UndoSnapshot(
                deckIndex: activeDeckIndex,
                itemID: item.id,
                previousCheckedOut: item.isCheckedOut,
                previousTentative: item.isTentative,
                previousManuallyLocked: item.isManuallyLocked
            )
        )

        decks[activeDeckIndex].items[index].isCheckedOut = true
        decks[activeDeckIndex].items[index].isTentative = false
        tentativeStreak[item.id] = nil

        if index == focusedItemIndex {
            advanceFocusToNextUnchecked(from: index)
        }
    }

    private func advanceFocusToNextUnchecked(from index: Int) {
        let items = decks[activeDeckIndex].items
        guard !items.isEmpty else { return }
        if let next = ((index + 1)..<items.count).first(where: { !items[$0].isCheckedOut }) {
            focusedItemIndex = next
        } else if let wrapped = (0..<index).first(where: { !items[$0].isCheckedOut }) {
            focusedItemIndex = wrapped
        }
    }

    private func clearTentativeFlagsInActiveDeck() {
        guard decks.indices.contains(activeDeckIndex) else { return }
        for idx in decks[activeDeckIndex].items.indices {
            decks[activeDeckIndex].items[idx].isTentative = false
        }
    }

    // MARK: - Scoring Engine

    private func evaluate(item: InterviewCueItem, against transcript: PreparedTranscript) -> Double {
        let phrases = [item.label] + item.aliases
        var bestScore: Double = 0.0

        for phrase in phrases {
            let trimmedPhrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedPhrase.isEmpty else { continue }
            let score = evaluatePhrase(trimmedPhrase, against: transcript)
            if score > bestScore {
                bestScore = score
            }
        }
        return bestScore
    }

    private func evaluatePhrase(_ phrase: String, against transcript: PreparedTranscript) -> Double {
        let cleaned = CueTextProcessor.stripLeadingLabelPrefix(phrase)
        let normalizedPhrase = CueTextProcessor.normalizeSurface(cleaned)
        guard !normalizedPhrase.isEmpty else { return 0.0 }

        // 1. 数値＋単位を含むフレーズは厳格な境界一致を必須化（3%/300%/130%/30分誤爆を完全防止）
        let phraseMetrics = NumericMetricExtractor.extract(from: cleaned)
        if !phraseMetrics.isEmpty {
            let allMetricsMatched = phraseMetrics.allSatisfy { transcript.metrics.contains($0) }
            guard allMetricsMatched else { return 0.0 }

            var score: Double = 0.90
            if CueTextProcessor.containsWithDigitBoundary(haystack: transcript.normalizedSurface, needle: normalizedPhrase) {
                score += 0.20
            } else {
                let residualTokens = CueTextProcessor.nonNumericTokens(from: normalizedPhrase)
                if !residualTokens.isEmpty {
                    score += tokenMatchRatio(tokens: residualTokens, against: transcript) * 0.15
                }
            }
            return score
        }

        // 2. 元テキスト直接一致（同音異義語ガード: 元テキスト一致に最高スコア）
        if normalizedPhrase.count >= 2,
           CueTextProcessor.containsWithDigitBoundary(haystack: transcript.normalizedSurface, needle: normalizedPhrase) {
            return 1.10
        }

        // 3. 語順非依存のトークン一致（元テキスト一致ボーナス＋読みフォールバック）
        let tokens = CueTextProcessor.tokenize(normalizedPhrase)
        if tokens.count >= 2 {
            var matchedWeight: Double = 0.0
            var surfaceHitCount = 0

            for token in tokens {
                if CueTextProcessor.containsWithDigitBoundary(haystack: transcript.normalizedSurface, needle: token) {
                    matchedWeight += 1.0
                    surfaceHitCount += 1
                } else {
                    let phoneticToken = CueTextProcessor.phoneticKey(for: token)
                    if phoneticToken.count >= 3,
                       !NumericMetricExtractor.containsAsciiDigit(token),
                       transcript.phonetic.contains(phoneticToken) {
                        matchedWeight += 0.72
                    }
                }
            }

            let ratio = matchedWeight / Double(tokens.count)
            guard ratio >= 0.68 else { return 0.0 }

            let surfaceBonus = surfaceHitCount > 0
                ? (Double(surfaceHitCount) / Double(tokens.count)) * 0.25
                : 0.0
            return ratio + surfaceBonus
        }

        // 4. 単一フレーズの音韻一致（短い2〜3文字の同音異義語誤爆を防ぐため、4文字以上の読みのみ許可）
        if NumericMetricExtractor.containsAsciiDigit(normalizedPhrase) {
            return 0.0
        }
        let phoneticPhrase = CueTextProcessor.phoneticKey(for: cleaned)
        guard phoneticPhrase.count >= 4 else { return 0.0 }
        if transcript.phonetic.contains(phoneticPhrase) {
            return 0.76
        }

        return 0.0
    }

    private func tokenMatchRatio(tokens: [String], against transcript: PreparedTranscript) -> Double {
        guard !tokens.isEmpty else { return 0.0 }
        var hits: Double = 0.0
        for token in tokens {
            if CueTextProcessor.containsWithDigitBoundary(haystack: transcript.normalizedSurface, needle: token) {
                hits += 1.0
            } else {
                let phonetic = CueTextProcessor.phoneticKey(for: token)
                if phonetic.count >= 3, transcript.phonetic.contains(phonetic) {
                    hits += 0.75
                }
            }
        }
        return hits / Double(tokens.count)
    }
}

// MARK: - Internal PreparedTranscript & Text Processing

private struct PreparedTranscript: Sendable {
    let raw: String
    let normalizedSurface: String
    let phonetic: String
    let metrics: Set<NumericMetricToken>

    init(raw: String) {
        self.raw = raw
        self.normalizedSurface = CueTextProcessor.normalizeSurface(raw)
        self.phonetic = CueTextProcessor.phoneticKey(for: raw)
        var extracted = NumericMetricExtractor.extract(from: raw)
        extracted.formUnion(NumericMetricExtractor.extract(from: self.phonetic))
        self.metrics = extracted
    }
}

private enum CueTextProcessor {
    private static let tokenSeparators = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "・/／、。,.()（）「」『』[]【】:：;；+＋-ー_〜~!?！？をにがはでとのへ"))

    static func stripLeadingLabelPrefix(_ text: String) -> String {
        let prefixes = ["課題:", "目標:", "行動:", "結果:", "数値:", "設計:", "逆質問:", "改善:",
                        "課題：", "目標：", "行動：", "結果：", "数値：", "設計：", "逆質問：", "改善："]
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        for prefix in prefixes where trimmed.hasPrefix(prefix) {
            return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    static func normalizeSurface(_ text: String) -> String {
        let halfwidth = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        return halfwidth
            .lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func phoneticKey(for text: String) -> String {
        let expanded = PronunciationDictionary.expandTechnicalTerms(text)
        let hiragana = TextNormalizer.toPhoneticHiragana(expanded)
        return hiragana.components(separatedBy: .whitespacesAndNewlines).joined()
    }

    static func tokenize(_ normalizedText: String) -> [String] {
        normalizedText
            .components(separatedBy: tokenSeparators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }
    }

    static func nonNumericTokens(from normalizedText: String) -> [String] {
        tokenize(normalizedText).filter { !NumericMetricExtractor.containsAsciiDigit($0) }
    }

    static func containsWithDigitBoundary(haystack: String, needle: String) -> Bool {
        guard !needle.isEmpty else { return false }
        var searchStart = haystack.startIndex
        while searchStart < haystack.endIndex,
              let range = haystack.range(of: needle, range: searchStart..<haystack.endIndex) {
            let needleStartsDigit = needle.first?.isASCII == true && needle.first?.isNumber == true
            let needleEndsDigit = needle.last?.isASCII == true && needle.last?.isNumber == true

            let leftOK: Bool = {
                guard needleStartsDigit, range.lowerBound > haystack.startIndex else { return true }
                let prev = haystack[haystack.index(before: range.lowerBound)]
                return !(prev.isASCII && prev.isNumber)
            }()
            let rightOK: Bool = {
                guard needleEndsDigit, range.upperBound < haystack.endIndex else { return true }
                let next = haystack[range.upperBound]
                return !(next.isASCII && next.isNumber)
            }()

            if leftOK && rightOK {
                return true
            }
            searchStart = haystack.index(after: range.lowerBound)
        }
        return false
    }
}

// MARK: - Strict Numeric + Unit Extractor

private struct NumericMetricToken: Hashable, Sendable {
    enum Unit: String, Hashable, Sendable {
        case percent
        case times
        case months
        case milliseconds
        case seconds
    }

    let value: Int
    let unit: Unit
}

private enum NumericMetricExtractor {
    private static let kanaNumericAliases: [(pattern: String, value: Int, unit: NumericMetricToken.Unit)] = [
        ("さんじゅっぱーせんと", 30, .percent),
        ("さんじゅうぱーせんと", 30, .percent),
        ("にじゅっぱーせんと", 20, .percent),
        ("ごじゅっぱーせんと", 50, .percent),
        ("よんじゅっぱーせんと", 40, .percent),
        ("にばい", 2, .times),
        ("さんばい", 3, .times),
        ("さんかげつ", 3, .months),
        ("ろっかげつ", 6, .months),
        ("にひゃくみりびょう", 200, .milliseconds),
    ]

    static func containsAsciiDigit(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value >= 0x30 && $0.value <= 0x39 }
    }

    static func extract(from raw: String) -> Set<NumericMetricToken> {
        var result = Set<NumericMetricToken>()
        let normalized = normalizeFullwidthASCIIOnly(raw).lowercased()

        // 1. かな読みエイリアス（さんじゅっぱーせんと等）
        for alias in kanaNumericAliases where normalized.contains(alias.pattern) {
            result.insert(NumericMetricToken(value: alias.value, unit: alias.unit))
        }

        // 2. 数字 + 単位の厳格抽出（前後数字境界付き）
        let unitPatterns: [(regex: String, unit: NumericMetricToken.Unit)] = [
            (#"(?<![0-9])([0-9]+)\s*(?:%|パーセント|ぱーせんと)"#, .percent),
            (#"(?<![0-9])([0-9]+)\s*(?:倍|ばい)"#, .times),
            (#"(?<![0-9])([0-9]+)\s*(?:ヶ月|か月|カ月|ヵ月|かげつ)"#, .months),
            (#"(?<![0-9])([0-9]+)\s*(?:ms|ミリ秒|みりびょう)"#, .milliseconds),
            (#"(?<![0-9])([0-9]+)\s*(?:秒|びょう)"#, .seconds),
        ]

        let ns = normalized as NSString
        let fullRange = NSRange(location: 0, length: ns.length)

        for entry in unitPatterns {
            guard let regex = try? NSRegularExpression(pattern: entry.regex) else { continue }
            for match in regex.matches(in: normalized, range: fullRange) where match.numberOfRanges > 1 {
                let numStr = ns.substring(with: match.range(at: 1))
                if let val = Int(numStr) {
                    result.insert(NumericMetricToken(value: val, unit: entry.unit))
                }
            }
        }

        return result
    }

    private static func normalizeFullwidthASCIIOnly(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(text.unicodeScalars.count)
        for s in text.unicodeScalars {
            if s.value >= 0xFF01 && s.value <= 0xFF5E,
               let half = UnicodeScalar(s.value - 0xFEE0) {
                scalars.append(half)
            } else {
                scalars.append(s)
            }
        }
        return String(scalars)
    }
}
