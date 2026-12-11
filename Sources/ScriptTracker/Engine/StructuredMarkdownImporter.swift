import Foundation

public enum StructuredMarkdownImporter {
    // MARK: - Public API

    /// 構造化Markdown（発表原稿・課題原稿・通常原稿）を解析し，`StructuredScriptDocument` を生成する．
    public static func parseScript(
        _ rawMarkdown: String,
        fallbackTitle: String = "",
        preset: MarkdownImportPreset = .standard
    ) -> StructuredScriptDocument {
        let normalizedSource = normalizeLineEndings(stripUTF8BOM(rawMarkdown))
        let (frontmatter, bodyWithoutFrontmatter) = extractYAMLFrontmatter(from: normalizedSource)

        let title = resolveTitle(
            frontmatter: frontmatter,
            body: bodyWithoutFrontmatter,
            fallbackTitle: fallbackTitle
        )
        let targetMinutes = parseTargetMinutes(from: frontmatter, keys: preset.targetDurationKeys)

        let sections = splitLevel2Sections(bodyWithoutFrontmatter)
        let spokenSections = sections.filter { section in
            matchesHeading(section.heading, candidates: preset.spokenSectionHeadings)
        }

        let wasStructuredExtraction = !spokenSections.isEmpty
        var extractedBody: String
        if wasStructuredExtraction {
            extractedBody = spokenSections
                .map { trimBlankEdges($0.body) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        } else {
            extractedBody = trimBlankEdges(bodyWithoutFrontmatter)
        }

        extractedBody = normalizeUnicodeMinus(extractedBody)

        let sectionBudgets = parseSectionTimeBudgets(in: extractedBody)

        if preset.autoInjectFigurePauseCues {
            extractedBody = injectFigurePauseCues(into: extractedBody)
        }

        let pacingHints = parsePacingAdjustmentHints(from: sections, headings: preset.pacingMemoHeadings)
        let glossaryEntries = parseGlossaryEntries(from: sections, headings: preset.glossaryHeadings)
        let presentationNotices = parsePresentationNotices(from: sections, headings: preset.noticeHeadings)
        let linkedQANoteNames = extractLinkedQANoteNames(from: normalizedSource)

        return StructuredScriptDocument(
            title: title,
            spokenMarkdown: extractedBody,
            targetMinutes: targetMinutes,
            sectionBudgets: sectionBudgets,
            pacingHints: pacingHints,
            glossaryEntries: glossaryEntries,
            presentationNotices: presentationNotices,
            linkedQANoteNames: linkedQANoteNames,
            wasStructuredExtraction: wasStructuredExtraction
        )
    }

    /// Unicodeマイナス（U+2212 `−`）をASCIIハイフン（`-`）へ正規化する．
    public static func normalizeUnicodeMinus(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2212}", with: "-")
    }

    // MARK: - Internal Section Representation

    private struct Level2Section {
        let heading: String
        let body: String
    }

    // MARK: - Basic Normalization

    private static func stripUTF8BOM(_ text: String) -> String {
        if text.hasPrefix("\u{FEFF}") {
            return String(text.dropFirst())
        }
        return text
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    private static func trimBlankEdges(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeFirst()
        }
        while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }

    private static func normalizeFullWidthDigitsAndPunctuation(_ text: String) -> String {
        var result = String()
        result.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xFF10...0xFF19:
                if let ascii = UnicodeScalar(scalar.value - 0xFF10 + 0x30) {
                    result.unicodeScalars.append(ascii)
                }
            case 0xFF0E:
                result.append(".")
            case 0xFF1A:
                result.append(":")
            case 0x2212, 0xFF0D:
                result.append("-")
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    // MARK: - YAML Frontmatter Parsing

    private static func extractYAMLFrontmatter(from text: String) -> ([String: String], String) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard !lines.isEmpty else { return ([:], text) }

        var startIndex = 0
        while startIndex < lines.count,
              lines[startIndex].trimmingCharacters(in: .whitespaces).isEmpty {
            startIndex += 1
        }

        guard startIndex < lines.count,
              lines[startIndex].trimmingCharacters(in: .whitespaces) == "---" else {
            return ([:], text)
        }

        var endIndex: Int?
        if startIndex + 1 < lines.count {
            for idx in (startIndex + 1)..<lines.count {
                let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                if trimmed == "---" || trimmed == "..." {
                    endIndex = idx
                    break
                }
            }
        }

        guard let closingIndex = endIndex else {
            return ([:], text)
        }

        var frontmatter: [String: String] = [:]
        var currentListKey: String?
        var currentListValues: [String] = []

        func flushPendingList() {
            if let key = currentListKey, !currentListValues.isEmpty {
                frontmatter[key] = currentListValues.joined(separator: ", ")
            }
            currentListKey = nil
            currentListValues = []
        }

        for idx in (startIndex + 1)..<closingIndex {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            if currentListKey != nil,
               (line.hasPrefix(" ") || line.hasPrefix("\t") || trimmed.hasPrefix("- ")) {
                if trimmed.hasPrefix("- ") {
                    let item = unquoteYAMLValue(String(trimmed.dropFirst(2)))
                    if !item.isEmpty {
                        currentListValues.append(item)
                    }
                    continue
                } else if !trimmed.contains(":") && !trimmed.contains("：") {
                    let item = unquoteYAMLValue(trimmed)
                    if !item.isEmpty {
                        currentListValues.append(item)
                    }
                    continue
                } else {
                    flushPendingList()
                }
            }

            guard let colonIndex = trimmed.firstIndex(where: { $0 == ":" || $0 == "：" }) else {
                continue
            }

            let key = String(trimmed[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(trimmed[trimmed.index(after: colonIndex)...])
                .trimmingCharacters(in: .whitespaces)

            guard !key.isEmpty else { continue }

            if rawValue.isEmpty {
                flushPendingList()
                currentListKey = key
                currentListValues = []
            } else {
                flushPendingList()
                frontmatter[key] = unquoteYAMLValue(rawValue)
            }
        }
        flushPendingList()

        let remainingLines = Array(lines[(closingIndex + 1)...])
        return (frontmatter, remainingLines.joined(separator: "\n"))
    }

    private static func unquoteYAMLValue(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2 else { return trimmed }
        if (trimmed.hasPrefix("\"") && trimmed.hasSuffix("\"")) ||
            (trimmed.hasPrefix("'") && trimmed.hasSuffix("'")) {
            return String(trimmed.dropFirst().dropLast())
        }
        return trimmed
    }

    private static func parseTargetMinutes(from frontmatter: [String: String], keys: [String]) -> Double? {
        let keyPriority = deduplicatePreservingOrder(
            keys + [
                "目安時間",
                "target_minutes",
                "targetMinutes",
                "発表時間",
                "持ち時間",
                "duration",
                "duration_minutes"
            ]
        )

        var matchedValue: String?
        for candidate in keyPriority {
            if let exact = frontmatter[candidate], !exact.isEmpty {
                matchedValue = exact
                break
            }
            if let caseInsensitive = frontmatter.first(where: {
                $0.key.lowercased() == candidate.lowercased() && !$0.value.isEmpty
            })?.value {
                matchedValue = caseInsensitive
                break
            }
        }

        guard let rawValue = matchedValue else { return nil }
        return parseMinutesLiteral(rawValue)
    }

    private static func parseMinutesLiteral(_ rawValue: String) -> Double? {
        let normalized = normalizeFullWidthDigitsAndPunctuation(rawValue)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        // 1. "8分30秒" 形式
        if let match = firstRegexMatch(
            pattern: #"(\d+(?:\.\d+)?)\s*分\s*(\d+(?:\.\d+)?)\s*秒"#,
            in: normalized
        ),
            let mins = Double(match[1]),
            let secs = Double(match[2]) {
            return mins + (secs / 60.0)
        }

        // 2. "8:30" (MM:SS) 形式
        if let match = firstRegexMatch(
            pattern: #"^(\d{1,3}):(\d{2})$"#,
            in: normalized
        ),
            let mins = Double(match[1]),
            let secs = Double(match[2]) {
            return mins + (secs / 60.0)
        }

        // 3. "90秒" / "90sec" / "90s" 形式
        if let match = firstRegexMatch(
            pattern: #"(\d+(?:\.\d+)?)\s*(?:秒|secs?|seconds?|s\b)"#,
            in: normalized,
            options: [.caseInsensitive]
        ),
            let secs = Double(match[1]) {
            return secs / 60.0
        }

        // 4. "8分" / "8min" / "8" 形式
        if let match = firstRegexMatch(
            pattern: #"(\d+(?:\.\d+)?)\s*(?:分|mins?|minutes?|m\b)?"#,
            in: normalized,
            options: [.caseInsensitive]
        ),
            let mins = Double(match[1]) {
            return mins
        }

        return nil
    }

    private static func resolveTitle(
        frontmatter: [String: String],
        body: String,
        fallbackTitle: String
    ) -> String {
        let titleKeys = ["title", "タイトル", "発表範囲", "課題範囲", "範囲", "テーマ"]
        for key in titleKeys {
            if let value = frontmatter[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !value.isEmpty {
                return value
            }
            if let value = frontmatter.first(where: {
                $0.key.lowercased() == key.lowercased()
            })?.value.trimmingCharacters(in: .whitespacesAndNewlines),
                !value.isEmpty {
                return value
            }
        }

        if let h1 = extractFirstLevel1Heading(from: body), !h1.isEmpty {
            return h1
        }

        return fallbackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func extractFirstLevel1Heading(from body: String) -> String? {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inCodeFence = false
        var fenceChar: Character = "`"

        for line in lines {
            if updateCodeFenceState(line: line, inCodeFence: &inCodeFence, fenceChar: &fenceChar) {
                continue
            }
            if inCodeFence { continue }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") && !trimmed.hasPrefix("##") {
                let rawTitle = String(trimmed.dropFirst(2))
                    .trimmingCharacters(in: .whitespaces)
                let cleaned = stripTrailingHashes(rawTitle)
                if !cleaned.isEmpty {
                    return cleaned
                }
            }
        }
        return nil
    }

    // MARK: - Section Splitting (Code-Fence Safe)

    private static func splitLevel2Sections(_ body: String) -> [Level2Section] {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var sections: [Level2Section] = []
        var currentHeading: String?
        var currentLines: [String] = []
        var inCodeFence = false
        var fenceChar: Character = "`"

        for line in lines {
            if updateCodeFenceState(line: line, inCodeFence: &inCodeFence, fenceChar: &fenceChar) {
                if currentHeading != nil {
                    currentLines.append(line)
                }
                continue
            }

            if !inCodeFence {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("## ") && !trimmed.hasPrefix("###") {
                    if let heading = currentHeading {
                        sections.append(Level2Section(
                            heading: heading,
                            body: currentLines.joined(separator: "\n")
                        ))
                    }
                    let headingText = stripTrailingHashes(
                        String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    )
                    currentHeading = headingText
                    currentLines = []
                    continue
                }
            }

            if currentHeading != nil {
                currentLines.append(line)
            }
        }

        if let heading = currentHeading {
            sections.append(Level2Section(
                heading: heading,
                body: currentLines.joined(separator: "\n")
            ))
        }

        return sections
    }

    private static func updateCodeFenceState(
        line: String,
        inCodeFence: inout Bool,
        fenceChar: inout Character
    ) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if !inCodeFence {
            if trimmed.hasPrefix("```") {
                inCodeFence = true
                fenceChar = "`"
                return true
            }
            if trimmed.hasPrefix("~~~") {
                inCodeFence = true
                fenceChar = "~"
                return true
            }
            return false
        } else {
            let marker = String(repeating: fenceChar, count: 3)
            if trimmed.hasPrefix(marker) {
                inCodeFence = false
                return true
            }
            return false
        }
    }

    private static func stripTrailingHashes(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespaces)
        while result.hasSuffix("#") {
            result.removeLast()
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func matchesHeading(_ heading: String, candidates: [String]) -> Bool {
        let normalizedHeading = canonicalizeHeading(heading)
        let normalizedWithoutParen = stripParentheticalSuffix(normalizedHeading)

        for candidate in candidates {
            let normalizedCandidate = canonicalizeHeading(candidate)
            if normalizedCandidate.isEmpty { continue }
            if normalizedHeading == normalizedCandidate ||
                normalizedWithoutParen == normalizedCandidate {
                return true
            }
        }
        return false
    }

    private static func canonicalizeHeading(_ heading: String) -> String {
        var text = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: #"^\d+(?:[-.]\d+)*\.?\s+"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func stripParentheticalSuffix(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\s*[（(][^）)]*[）)]\s*$"#) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Section Time Budgets (### 導入（0:00-0:30）)

    private static func parseSectionTimeBudgets(in text: String) -> [SectionTimeBudget] {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var budgets: [SectionTimeBudget] = []
        var inCodeFence = false
        var fenceChar: Character = "`"

        let pattern = #"^#{3,4}\s+(.+?)\s*[（(]\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*(?:[-−–—~〜ー]|to)\s*(\d{1,2}:\d{2}(?::\d{2})?)\s*[）)]\s*#*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }

        for line in lines {
            if updateCodeFenceState(line: line, inCodeFence: &inCodeFence, fenceChar: &fenceChar) {
                continue
            }
            if inCodeFence { continue }

            let normalizedLine = normalizeFullWidthDigitsAndPunctuation(
                line.trimmingCharacters(in: .whitespaces)
            )
            let range = NSRange(normalizedLine.startIndex..<normalizedLine.endIndex, in: normalizedLine)
            guard let match = regex.firstMatch(in: normalizedLine, range: range),
                  match.numberOfRanges >= 4,
                  let titleRange = Range(match.range(at: 1), in: normalizedLine),
                  let startRange = Range(match.range(at: 2), in: normalizedLine),
                  let endRange = Range(match.range(at: 3), in: normalizedLine) else {
                continue
            }

            let rawTitle = String(normalizedLine[titleRange]).trimmingCharacters(in: .whitespaces)
            let startStr = String(normalizedLine[startRange])
            let endStr = String(normalizedLine[endRange])

            guard let startSeconds = parseClockSeconds(startStr),
                  let endSeconds = parseClockSeconds(endStr),
                  endSeconds >= startSeconds else {
                continue
            }

            let budgetID = "\(budgets.count + 1)-\(rawTitle)"
            budgets.append(SectionTimeBudget(
                id: budgetID,
                sectionTitle: rawTitle,
                startSeconds: startSeconds,
                endSeconds: endSeconds
            ))
        }

        return budgets
    }

    private static func parseClockSeconds(_ clock: String) -> TimeInterval? {
        let parts = clock.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 2:
            return parts[0] * 60.0 + parts[1]
        case 3:
            return parts[0] * 3600.0 + parts[1] * 60.0 + parts[2]
        default:
            return nil
        }
    }

    // MARK: - Pacing Adjustment Hints (## 時間調整用のメモ)

    private enum PacingCategory {
        case speedUp
        case slowDown
        case bonusQA
    }

    private static func parsePacingAdjustmentHints(
        from sections: [Level2Section],
        headings: [String]
    ) -> PacingAdjustmentHints {
        let candidates = deduplicatePreservingOrder(
            headings + ["時間調整用のメモ", "時間調整メモ", "時間調整用メモ", "時間調整"]
        )
        let matchedSections = sections.filter { matchesHeading($0.heading, candidates: candidates) }
        guard !matchedSections.isEmpty else {
            return .empty
        }

        var speedUpHints: [String] = []
        var slowDownHints: [String] = []
        var bonusQAHints: [String] = []

        for section in matchedSections {
            let lines = section.body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var currentCategory: PacingCategory?
            var inCodeFence = false
            var fenceChar: Character = "`"

            for line in lines {
                if updateCodeFenceState(line: line, inCodeFence: &inCodeFence, fenceChar: &fenceChar) {
                    continue
                }
                if inCodeFence { continue }

                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { continue }

                if trimmed.hasPrefix("###") {
                    let headingText = stripTrailingHashes(
                        trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                    )
                    currentCategory = classifyPacingCategory(headingText)
                    continue
                }

                guard let bulletContent = extractBulletContent(from: trimmed) else {
                    continue
                }

                if let (label, value) = splitLabeledBullet(bulletContent),
                   let inlineCategory = classifyPacingCategory(label) {
                    currentCategory = inlineCategory
                    if !value.isEmpty {
                        appendPacingHint(
                            value,
                            to: inlineCategory,
                            speedUp: &speedUpHints,
                            slowDown: &slowDownHints,
                            bonusQA: &bonusQAHints
                        )
                    }
                    continue
                }

                if let activeCategory = currentCategory {
                    let cleaned = stripInlineMarkdownEmphasis(bulletContent)
                    if !cleaned.isEmpty {
                        appendPacingHint(
                            cleaned,
                            to: activeCategory,
                            speedUp: &speedUpHints,
                            slowDown: &slowDownHints,
                            bonusQA: &bonusQAHints
                        )
                    }
                }
            }
        }

        return PacingAdjustmentHints(
            speedUpHints: deduplicatePreservingOrder(speedUpHints),
            slowDownHints: deduplicatePreservingOrder(slowDownHints),
            bonusQAHints: deduplicatePreservingOrder(bonusQAHints)
        )
    }

    private static func classifyPacingCategory(_ text: String) -> PacingCategory? {
        let cleaned = stripInlineMarkdownEmphasis(text).lowercased()
        if cleaned.contains("巻きたい") || cleaned.contains("短縮") || cleaned.contains("押して") || cleaned.contains("カット") || cleaned.contains("超過") {
            return .speedUp
        }
        if cleaned.contains("余った") || cleaned.contains("延長") || cleaned.contains("時間が余") || cleaned.contains("余裕") || cleaned.contains("補足") {
            return .slowDown
        }
        if cleaned.contains("聞かれたら") || cleaned.contains("質問されたら") || cleaned.contains("深掘り") {
            return .bonusQA
        }
        return nil
    }

    private static func appendPacingHint(
        _ hint: String,
        to category: PacingCategory,
        speedUp: inout [String],
        slowDown: inout [String],
        bonusQA: inout [String]
    ) {
        let normalized = normalizeUnicodeMinus(hint.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !normalized.isEmpty else { return }
        switch category {
        case .speedUp:
            speedUp.append(normalized)
        case .slowDown:
            slowDown.append(normalized)
        case .bonusQA:
            bonusQA.append(normalized)
        }
    }

    private static func splitLabeledBullet(_ content: String) -> (String, String)? {
        guard let colonIndex = content.firstIndex(where: { $0 == "：" || $0 == ":" }) else {
            return nil
        }
        let rawLabel = String(content[..<colonIndex])
        let rawValue = String(content[content.index(after: colonIndex)...])
        let label = stripInlineMarkdownEmphasis(rawLabel).trimmingCharacters(in: .whitespaces)
        let value = stripInlineMarkdownEmphasis(rawValue).trimmingCharacters(in: .whitespaces)
        guard !label.isEmpty else { return nil }
        return (label, value)
    }

    // MARK: - Glossary / Symbol Table Parsing (## 記号の一覧)

    private static func parseGlossaryEntries(
        from sections: [Level2Section],
        headings: [String]
    ) -> [PronunciationEntry] {
        let candidates = deduplicatePreservingOrder(
            headings + ["記号の一覧", "記号一覧", "用語辞書", "Glossary"]
        )
        let matchedSections = sections.filter { matchesHeading($0.heading, candidates: candidates) }
        guard !matchedSections.isEmpty else { return [] }

        var entries: [PronunciationEntry] = []
        var seenSurfaces: Set<String> = []

        for section in matchedSections {
            let lines = section.body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var inCodeFence = false
            var fenceChar: Character = "`"

            for line in lines {
                if updateCodeFenceState(line: line, inCodeFence: &inCodeFence, fenceChar: &fenceChar) {
                    continue
                }
                if inCodeFence { continue }

                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.contains("|") else { continue }

                let cells = splitMarkdownTableRow(trimmed)
                guard cells.count >= 2 else { continue }

                // セパレータ行（--- | :---: 等）およびヘッダ行をスキップ
                if isTableSeparatorRow(cells) || isGlossaryHeaderRow(cells) {
                    continue
                }

                let surface = cleanGlossaryCell(cells[0])
                let reading = cleanGlossaryCell(cells[1])

                guard !surface.isEmpty, !reading.isEmpty else { continue }
                let dedupKey = surface.lowercased()
                guard !seenSurfaces.contains(dedupKey) else { continue }
                seenSurfaces.insert(dedupKey)

                entries.append(PronunciationEntry(surface: surface, reading: reading))
            }
        }

        return entries
    }

    /// インライン数式 `$|x|$` やインラインコード `` `a|b` ``・エスケープ `\|` を保護しながら Markdown 表のセルを分割する．
    private static func splitMarkdownTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") {
            trimmed.removeFirst()
        }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") {
            trimmed.removeLast()
        }

        var cells: [String] = []
        var current = ""
        var inInlineMath = false
        var inInlineCode = false
        var isEscaped = false

        for ch in trimmed {
            if isEscaped {
                current.append(ch)
                isEscaped = false
                continue
            }

            if ch == "\\" {
                current.append(ch)
                isEscaped = true
                continue
            }

            if ch == "`" && !inInlineMath {
                inInlineCode.toggle()
                current.append(ch)
                continue
            }

            if ch == "$" && !inInlineCode {
                inInlineMath.toggle()
                current.append(ch)
                continue
            }

            if ch == "|" && !inInlineMath && !inInlineCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                continue
            }

            current.append(ch)
        }

        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    private static func isTableSeparatorRow(_ cells: [String]) -> Bool {
        cells.allSatisfy { cell in
            let stripped = cell.trimmingCharacters(in: .whitespaces)
            guard !stripped.isEmpty else { return true }
            return stripped.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
        }
    }

    private static func isGlossaryHeaderRow(_ cells: [String]) -> Bool {
        let first = cells[0].lowercased()
        let second = cells[1].lowercased()
        let headerFirst: Set<String> = ["記号", "用語", "表記", "symbol", "term", "surface"]
        let headerSecond: Set<String> = ["読み方", "読み", "よみ", "reading", "pronunciation"]
        return headerFirst.contains(first) && headerSecond.contains(second)
    }

    private static func cleanGlossaryCell(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "\\|", with: "|")
        if text.hasPrefix("`") && text.hasSuffix("`") && text.count >= 2 {
            text = String(text.dropFirst().dropLast())
        }
        if text.hasPrefix("$$") && text.hasSuffix("$$") && text.count >= 4 {
            text = String(text.dropFirst(2).dropLast(2))
        } else if text.hasPrefix("$") && text.hasSuffix("$") && text.count >= 2 {
            text = String(text.dropFirst().dropLast())
        }
        text = stripInlineMarkdownEmphasis(text)
        return normalizeUnicodeMinus(text).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Presentation Notices (## 発表時の注意)

    private static func parsePresentationNotices(
        from sections: [Level2Section],
        headings: [String]
    ) -> [String] {
        let candidates = deduplicatePreservingOrder(
            headings + ["発表時の注意", "注意点", "Notes"]
        )
        let matchedSections = sections.filter { matchesHeading($0.heading, candidates: candidates) }
        guard !matchedSections.isEmpty else { return [] }

        var notices: [String] = []
        for section in matchedSections {
            let lines = section.body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if let bullet = extractBulletContent(from: trimmed) {
                    let cleaned = stripInlineMarkdownEmphasis(bullet)
                    if !cleaned.isEmpty {
                        notices.append(cleaned)
                    }
                }
            }
        }
        return deduplicatePreservingOrder(notices)
    }

    // MARK: - Wikilinks Extraction ([[...]])

    private static func extractLinkedQANoteNames(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\[\[([^\[\]]+)\]\]"#) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)
        var names: [String] = []
        for match in matches {
            guard match.numberOfRanges >= 2,
                  let innerRange = Range(match.range(at: 1), in: text) else { continue }
            var raw = String(text[innerRange])
            if let aliasPipe = raw.firstIndex(of: "|") {
                raw = String(raw[..<aliasPipe])
            }
            if let anchorHash = raw.firstIndex(of: "#") {
                raw = String(raw[..<anchorHash])
            }
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty {
                names.append(cleaned)
            }
        }
        return deduplicatePreservingOrder(names)
    }

    // MARK: - Figure Pause Cue Auto-Injection

    private static func injectFigurePauseCues(into body: String) -> String {
        guard let figureRegex = try? NSRegularExpression(
            pattern: #"図\s*(\d+(?:\.\d+)*[A-Za-z]?)\s*(?:をご覧|をみて|を見て|を)"#
        ) else {
            return body
        }

        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var inCodeFence = false
        var fenceChar: Character = "`"

        let processed = lines.map { line -> String in
            if updateCodeFenceState(line: line, inCodeFence: &inCodeFence, fenceChar: &fenceChar) {
                return line
            }
            if inCodeFence { return line }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                return line
            }

            // 既存の演出キュー `[...]` が同じ行に既に含まれていれば重複付与しない
            if line.contains("[") && line.contains("]") {
                return line
            }

            let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
            guard let match = figureRegex.firstMatch(in: line, range: nsRange),
                  match.numberOfRanges >= 2,
                  let idRange = Range(match.range(at: 1), in: line) else {
                return line
            }

            let figNumber = String(line[idRange])
            let cue = "[図\(figNumber) / 一呼吸]"
            return "\(cue) \(line)"
        }

        return processed.joined(separator: "\n")
    }

    // MARK: - Utility Helpers

    private static func extractBulletContent(from trimmedLine: String) -> String? {
        for prefix in ["- ", "* ", "+ ", "• ", "・"] {
            if trimmedLine.hasPrefix(prefix) {
                return String(trimmedLine.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        if let regex = try? NSRegularExpression(pattern: #"^\d+[.)．]\s+(.+)$"#) {
            let range = NSRange(trimmedLine.startIndex..<trimmedLine.endIndex, in: trimmedLine)
            if let match = regex.firstMatch(in: trimmedLine, range: range),
               match.numberOfRanges >= 2,
               let contentRange = Range(match.range(at: 1), in: trimmedLine) {
                return String(trimmedLine[contentRange]).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func stripInlineMarkdownEmphasis(_ text: String) -> String {
        text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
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

    private static func firstRegexMatch(
        pattern: String,
        in text: String,
        options: NSRegularExpression.Options = []
    ) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range) else {
            return nil
        }
        var groups: [String] = []
        for idx in 0..<match.numberOfRanges {
            if let r = Range(match.range(at: idx), in: text) {
                groups.append(String(text[r]))
            } else {
                groups.append("")
            }
        }
        return groups
    }
}
