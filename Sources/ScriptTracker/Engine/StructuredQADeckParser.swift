import Foundation

public enum StructuredQADeckParser {

    // MARK: - Public API

    /// 想定質問デッキ（系統A・系統B混在可）を解析し，構造化カード配列を返す．
    public static func parseQADeck(_ rawMarkdown: String) -> [StructuredQACard] {
        let normalized = normalizeLineEndings(stripYAMLFrontmatter(rawMarkdown))
        let regexes = ParserRegexes()
        return parseCards(from: normalized, listenerMode: false, regexes: regexes)
    }

    /// 聴講質問・逆質問ノート（ベスト3質問，`> [!warning]` 重複アラート，`自分の考え（先生対策）` 等）を解析する．
    public static func parseListenerQuestions(_ rawMarkdown: String) -> [StructuredQACard] {
        let normalized = normalizeLineEndings(stripYAMLFrontmatter(rawMarkdown))
        let regexes = ParserRegexes()
        return parseCards(from: normalized, listenerMode: true, regexes: regexes)
    }

    /// 正規化・複数語AND検索・関連度スコアリングによる高速検索．
    public static func search(
        _ cards: [StructuredQACard],
        query: String,
        hideDuplicates: Bool = true,
        categoryFilter: StructuredQACategory? = nil
    ) -> [StructuredQACard] {
        let filtered = cards.enumerated().filter { _, card in
            if hideDuplicates && card.isDuplicateWarning {
                return false
            }
            if let categoryFilter, card.category != categoryFilter {
                return false
            }
            return true
        }

        let normalizedQuery = normalizeForSearch(query)
        let terms = normalizedQuery
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }

        if terms.isEmpty {
            return filtered
                .sorted { lhs, rhs in
                    comparePriority(lhs.element, lhs.offset, rhs.element, rhs.offset)
                }
                .map(\.element)
        }

        let compactFullQuery = compactWhitespace(normalizedQuery)
        var scored: [(card: StructuredQACard, score: Int, originalIndex: Int)] = []
        scored.reserveCapacity(filtered.count)

        for (index, card) in filtered {
            if let score = scoreCardForSearch(
                card,
                terms: terms,
                fullQuery: normalizedQuery,
                compactFullQuery: compactFullQuery
            ) {
                scored.append((card, score, index))
            }
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return comparePriority(lhs.card, lhs.originalIndex, rhs.card, rhs.originalIndex)
        }

