import Foundation

public enum ScriptParser {
    private static let japaneseCharsPerSecond: Double = 320.0 / 60.0
    private static let englishWordsPerSecond: Double = 140.0 / 60.0

    public static func parse(_ rawText: String, language: ScriptLanguage) -> ParsedScript {
        let trimmedAll = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedAll.isEmpty else { return .empty }

        let normalizedNewlines = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalizedNewlines.components(separatedBy: "\n")

        var paragraphs: [ScriptParagraph] = []
        var sentences: [ScriptSentence] = []
        var tokens: [ScriptToken] = []

        var currentSectionTitle: String?
        var extractedTitle: String?
        var currentBodyLines: [String] = []
        var globalCharOffset = 0
        var insideDoubleDollarBlock = false
        var insideBracketMathBlock = false

        func flushBodyParagraph() {
            let joined = currentBodyLines
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
            currentBodyLines.removeAll()
            guard !joined.isEmpty else { return }

            let paragraphIndex = paragraphs.count
            let rawSentences = splitIntoSentences(joined)
            var sentenceIndices: [Int] = []

            for rawSentence in rawSentences {
                let cleaned = rawSentence.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }

                if extractedTitle == nil {
                    let display = ScriptCueParser.extractDisplayText(from: cleaned)
                    let readable = TeXMathParser.replaceMathWithReadableUnicode(in: display.isEmpty ? cleaned : display)
                    extractedTitle = String(readable.prefix(40))
                }

                let sentenceIndex = sentences.count
                let tokenStart = tokens.count

                let spokenDisplay = ScriptCueParser.extractDisplayText(from: cleaned)
                let textToTokenize = spokenDisplay.isEmpty ? cleaned : spokenDisplay
                let segments = TeXMathParser.extractSegments(from: textToTokenize)

                for segment in segments {
                    switch segment {
                    case .text(let plainText):
                        let tokenStrings = TextNormalizer.tokenize(plainText, language: language)
                        for piece in tokenStrings {
                            let matchable = ScriptCueParser.strippingCues(from: piece)
                            let token = ScriptToken(
                                id: tokens.count,
                                text: piece,
                                normalized: TextNormalizer.normalize(matchable),
                                phonetic: TextNormalizer.toPhoneticHiragana(matchable),
                                sentenceIndex: sentenceIndex,
                                paragraphIndex: paragraphIndex,
                                charOffset: globalCharOffset,
                                charLength: piece.count
                            )
                            tokens.append(token)
                            globalCharOffset += piece.count
                        }

                    case .math(let latex, let isDisplay):
                        let readable = TeXMathParser.toReadableUnicode(latex)
                        let token = ScriptToken(
                            id: tokens.count,
                            text: readable.isEmpty ? latex : readable,
                            normalized: "",
                            phonetic: "",
                            sentenceIndex: sentenceIndex,
                            paragraphIndex: paragraphIndex,
                            charOffset: globalCharOffset,
                            charLength: latex.count,
                            mathLatex: latex,
                            isDisplayMath: isDisplay
                        )
                        tokens.append(token)
                        globalCharOffset += latex.count
                    }
                }
                globalCharOffset += 1

                let tokenEnd = tokens.count
                let duration = estimateDuration(for: textToTokenize, language: language)
                let sentence = ScriptSentence(
                    id: sentenceIndex,
                    text: cleaned,
                    paragraphIndex: paragraphIndex,
                    sectionTitle: currentSectionTitle,
                    tokenRange: tokenStart..<tokenEnd,
                    estimatedDuration: duration
                )
                sentences.append(sentence)
                sentenceIndices.append(sentenceIndex)
            }

            if !sentenceIndices.isEmpty {
                paragraphs.append(
                    ScriptParagraph(
                        id: paragraphIndex,
                        sectionTitle: currentSectionTitle,
                        sentenceIndices: sentenceIndices,
                        isHeading: false
                    )
                )
            }
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 複数行の $$...$$ や \[...\] ブロック内では段落分割しない
            if insideDoubleDollarBlock {
                currentBodyLines.append(trimmed)
                if trimmed.contains("$$") {
                    insideDoubleDollarBlock = false
                    flushBodyParagraph()
                }
                continue
            }

            if insideBracketMathBlock {
                currentBodyLines.append(trimmed)
                if trimmed.contains("\\]") {
                    insideBracketMathBlock = false
                    flushBodyParagraph()
                }
                continue
            }

            if trimmed.isEmpty {
                flushBodyParagraph()
                continue
            }

            if trimmed == "$$" || (trimmed.hasPrefix("$$") && !trimmed.dropFirst(2).contains("$$")) {
                flushBodyParagraph()
                insideDoubleDollarBlock = true
                currentBodyLines.append(trimmed)
                continue
            }

            if trimmed == "\\[" || (trimmed.hasPrefix("\\[") && !trimmed.contains("\\]")) {
                flushBodyParagraph()
                insideBracketMathBlock = true
                currentBodyLines.append(trimmed)
                continue
            }

            if let headingTitle = extractHeadingTitle(from: trimmed) {
                flushBodyParagraph()
                currentSectionTitle = headingTitle
                if extractedTitle == nil {
                    extractedTitle = headingTitle
                }
                let paragraphIndex = paragraphs.count
                paragraphs.append(
                    ScriptParagraph(
                        id: paragraphIndex,
                        sectionTitle: headingTitle,
                        sentenceIndices: [],
                        isHeading: true
                    )
                )
            } else {
                currentBodyLines.append(trimmed)
            }
        }
        flushBodyParagraph()

        let totalCharacters = sentences.reduce(0) { $0 + ScriptCueParser.strippingCues(from: $1.text).count }
        let totalDuration = sentences.reduce(0.0) { $0 + $1.estimatedDuration }

        return ParsedScript(
            rawText: rawText,
            title: extractedTitle ?? "無題の原稿",
            paragraphs: paragraphs,
            sentences: sentences,
            tokens: tokens,
            totalCharacters: totalCharacters,
            estimatedTotalDuration: totalDuration
        )
    }

    private static func extractHeadingTitle(from line: String) -> String? {
        if line.hasPrefix("#") {
            let stripped = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            return stripped.isEmpty ? nil : stripped
        }
        if (line.hasPrefix("[") && line.hasSuffix("]")) || (line.hasPrefix("【") && line.hasSuffix("】")) {
            let inner = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            let lower = inner.lowercased()
            if lower.hasPrefix("slide") || inner.hasPrefix("スライド") || inner.hasPrefix("パート") || inner.hasPrefix("セクション") {
                if !inner.isEmpty && inner.count <= 48 {
                    return inner
                }
            }
        }
        return nil
    }

    private static func splitIntoSentences(_ paragraph: String) -> [String] {
        let terminators: Set<Character> = ["。", "！", "？", ".", "!", "?"]
        let closingQuotes: Set<Character> = ["」", "』", "）", ")", "\"", "'", "”"]

        var results: [String] = []
        var buffer = ""
        let chars = Array(paragraph)
        var i = 0

        var inSingleDollar = false
        var inDoubleDollar = false
        var inParenMath = false
        var inBracketMath = false

        var isInsideMath: Bool {
            inSingleDollar || inDoubleDollar || inParenMath || inBracketMath
        }

        while i < chars.count {
            let ch = chars[i]

            // Handle math delimiters so dots/newlines inside TeX never split a formula
            if ch == "\\", i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "$" {
                    buffer.append(ch)
                    buffer.append(next)
                    i += 2
                    continue
                }
                if next == "(" && !isInsideMath {
                    inParenMath = true
                    buffer.append(ch)
                    buffer.append(next)
                    i += 2
                    continue
                }
                if next == ")" && inParenMath {
                    inParenMath = false
                    buffer.append(ch)
                    buffer.append(next)
                    i += 2
                    continue
                }
                if next == "[" && !isInsideMath {
                    inBracketMath = true
                    buffer.append(ch)
                    buffer.append(next)
                    i += 2
                    continue
                }
                if next == "]" && inBracketMath {
                    inBracketMath = false
                    buffer.append(ch)
                    buffer.append(next)
                    i += 2
                    continue
                }
            }

            if ch == "$" && !inParenMath && !inBracketMath {
                if i + 1 < chars.count && chars[i + 1] == "$" && !inSingleDollar {
                    inDoubleDollar.toggle()
                    buffer.append("$$")
                    i += 2
                    continue
                } else if !inDoubleDollar {
                    inSingleDollar.toggle()
                    buffer.append("$")
                    i += 1
                    continue
                }
            }

            if ch == "\n" {
                if isInsideMath {
                    buffer.append(" ")
                    i += 1
                    continue
                }
                let candidate = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    results.append(candidate)
                }
                buffer = ""
                i += 1
                continue
            }

            buffer.append(ch)

            if !isInsideMath && terminators.contains(ch) {
                if ch == ".", i + 1 < chars.count, chars[i + 1].isNumber {
                    i += 1
                    continue
                }
                while i + 1 < chars.count && closingQuotes.contains(chars[i + 1]) {
                    i += 1
                    buffer.append(chars[i])
                }
                let candidate = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    results.append(candidate)
                }
                buffer = ""
            }
            i += 1
        }

        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            results.append(tail)
        }
        return results
    }

    private static func estimateDuration(for sentence: String, language: ScriptLanguage) -> TimeInterval {
        let readable = TeXMathParser.replaceMathWithReadableUnicode(in: sentence)
        switch language {
        case .japanese:
            let charCount = max(1, readable.filter { !$0.isWhitespace }.count)
            return max(1.0, Double(charCount) / japaneseCharsPerSecond)
        case .english:
            let wordCount = max(1, readable.split(whereSeparator: \.isWhitespace).count)
            return max(1.0, Double(wordCount) / englishWordsPerSecond)
        }
    }
}