        return scored.map(\.card)
    }

    /// 音声認識の直近テキストから，関連度の高いカードを上位 limit 件まで受動提案する．
    public static func suggestFromTranscript(
        _ cards: [StructuredQACard],
        recentTranscript: String,
        limit: Int = 3
    ) -> [StructuredQACard] {
        guard limit > 0 else { return [] }

        let normalizedTranscript = normalizeForSearch(recentTranscript)
        guard !normalizedTranscript.isEmpty else { return [] }

        let compactTranscript = compactWhitespace(normalizedTranscript)
        let minimumScoreThreshold = 4.0

        var candidates: [(card: StructuredQACard, score: Double, originalIndex: Int)] = []
        candidates.reserveCapacity(min(cards.count, 32))

        for (index, card) in cards.enumerated() {
            if card.isDuplicateWarning {
                continue
            }

            let score = scoreCardForTranscript(
                card,
                normalizedTranscript: normalizedTranscript,
                compactTranscript: compactTranscript
            )

            if score >= minimumScoreThreshold {
                candidates.append((card, score, index))
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            return comparePriority(lhs.card, lhs.originalIndex, rhs.card, rhs.originalIndex)
        }

        return candidates.prefix(limit).map(\.card)
    }

    /// PDF版ズレ補正（pageOffset）を適用した参照位置文字列を返す．
    public static func formatReferenceLocation(
        _ card: StructuredQACard,
        pageOffset: Int
    ) -> String? {
        guard let rawLocation = card.referenceLocation?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawLocation.isEmpty else {
            return nil
        }

        guard pageOffset != 0, let originalPage = card.pageNumber else {
            return rawLocation
        }

        let adjustedPage = max(1, originalPage + pageOffset)
        let sign = pageOffset > 0 ? "+" : ""
        let offsetNote = "※\(sign)\(pageOffset)p補正"

        let strippedLocation = stripPageNotation(from: rawLocation)
        if strippedLocation.isEmpty {
            return "p.\(adjustedPage) (\(offsetNote))"
        }
        return "\(strippedLocation) (p.\(adjustedPage) \(offsetNote))"
    }

    // MARK: - Internal Models

    private enum ActiveField {
        case question
        case fullAnswer
        case oral15
        case oral30
        case followUp
        case reference
        case related
        case keywords
        case myThought
    }

    private struct CardDraft {
        var code: String
        var isStarred: Bool = false
        var isDuplicateWarning: Bool = false
        var hasPreSubmittedHint: Bool = false
        var hasReverseQuestionHint: Bool = false
        var isPrioritySectionHint: Bool = false
        var questionLines: [String] = []
        var fullAnswerLines: [String] = []
        var oral15Lines: [String] = []
        var oral30Lines: [String] = []
        var followUpLines: [String] = []
        var myThoughtLines: [String] = []
        var referenceLocation: String?
        var keywords: [String] = []
        var relatedCodes: [String] = []
        var activeField: ActiveField = .question
    }

    private struct ParserRegexes {
        let systemAHeader = try? NSRegularExpression(
            pattern: #"^\s*(?:#{1,6}\s+|[-*+]\s+)?\*\*([A-Za-z]{1,4}\d{1,3})\*\*\s*(.*)$"#
        )
        let systemBHeading = try? NSRegularExpression(
            pattern: #"^\s*#{2,6}\s+(?:(Q\d{1,3}|[A-Za-z]{1,3}\d{1,3}|問\d{1,3}|質問\d{1,3})[\s:：.\-、)]*)?(.*)$"#
        )
        let systemBNumbered = try? NSRegularExpression(
            pattern: #"^(\d{1,3})[.)．]\s+(.+)$"#
        )
        let systemBQLine = try? NSRegularExpression(
            pattern: #"^\s*(?:[-*+]\s+)?(?:\*\*)?(Q\d{0,3}|質問\d{0,3})(?:\*\*)?\s*[:：]\s*(.+)$"#
        )
        let systemBALine = try? NSRegularExpression(
            pattern: #"^\s*(?:[-*+]\s+)?(?:\*\*)?(?:A\d{0,3}|回答)(?:\*\*)?\s*[:：]\s*(.*)$"#
        )
        let tortoiseBracket = try? NSRegularExpression(
            pattern: #"〔([^〕]+)〕"#
        )
        let calloutStart = try? NSRegularExpression(
            pattern: #"^\s*>\s*\[!([A-Za-z0-9_-]+)\][+-]?\s*(.*)$"#
        )
        let figureRef = try? NSRegularExpression(
            pattern: #"(?:図\s*\d+(?:\.\d+)*[A-Za-z]?|式\s*\(\s*\d+(?:\.\d+)*[A-Za-z]?\s*\)|式\s*\d+(?:\.\d+)+|表\s*\d+(?:\.\d+)*[A-Za-z]?|(?:Fig(?:ure)?|Eq(?:uation)?)\.?\s*\(?\s*\d+(?:\.\d+)*[A-Za-z]?\s*\)?)"#,
            options: [.caseInsensitive]
        )
        let pageNumber = try? NSRegularExpression(
            pattern: #"(?:(\d{1,4})\s*(?:ページ|頁)|(?:\b(?:p\.|page))\s*(\d{1,4})\b)"#,
            options: [.caseInsensitive]
        )
        let pageNotationStrip = try? NSRegularExpression(
            pattern: #"(?:\d{1,4}\s*(?:ページ|頁)|(?:\b(?:p\.|page))\s*\d{1,4}\b)"#,
            options: [.caseInsensitive]
        )
        let sectionHeading = try? NSRegularExpression(
            pattern: #"^\s*(#{1,6})\s+(.+)$"#
        )
        let preSubmittedCode = try? NSRegularExpression(
            pattern: #"^S[1-9]\d?$"#,
            options: [.caseInsensitive]
        )
        let reverseQuestionCode = try? NSRegularExpression(
            pattern: #"^R[1-9]\d?$"#,
            options: [.caseInsensitive]
        )
        let contentToken = try? NSRegularExpression(
            pattern: #"[a-z0-9][a-z0-9._/\-]{1,}|[\p{Katakana}ー]{2,}|[\p{Han}]{2,}"#
        )
    }

    // MARK: - Core Parsing Engine

    private static func parseCards(
        from markdown: String,
        listenerMode: Bool,
        regexes: ParserRegexes
    ) -> [StructuredQACard] {
        let lines = markdown.components(separatedBy: "\n")

        var results: [StructuredQACard] = []
        var currentDraft: CardDraft?
        var autoCounter = 0

        var inCodeFence = false
        var inWarningCallout = false
        var currentSectionIsBest3 = false
        var currentSectionIsReverse = false
        var currentSectionIsPreSubmitted = false

        func flushCurrentDraft() {
            guard let draft = currentDraft else { return }
            currentDraft = nil
            if let card = finalizeCard(draft, listenerMode: listenerMode, regexes: regexes) {
                results.append(card)
            }
        }

        for rawLine in lines {
            let trimmedRaw = rawLine.trimmingCharacters(in: .whitespaces)

            if trimmedRaw.hasPrefix("```") || trimmedRaw.hasPrefix("~~~") {
                inCodeFence.toggle()
                if currentDraft != nil {
                    appendLineToActiveField(rawLine, draft: &currentDraft!)
                }
                continue
            }

            if inCodeFence {
                if currentDraft != nil {
                    appendLineToActiveField(rawLine, draft: &currentDraft!)
                }
                continue
            }

            var workingLine = rawLine
            var isInsideQuoteLine = false

            if let callout = matchCalloutStart(trimmedRaw, regex: regexes.calloutStart) {
                let kind = callout.kind.lowercased()
                let isWarning = (kind == "warning" || kind == "caution" || kind == "danger")
                inWarningCallout = isWarning
                continue
            } else if trimmedRaw.hasPrefix(">") {
                isInsideQuoteLine = true
                workingLine = stripLeadingBlockquoteMarker(rawLine)
            } else {
                inWarningCallout = false
            }

            let trimmed = workingLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                continue
            }
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                continue
            }

            // 1. 系統Aヘッダ
            if let systemA = matchSystemAHeader(trimmed, regex: regexes.systemAHeader) {
                flushCurrentDraft()
                var draft = buildSystemADraft(
                    code: systemA.code,
                    remainder: systemA.remainder,
                    regexes: regexes
                )
                applyContextFlags(
                    to: &draft,
                    inWarningCallout: inWarningCallout,
                    isBest3Section: currentSectionIsBest3,
                    isReverseSection: currentSectionIsReverse,
                    isPreSubmittedSection: currentSectionIsPreSubmitted,
                    listenerMode: listenerMode
                )
                currentDraft = draft
                continue
            }

            // 2. セクション見出し
            if let heading = matchSectionHeading(trimmed, regex: regexes.sectionHeading) {
                let title = heading.title

                if listenerMode, currentDraft != nil, isMyThoughtHeading(title) {
                    currentDraft?.activeField = .myThought
                    continue
                }

                if heading.level >= 3, let qMatch = matchSystemBHeading(trimmed, regex: regexes.systemBHeading),
                   qMatch.explicitCode != nil || isQuestionLikeHeading(title, listenerMode: listenerMode) {
                    flushCurrentDraft()
                    autoCounter += 1
                    let code = normalizeExplicitCode(qMatch.explicitCode)
                        ?? (listenerMode ? "L\(autoCounter)" : "Q\(autoCounter)")
                    var draft = buildGenericDraft(code: code, headerText: qMatch.body, regexes: regexes)
                    applyContextFlags(
                        to: &draft,
                        inWarningCallout: inWarningCallout,
                        isBest3Section: currentSectionIsBest3,
                        isReverseSection: currentSectionIsReverse,
                        isPreSubmittedSection: currentSectionIsPreSubmitted,
                        listenerMode: listenerMode
                    )
                    currentDraft = draft
                    continue
                }

                flushCurrentDraft()
                let normalizedTitle = normalizeForSearch(title)
                currentSectionIsBest3 = normalizedTitle.contains("ベスト3")
                    || normalizedTitle.contains("best3")
                    || normalizedTitle.contains("best 3")
                    || normalizedTitle.contains("優先")
                currentSectionIsReverse = normalizedTitle.contains("逆質問")
                currentSectionIsPreSubmitted = normalizedTitle.contains("送られた質問")
                    || normalizedTitle.contains("事前質問")
                continue
            }

            // 3. 系統B `- Q:` / `質問:` 行
            if let qLine = matchSystemBQLine(trimmed, regex: regexes.systemBQLine) {
                // 既に系統Aカードが開いていて質問行が空の場合のみそのカードの質問として取り込む
                if var existing = currentDraft, existing.questionLines.isEmpty {
                    existing.questionLines.append(qLine.body)
                    existing.activeField = .question
                    currentDraft = existing
                    continue
                }
                // 系統Bの質問行で既存カードに質問があり、まだ回答がない「質問: ...」行（聴講メモのサブ行）
                if var existing = currentDraft,
                   existing.fullAnswerLines.isEmpty,
                   existing.oral15Lines.isEmpty,
                   qLine.explicitCode == nil || qLine.explicitCode == "質問" {
                    existing.questionLines.append(qLine.body)
                    existing.activeField = .question
                    currentDraft = existing
                    continue
                }

                flushCurrentDraft()
                autoCounter += 1
                let code = normalizeExplicitCode(qLine.explicitCode)
                    ?? (listenerMode ? "L\(autoCounter)" : "Q\(autoCounter)")
                var draft = buildGenericDraft(code: code, headerText: qLine.body, regexes: regexes)
                applyContextFlags(
                    to: &draft,
                    inWarningCallout: inWarningCallout,
                    isBest3Section: currentSectionIsBest3,
                    isReverseSection: currentSectionIsReverse,
                    isPreSubmittedSection: currentSectionIsPreSubmitted,
                    listenerMode: listenerMode
                )
                currentDraft = draft
                continue
            }

            // 4. 系統B 番号付きリスト
            if !workingLine.hasPrefix("  "), !workingLine.hasPrefix("\t"),
               let numbered = matchSystemBNumbered(trimmed, regex: regexes.systemBNumbered) {
                let shouldStartNewCard: Bool
                if let existing = currentDraft {
                    shouldStartNewCard = existing.activeField == .question
                        || listenerMode
                        || existing.code.hasPrefix("Q")
                        || existing.code.hasPrefix("L")
                } else {
                    shouldStartNewCard = true
                }

                if shouldStartNewCard {
                    flushCurrentDraft()
                    autoCounter += 1
                    let prefix = currentSectionIsReverse ? "R" : (listenerMode ? "L" : "Q")
                    let code = "\(prefix)\(numbered.number)"
                    var draft = buildGenericDraft(code: code, headerText: numbered.body, regexes: regexes)
                    applyContextFlags(
                        to: &draft,
                        inWarningCallout: inWarningCallout,
                        isBest3Section: currentSectionIsBest3,
                        isReverseSection: currentSectionIsReverse,
                        isPreSubmittedSection: currentSectionIsPreSubmitted,
                        listenerMode: listenerMode
                    )
                    currentDraft = draft
                    continue
                }
            }

            // 5. 既存カード配下のフィールド解析
            if currentDraft != nil {
                if inWarningCallout || (isInsideQuoteLine && containsDuplicateCue(trimmed)) {
                    currentDraft?.isDuplicateWarning = true
                }
                consumeCardBodyLine(trimmed, draft: &currentDraft!, regexes: regexes)
            }
        }

        flushCurrentDraft()
        return results
    }

    private static func buildSystemADraft(
        code: String,
        remainder: String,
        regexes: ParserRegexes
    ) -> CardDraft {
        var draft = CardDraft(code: code.uppercased())
        if remainder.contains("★") {
            draft.isStarred = true
        }

        var cleanedHeader = remainder
        if let regex = regexes.tortoiseBracket {
            let nsRange = NSRange(remainder.startIndex..<remainder.endIndex, in: remainder)
            let matches = regex.matches(in: remainder, range: nsRange)

            for match in matches {
                guard let contentRange = Range(match.range(at: 1), in: remainder) else { continue }
                let token = String(remainder[contentRange]).trimmingCharacters(in: .whitespaces)
                parseTortoiseMetadata(token, into: &draft)
            }

            cleanedHeader = regex.stringByReplacingMatches(
                in: remainder,
                range: nsRange,
                withTemplate: " "
            )
        }

        cleanedHeader = cleanedHeader
            .replacingOccurrences(of: "★", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleanedHeader.isEmpty {
            draft.questionLines.append(cleanedHeader)
        }

        return draft
    }

    private static func buildGenericDraft(
        code: String,
        headerText: String,
        regexes: ParserRegexes
    ) -> CardDraft {
        var draft = CardDraft(code: code)
        if headerText.contains("★") {
            draft.isStarred = true
        }

        var cleaned = headerText
        if let regex = regexes.tortoiseBracket {
            let nsRange = NSRange(headerText.startIndex..<headerText.endIndex, in: headerText)
            let matches = regex.matches(in: headerText, range: nsRange)
            for match in matches {
                guard let contentRange = Range(match.range(at: 1), in: headerText) else { continue }
                let token = String(headerText[contentRange]).trimmingCharacters(in: .whitespaces)
                parseTortoiseMetadata(token, into: &draft)
            }
            cleaned = regex.stringByReplacingMatches(
                in: headerText,
                range: nsRange,
                withTemplate: " "
            )
        }

        cleaned = cleaned
            .replacingOccurrences(of: "★", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if !cleaned.isEmpty {
            draft.questionLines.append(cleaned)
        }
        return draft
    }

    private static func parseTortoiseMetadata(_ token: String, into draft: inout CardDraft) {
        if token.contains("送られた質問") {
            draft.hasPreSubmittedHint = true
            if let value = extractValueAfterColon(token), !value.isEmpty {
                draft.questionLines.append(value)
            }
            return
        }

        if token.contains("逆質問") {
            draft.hasReverseQuestionHint = true
            if let value = extractValueAfterColon(token), !value.isEmpty {
                draft.questionLines.append(value)
            }
            return
        }

        if token.hasPrefix("キーワード") || token.lowercased().hasPrefix("keyword") {
            if let value = extractValueAfterColon(token) {
                draft.keywords.append(contentsOf: splitListItems(value))
            }
            return
        }

        if containsDuplicateCue(token) {
            draft.isDuplicateWarning = true
        }

        if !token.isEmpty {
            draft.keywords.append(token)
        }
    }

    private static func consumeCardBodyLine(
        _ trimmed: String,
        draft: inout CardDraft,
        regexes: ParserRegexes
    ) {
        if containsDuplicateCue(trimmed) {
            draft.isDuplicateWarning = true
        }

        let strippedBullet = stripLeadingListMarker(trimmed)

        if let value = matchLabeledPrefix(
            strippedBullet,
            prefixes: ["→ 回答", "→回答", "-> 回答", "->回答"]
        ) {
            draft.activeField = .fullAnswer
            if !value.isEmpty {
                draft.fullAnswerLines.append(value)
            }
            return
        }

        if let aLine = matchSystemBALine(trimmed, regex: regexes.systemBALine) {
            draft.activeField = .fullAnswer
            if !aLine.isEmpty {
                draft.fullAnswerLines.append(aLine)
            }
            return
        }

        if let value = matchOralPrefix(strippedBullet, seconds: "15") {
            draft.activeField = .oral15
            if !value.isEmpty {
                draft.oral15Lines.append(value)
            }
            return
        }

        if let value = matchOralPrefix(strippedBullet, seconds: "30") {
            draft.activeField = .oral30
            if !value.isEmpty {
                draft.oral30Lines.append(value)
            }
            return
        }

        if let value = matchLabeledPrefix(
            strippedBullet,
            prefixes: ["追い質問", "想定追い質問", "追加質問"]
        ) {
            draft.activeField = .followUp
            if !value.isEmpty {
                draft.followUpLines.append(value)
            }
            return
        }

        if let value = matchLabeledPrefix(
            strippedBullet,
            prefixes: ["自分の考え（先生対策）", "自分の考え(先生対策)", "自分の考え", "先生対策"]
        ) {
            draft.activeField = .myThought
            if !value.isEmpty {
                draft.myThoughtLines.append(value)
            }
            return
        }

        if let value = matchLabeledPrefix(
            strippedBullet,
            prefixes: ["見る所", "参照", "該当箇所", "資料"]
        ) {
            draft.activeField = .reference
            if !value.isEmpty {
                if let existing = draft.referenceLocation, !existing.isEmpty {
                    draft.referenceLocation = "\(existing) / \(value)"
                } else {
                    draft.referenceLocation = value
                }
            }
            return
        }

        if let value = matchLabeledPrefix(
            strippedBullet,
            prefixes: ["関連", "関連コード", "関連質問"]
        ) {
            draft.activeField = .related
            draft.relatedCodes.append(contentsOf: splitListItems(value))
            return
        }

        if let value = matchLabeledPrefix(
            strippedBullet,
            prefixes: ["キーワード", "Keywords", "keywords"]
        ) {
            draft.activeField = .keywords
            draft.keywords.append(contentsOf: splitListItems(value))
            return
        }

        // 見出し直後に説明行が来る場合は fullAnswer へ流す（question が既に埋まっている場合）
        if draft.activeField == .question && !draft.questionLines.isEmpty {
            draft.activeField = .fullAnswer
        }
        appendLineToActiveField(strippedBullet, draft: &draft)
    }

    private static func appendLineToActiveField(_ line: String, draft: inout CardDraft) {
        let cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        switch draft.activeField {
        case .question:
            draft.questionLines.append(cleaned)
        case .fullAnswer:
            draft.fullAnswerLines.append(cleaned)
        case .oral15:
            draft.oral15Lines.append(cleaned)
        case .oral30:
            draft.oral30Lines.append(cleaned)
        case .followUp:
            draft.followUpLines.append(cleaned)
        case .myThought:
            draft.myThoughtLines.append(cleaned)
        case .reference:
            if let existing = draft.referenceLocation, !existing.isEmpty {
                draft.referenceLocation = "\(existing) \(cleaned)"
            } else {
                draft.referenceLocation = cleaned
            }
        case .related:
            draft.relatedCodes.append(contentsOf: splitListItems(cleaned))
        case .keywords:
            draft.keywords.append(contentsOf: splitListItems(cleaned))
        }
    }

    private static func applyContextFlags(
        to draft: inout CardDraft,
        inWarningCallout: Bool,
        isBest3Section: Bool,
        isReverseSection: Bool,
        isPreSubmittedSection: Bool,
        listenerMode: Bool
    ) {
        if inWarningCallout {
            draft.isDuplicateWarning = true
        }
        if isBest3Section {
            draft.isPrioritySectionHint = true
            if listenerMode {
                draft.isStarred = true
            }
        }
        if isReverseSection {
            draft.hasReverseQuestionHint = true
        }
        if isPreSubmittedSection {
            draft.hasPreSubmittedHint = true
        }
    }

    private static func finalizeCard(
        _ draft: CardDraft,
        listenerMode: Bool,
        regexes: ParserRegexes
    ) -> StructuredQACard? {
        let question = draft.questionLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        guard !question.isEmpty else { return nil }

        let oral15 = draft.oral15Lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let oral30 = draft.oral30Lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let myThought = draft.myThoughtLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let rawFull = draft.fullAnswerLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        let fullAnswer: String
        if !rawFull.isEmpty {
            fullAnswer = rawFull
        } else if !oral30.isEmpty {
            fullAnswer = oral30
        } else if !oral15.isEmpty {
            fullAnswer = oral15
        } else if !myThought.isEmpty {
            fullAnswer = myThought
        } else {
            fullAnswer = ""
        }

        let shortOralAnswer: String
        if !oral15.isEmpty {
            shortOralAnswer = oral15
        } else if !myThought.isEmpty && listenerMode {
            shortOralAnswer = String(myThought.prefix(160))
        } else if !fullAnswer.isEmpty {
            shortOralAnswer = String(fullAnswer.prefix(160))
        } else {
            shortOralAnswer = question
        }

        let detailedOralAnswer: String?
        if !oral30.isEmpty {
            detailedOralAnswer = oral30
        } else if !myThought.isEmpty && !listenerMode {
            detailedOralAnswer = myThought
        } else if !fullAnswer.isEmpty && fullAnswer != shortOralAnswer {
            detailedOralAnswer = fullAnswer
        } else {
            detailedOralAnswer = nil
        }

        let followUpPrompt: String? = {
            let joined = draft.followUpLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            return joined.isEmpty ? nil : joined
        }()

        let combinedTextForRefs = [
            draft.referenceLocation ?? "",
            question,
            shortOralAnswer,
            detailedOralAnswer ?? "",
            fullAnswer
        ].joined(separator: "\n")

        let figureRefs = extractFigureRefs(from: combinedTextForRefs, regex: regexes.figureRef)
        let pageNumber = extractPageNumber(
            from: draft.referenceLocation ?? combinedTextForRefs,
            regex: regexes.pageNumber
        )

        let category = classifyCategory(draft: draft, regexes: regexes)
        let isStarred = draft.isStarred || draft.isPrioritySectionHint

        let dedupKeywords = deduplicatePreservingOrder(
            draft.keywords
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        let dedupRelated = deduplicatePreservingOrder(
            draft.relatedCodes
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }
                .filter { !$0.isEmpty }
        )

        let cardID = "\(draft.code)-\(abs(question.hashValue))"

        return StructuredQACard(
            id: cardID,
            code: draft.code,
            question: question,
            shortOralAnswer: shortOralAnswer,
            detailedOralAnswer: detailedOralAnswer,
            fullAnswer: fullAnswer,
            followUpPrompt: followUpPrompt,
            referenceLocation: draft.referenceLocation,
            figureRefs: figureRefs,
            pageNumber: pageNumber,
            keywords: dedupKeywords,
            relatedCodes: dedupRelated,
            category: category,
            isStarred: isStarred,
            isDuplicateWarning: draft.isDuplicateWarning
        )
    }

    private static func classifyCategory(
        draft: CardDraft,
        regexes: ParserRegexes
    ) -> StructuredQACategory {
        let codeRange = NSRange(draft.code.startIndex..<draft.code.endIndex, in: draft.code)
        if draft.hasPreSubmittedHint ||
            (regexes.preSubmittedCode?.firstMatch(in: draft.code, range: codeRange) != nil) {
            return .preSubmitted
        }
        if draft.hasReverseQuestionHint ||
            (regexes.reverseQuestionCode?.firstMatch(in: draft.code, range: codeRange) != nil) {
            return .reverseQuestion
        }
        if draft.isStarred || draft.isPrioritySectionHint {
            return .priority
        }
        return .general
    }

    // MARK: - Search & Transcript Scoring

    private static func scoreCardForSearch(
        _ card: StructuredQACard,
        terms: [String],
        fullQuery: String,
        compactFullQuery: String
    ) -> Int? {
        let normCode = normalizeForSearch(card.code)
        let normQuestion = normalizeForSearch(card.question)
        let normShort = normalizeForSearch(card.shortOralAnswer)
        let normDetailed = normalizeForSearch(card.detailedOralAnswer ?? "")
        let normFull = normalizeForSearch(card.fullAnswer)
        let normRef = normalizeForSearch(card.referenceLocation ?? "")
        let normFigures = card.figureRefs.map { normalizeForSearch($0) }
        let compactFigures = normFigures.map { compactWhitespace($0) }
        let normKeywords = card.keywords.map { normalizeForSearch($0) }
        let normRelated = card.relatedCodes.map { normalizeForSearch($0) }

        let searchableHaystack = [
            normCode,
            normRef,
            normFigures.joined(separator: " "),
            normKeywords.joined(separator: " "),
            normRelated.joined(separator: " "),
            normQuestion,
            normShort,
            normDetailed,
            normFull
        ].joined(separator: " ")
        let compactHaystack = compactWhitespace(searchableHaystack)

        var totalScore = 0

        if normCode == fullQuery || normCode == compactFullQuery {
            totalScore += 1000
        }

        for term in terms {
            let compactTerm = compactWhitespace(term)
            var termScore = 0

            if normCode == term {
                termScore = max(termScore, 500)
            } else if normCode.contains(term) {
                termScore = max(termScore, 220)
            }

            if normFigures.contains(where: { $0 == term || $0.contains(term) }) ||
                compactFigures.contains(where: { $0 == compactTerm || $0.contains(compactTerm) }) ||
                normRef.contains(term) {
                termScore = max(termScore, 360)
            }

            if normKeywords.contains(where: { $0 == term }) {
                termScore = max(termScore, 260)
            } else if normKeywords.contains(where: { $0.contains(term) }) {
                termScore = max(termScore, 180)
            }

            if normQuestion.contains(term) {
                termScore = max(termScore, 120)
            }

            if normShort.contains(term) || normDetailed.contains(term) || normFull.contains(term) {
                termScore = max(termScore, 60)
            }

            if normRelated.contains(where: { $0 == term }) {
                termScore = max(termScore, 90)
            }

            if termScore == 0 {
                if compactHaystack.contains(compactTerm) {
                    termScore = 40
                } else {
                    return nil
                }
            }

            totalScore += termScore
        }

        return totalScore
    }

    private static func scoreCardForTranscript(
        _ card: StructuredQACard,
        normalizedTranscript: String,
        compactTranscript: String
    ) -> Double {
        var score = 0.0

        for keyword in card.keywords {
            let normKey = normalizeForSearch(keyword)
            let compactKey = compactWhitespace(normKey)
            guard compactKey.count >= 2 else { continue }
            if normalizedTranscript.contains(normKey) || compactTranscript.contains(compactKey) {
                score += compactKey.count >= 4 ? 5.0 : 4.0
            }
        }

        for fig in card.figureRefs {
            let normFig = normalizeForSearch(fig)
            let compactFig = compactWhitespace(normFig)
            guard compactFig.count >= 2 else { continue }
            if normalizedTranscript.contains(normFig) || compactTranscript.contains(compactFig) {
                score += 6.0
            }
        }

        let normQuestion = normalizeForSearch(card.question)
        let tokens = extractContentTokens(from: normQuestion)
        var matchedQuestionTokens: Set<String> = []
        for token in tokens {
            guard token.count >= 2, !matchedQuestionTokens.contains(token) else { continue }
            if normalizedTranscript.contains(token) {
                matchedQuestionTokens.insert(token)
                score += token.count >= 4 ? 2.5 : 1.5
            }
        }

        if score > 0 {
            if card.category == .preSubmitted {
                score += 0.5
            } else if card.isStarred {
                score += 0.3
            }
        }

        return score
    }

    private static func comparePriority(
        _ lhs: StructuredQACard,
        _ lhsIndex: Int,
        _ rhs: StructuredQACard,
        _ rhsIndex: Int
    ) -> Bool {
        let lhsPre = lhs.category == .preSubmitted
        let rhsPre = rhs.category == .preSubmitted
        if lhsPre != rhsPre {
            return lhsPre
        }
        if lhs.isStarred != rhs.isStarred {
            return lhs.isStarred
        }
        return lhsIndex < rhsIndex
    }

    // MARK: - Normalization & Regex Helpers

    private static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func stripYAMLFrontmatter(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return text
        }
        for idx in 1..<lines.count {
            let t = lines[idx].trimmingCharacters(in: .whitespaces)
            if t == "---" || t == "..." {
                return lines[(idx + 1)...].joined(separator: "\n")
            }
        }
        return text
    }

    private static func normalizeForSearch(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2212, 0xFF0D, 0x2013, 0x2014:
                result.append("-")
            case 0xFF10...0xFF19, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
                if let ascii = UnicodeScalar(scalar.value - 0xFEE0) {
                    result.unicodeScalars.append(ascii)
                }
            case 0xFF08: result.append("(")
            case 0xFF09: result.append(")")
            case 0xFF0E: result.append(".")
            case 0xFF1A: result.append(":")
            case 0x3000: result.append(" ")
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func compactWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
    }

    private static func stripLeadingBlockquoteMarker(_ line: String) -> String {
        var working = line.trimmingCharacters(in: .whitespaces)
        while working.hasPrefix(">") {
            working.removeFirst()
            if working.hasPrefix(" ") {
                working.removeFirst()
            }
        }
        return working
    }

    private static func stripLeadingListMarker(_ trimmed: String) -> String {
        for prefix in ["- ", "* ", "+ ", "• ", "・"] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return trimmed
    }

    private static func containsDuplicateCue(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("重複")
            || lower.contains("既に質問済み")
            || lower.contains("すでに質問済み")
            || lower.contains("slackで既")
            || lower.contains("duplicate")
    }

    private static func isMyThoughtHeading(_ title: String) -> Bool {
        title.contains("自分の考え") || title.contains("先生対策")
    }

    private static func isQuestionLikeHeading(_ title: String, listenerMode: Bool) -> Bool {
        if title.contains("？") || title.contains("?") || title.contains("質問") {
            return true
        }
        return listenerMode && !title.contains("メモ") && !title.contains("まとめ")
    }

    private static func normalizeExplicitCode(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("問") {
            let digits = raw.dropFirst()
            return digits.isEmpty ? nil : "Q\(digits)"
        }
        if raw.hasPrefix("質問") {
            let digits = raw.dropFirst(2)
            return digits.isEmpty ? nil : "Q\(digits)"
        }
        if raw == "Q" || raw == "q" {
            return nil
        }
        return raw.uppercased()
    }

    private static func extractValueAfterColon(_ text: String) -> String? {
        guard let idx = text.firstIndex(where: { $0 == ":" || $0 == "：" }) else {
            return nil
        }
        return String(text[text.index(after: idx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func splitListItems(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",、，/・;；")
        return text
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static func matchLabeledPrefix(_ text: String, prefixes: [String]) -> String? {
        let cleaned = text.replacingOccurrences(of: "**", with: "")
        for prefix in prefixes {
            if cleaned.hasPrefix(prefix) {
                var rest = String(cleaned.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
                if rest.hasPrefix(":") || rest.hasPrefix("：") {
                    rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return rest
            }
        }
        return nil
    }

    private static func matchOralPrefix(_ text: String, seconds: String) -> String? {
        let cleaned = text.replacingOccurrences(of: "**", with: "")
        let pattern = #"^口頭で[（(]約?"# + seconds + #"秒[）)]\s*[:：]?\s*(.*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(cleaned.startIndex..<cleaned.endIndex, in: cleaned)
        guard let match = regex.firstMatch(in: cleaned, range: range),
              match.numberOfRanges >= 2,
              let valueRange = Range(match.range(at: 1), in: cleaned) else {
            return nil
        }
        return String(cleaned[valueRange]).trimmingCharacters(in: .whitespaces)
    }

    private static func matchCalloutStart(
        _ text: String,
        regex: NSRegularExpression?
    ) -> (kind: String, title: String)? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let kindRange = Range(match.range(at: 1), in: text),
              let titleRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        return (
            kind: String(text[kindRange]),
            title: String(text[titleRange]).trimmingCharacters(in: .whitespaces)
        )
    }

    private static func matchSystemAHeader(
        _ text: String,
        regex: NSRegularExpression?
    ) -> (code: String, remainder: String)? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let codeRange = Range(match.range(at: 1), in: text),
              let remRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        return (code: String(text[codeRange]), remainder: String(text[remRange]))
    }

    private static func matchSectionHeading(
        _ text: String,
        regex: NSRegularExpression?
    ) -> (level: Int, title: String)? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let hashRange = Range(match.range(at: 1), in: text),
              let titleRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        return (
            level: text[hashRange].count,
            title: String(text[titleRange]).trimmingCharacters(in: .whitespaces)
        )
    }

    private static func matchSystemBHeading(
        _ text: String,
        regex: NSRegularExpression?
    ) -> (explicitCode: String?, body: String)? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let bodyRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        let code = Range(match.range(at: 1), in: text).map { String(text[$0]) }
        return (explicitCode: code, body: String(text[bodyRange]).trimmingCharacters(in: .whitespaces))
    }

    private static func matchSystemBNumbered(
        _ text: String,
        regex: NSRegularExpression?
    ) -> (number: String, body: String)? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let numRange = Range(match.range(at: 1), in: text),
              let bodyRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        return (number: String(text[numRange]), body: String(text[bodyRange]).trimmingCharacters(in: .whitespaces))
    }

    private static func matchSystemBQLine(
        _ text: String,
        regex: NSRegularExpression?
    ) -> (explicitCode: String?, body: String)? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let bodyRange = Range(match.range(at: 2), in: text) else {
            return nil
        }
        let code = Range(match.range(at: 1), in: text).map { String(text[$0]) }
        return (explicitCode: code, body: String(text[bodyRange]).trimmingCharacters(in: .whitespaces))
    }

    private static func matchSystemBALine(
        _ text: String,
        regex: NSRegularExpression?
    ) -> String? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let bodyRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[bodyRange]).trimmingCharacters(in: .whitespaces)
    }

    private static func extractFigureRefs(from text: String, regex: NSRegularExpression?) -> [String] {
        guard let regex else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)
        let refs = matches.compactMap { match -> String? in
            guard let r = Range(match.range, in: text) else { return nil }
            return String(text[r]).trimmingCharacters(in: .whitespaces)
        }
        return deduplicatePreservingOrder(refs)
    }

    private static func extractPageNumber(from text: String, regex: NSRegularExpression?) -> Int? {
        guard let regex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else { return nil }
        for group in [1, 2] {
            if group < match.numberOfRanges,
               let r = Range(match.range(at: group), in: text),
               let value = Int(text[r]) {
                return value
            }
        }
        return nil
    }

    private static func stripPageNotation(from text: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"(?:\d{1,4}\s*(?:ページ|頁)|(?:\b(?:p\.|page))\s*\d{1,4}\b)"#,
            options: [.caseInsensitive]
        ) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractContentTokens(from normalizedText: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"[a-z0-9][a-z0-9._/\-]{1,}|[\p{Katakana}ー]{2,}|[\p{Han}]{2,}"#
        ) else {
            return []
        }
        let range = NSRange(normalizedText.startIndex..<normalizedText.endIndex, in: normalizedText)
        return regex.matches(in: normalizedText, range: range).compactMap { match in
            guard let r = Range(match.range, in: normalizedText) else { return nil }
            return String(normalizedText[r])
        }
    }

    private static func deduplicatePreservingOrder(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in items {
            if !seen.contains(item) {
                seen.insert(item)
                result.append(item)
            }
        }
        return result
    }
}
