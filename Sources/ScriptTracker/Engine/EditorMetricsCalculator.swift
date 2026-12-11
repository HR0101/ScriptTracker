import Foundation

public struct EditorSelectionMetrics: Equatable, Sendable {
    public let selectedNSRange: NSRange
    public let totalCharacters: Int
    public let totalLines: Int
    public let selectedCharacters: Int
    public let selectedSpokenCharacters: Int
    public let caretLine: Int
    public let caretColumn: Int
    public let estimatedReadingSeconds: TimeInterval
    public let currentSectionTitle: String?

    public init(
        selectedNSRange: NSRange,
        totalCharacters: Int,
        totalLines: Int,
        selectedCharacters: Int,
        selectedSpokenCharacters: Int,
        caretLine: Int,
        caretColumn: Int,
        estimatedReadingSeconds: TimeInterval,
        currentSectionTitle: String?
    ) {
        self.selectedNSRange = selectedNSRange
        self.totalCharacters = totalCharacters
        self.totalLines = totalLines
        self.selectedCharacters = selectedCharacters
        self.selectedSpokenCharacters = selectedSpokenCharacters
        self.caretLine = caretLine
        self.caretColumn = caretColumn
        self.estimatedReadingSeconds = estimatedReadingSeconds
        self.currentSectionTitle = currentSectionTitle
    }

    public static let empty = EditorSelectionMetrics(
        selectedNSRange: NSRange(location: 0, length: 0),
        totalCharacters: 0,
        totalLines: 1,
        selectedCharacters: 0,
        selectedSpokenCharacters: 0,
        caretLine: 1,
        caretColumn: 1,
        estimatedReadingSeconds: 0,
        currentSectionTitle: nil
    )
}

public struct EditorSectionOffset: Identifiable, Equatable, Sendable {
    public let id: Int
    public let title: String
    public let nsRange: NSRange
    public let charCount: Int
    public let estimatedDuration: TimeInterval

    public init(
        id: Int,
        title: String,
        nsRange: NSRange,
        charCount: Int,
        estimatedDuration: TimeInterval
    ) {
        self.id = id
        self.title = title
        self.nsRange = nsRange
        self.charCount = charCount
        self.estimatedDuration = estimatedDuration
    }
}

public enum EditorMetricsCalculator {
    private static let japaneseCharactersPerMinute: Double = 320.0
    private static let englishWordsPerMinute: Double = 140.0
    private static let defaultSectionTitle = "本文"

    public static func calculate(
        in text: String,
        selectedNSRange: NSRange,
        language: ScriptLanguage
    ) -> EditorSelectionMetrics {
        let nsText = text as NSString
        let utf16Length = nsText.length
        let clamped = clampRange(selectedNSRange, utf16Length: utf16Length)

        let lineInfos = scanLines(in: text, nsText: nsText)
        let totalLines = max(1, lineInfos.count)
        let (caretLine, caretColumn) = resolveCaretPosition(
            at: clamped.location,
            in: nsText,
            lines: lineInfos
        )

        let currentSectionTitle = nearestHeadingTitle(
            atOrBefore: clamped.location,
            lines: lineInfos
        )

        let selectedCharacters: Int
        let selectedSpokenCharacters: Int
        let estimatedReadingSeconds: TimeInterval

        if clamped.length > 0 {
            let selectedSubstring = nsText.substring(with: clamped)
            selectedCharacters = selectedSubstring.count
            let spokenMetrics = spokenMetrics(for: selectedSubstring, language: language)
            selectedSpokenCharacters = spokenMetrics.charCount
            estimatedReadingSeconds = spokenMetrics.duration
        } else {
            selectedCharacters = 0
            selectedSpokenCharacters = 0
            let sections = buildSections(from: lineInfos, language: language)
            estimatedReadingSeconds = sections.reduce(0) { $0 + $1.estimatedDuration }
        }

        return EditorSelectionMetrics(
            selectedNSRange: clamped,
            totalCharacters: text.count,
            totalLines: totalLines,
            selectedCharacters: selectedCharacters,
            selectedSpokenCharacters: selectedSpokenCharacters,
            caretLine: caretLine,
            caretColumn: caretColumn,
            estimatedReadingSeconds: estimatedReadingSeconds,
            currentSectionTitle: currentSectionTitle
        )
    }

    public static func computeSections(
        in text: String,
        language: ScriptLanguage
    ) -> [EditorSectionOffset] {
        let nsText = text as NSString
        let lineInfos = scanLines(in: text, nsText: nsText)
        return buildSections(from: lineInfos, language: language)
    }

    public static func formatClock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "00:00"
        }
        let totalSeconds = Int(seconds.rounded())
        let minutes = totalSeconds / 60
        let remainingSeconds = totalSeconds % 60
        return String(format: "%02d:%02d", minutes, remainingSeconds)
    }

    // MARK: - Internal Helpers

    private struct LineInfo: Sendable {
        let contentNSRange: NSRange
        let fullNSRange: NSRange
        let content: String
        let headingTitle: String?
    }

    private struct SpokenMetrics: Sendable {
        let charCount: Int
        let duration: TimeInterval
    }

    private static func clampRange(_ range: NSRange, utf16Length: Int) -> NSRange {
        guard range.location != NSNotFound else {
            return NSRange(location: 0, length: 0)
        }
        let safeLocation = max(0, min(range.location, utf16Length))
        let maxLength = utf16Length - safeLocation
        let safeLength = max(0, min(range.length, maxLength))
        return NSRange(location: safeLocation, length: safeLength)
    }

    private static func scanLines(in text: String, nsText: NSString) -> [LineInfo] {
        let utf16 = Array(text.utf16)
        let length = utf16.count

        if length == 0 {
            return [
                LineInfo(
                    contentNSRange: NSRange(location: 0, length: 0),
                    fullNSRange: NSRange(location: 0, length: 0),
                    content: "",
                    headingTitle: nil
                )
            ]
        }

        var lines: [LineInfo] = []
        var lineStart = 0
        var index = 0

        while index < length {
            let unit = utf16[index]
            if unit == 0x000D || unit == 0x000A {
                let breakLength: Int
                if unit == 0x000D && index + 1 < length && utf16[index + 1] == 0x000A {
                    breakLength = 2
                } else {
                    breakLength = 1
                }

                let contentRange = NSRange(location: lineStart, length: index - lineStart)
                let fullRange = NSRange(location: lineStart, length: (index + breakLength) - lineStart)
                let content = nsText.substring(with: contentRange)
                lines.append(
                    LineInfo(
                        contentNSRange: contentRange,
                        fullNSRange: fullRange,
                        content: content,
                        headingTitle: parseHeadingTitle(from: content)
                    )
                )

                index += breakLength
                lineStart = index
            } else {
                index += 1
            }
        }

        if lineStart <= length {
            let contentRange = NSRange(location: lineStart, length: length - lineStart)
            let content = nsText.substring(with: contentRange)
            lines.append(
                LineInfo(
                    contentNSRange: contentRange,
                    fullNSRange: contentRange,
                    content: content,
                    headingTitle: parseHeadingTitle(from: content)
                )
            )
        }

        return lines
    }

    private static func resolveCaretPosition(
        at utf16Location: Int,
        in nsText: NSString,
        lines: [LineInfo]
    ) -> (line: Int, column: Int) {
        guard !lines.isEmpty else {
            return (1, 1)
        }

        var low = 0
        var high = lines.count - 1
        var matchedIndex = lines.count - 1

        while low <= high {
            let mid = (low + high) / 2
            let fullRange = lines[mid].fullNSRange
            let lineEnd = fullRange.location + fullRange.length

            if utf16Location < fullRange.location {
                high = mid - 1
            } else if utf16Location >= lineEnd && mid < lines.count - 1 {
                low = mid + 1
            } else {
                matchedIndex = mid
                break
            }
        }

        let matchedLine = lines[matchedIndex]
        let clampedPrefixLength = max(
            0,
            min(utf16Location - matchedLine.contentNSRange.location, matchedLine.contentNSRange.length)
        )
        let prefixRange = NSRange(
            location: matchedLine.contentNSRange.location,
            length: clampedPrefixLength
        )
        let prefix = nsText.substring(with: prefixRange)
        return (matchedIndex + 1, prefix.count + 1)
    }

    private static func parseHeadingTitle(from line: String) -> String? {
        let trimmedLeading = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmedLeading.first == "#" else {
            return nil
        }

        var hashCount = 0
        var remainder = trimmedLeading
        while remainder.first == "#" {
            hashCount += 1
            remainder = remainder.dropFirst()
        }

        guard (1...3).contains(hashCount),
              let firstAfterHashes = remainder.first,
              firstAfterHashes == " " || firstAfterHashes == "\t" else {
            return nil
        }

        let title = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    private static func nearestHeadingTitle(
        atOrBefore utf16Location: Int,
        lines: [LineInfo]
    ) -> String? {
        var latestTitle: String?
        for line in lines {
            if line.contentNSRange.location > utf16Location {
                break
            }
            if let title = line.headingTitle {
                latestTitle = title
            }
        }
        return latestTitle
    }

    private static func buildSections(
        from lines: [LineInfo],
        language: ScriptLanguage
    ) -> [EditorSectionOffset] {
        let headingIndices = lines.indices.filter { lines[$0].headingTitle != nil }

        if headingIndices.isEmpty {
            let bodyText = lines.map(\.content).joined(separator: "\n")
            let metrics = spokenMetrics(for: bodyText, language: language)
            return [
                EditorSectionOffset(
                    id: 0,
                    title: defaultSectionTitle,
                    nsRange: NSRange(location: 0, length: 0),
                    charCount: metrics.charCount,
                    estimatedDuration: metrics.duration
                )
            ]
        }

        var sections: [EditorSectionOffset] = []
        var nextID = 0

        if let firstHeadingIndex = headingIndices.first, firstHeadingIndex > 0 {
            let leadingBody = lines[0..<firstHeadingIndex].map(\.content).joined(separator: "\n")
            let leadingMetrics = spokenMetrics(for: leadingBody, language: language)
            if leadingMetrics.charCount > 0 {
                sections.append(
                    EditorSectionOffset(
                        id: nextID,
                        title: defaultSectionTitle,
                        nsRange: NSRange(location: 0, length: 0),
                        charCount: leadingMetrics.charCount,
                        estimatedDuration: leadingMetrics.duration
                    )
                )
                nextID += 1
            }
        }

        for (offsetIndex, lineIndex) in headingIndices.enumerated() {
            let headingLine = lines[lineIndex]
            guard let title = headingLine.headingTitle else { continue }

            let bodyStart = lineIndex + 1
            let bodyEnd = (offsetIndex + 1 < headingIndices.count)
                ? headingIndices[offsetIndex + 1]
                : lines.count

            let bodyText: String
            if bodyStart < bodyEnd {
                bodyText = lines[bodyStart..<bodyEnd].map(\.content).joined(separator: "\n")
            } else {
                bodyText = ""
            }

            let metrics = spokenMetrics(for: bodyText, language: language)
            sections.append(
                EditorSectionOffset(
                    id: nextID,
                    title: title,
                    nsRange: headingLine.contentNSRange,
                    charCount: metrics.charCount,
                    estimatedDuration: metrics.duration
                )
            )
            nextID += 1
        }

        return sections
    }

    private static func spokenMetrics(
        for text: String,
        language: ScriptLanguage
    ) -> SpokenMetrics {
        let stripped = ScriptCueParser.strippingCues(from: text)
        let charCount = stripped.reduce(into: 0) { count, character in
            if !character.isWhitespace && !character.isNewline {
                count += 1
            }
        }

        let duration: TimeInterval
        switch language {
        case .japanese:
            duration = charCount > 0 ? (Double(charCount) / japaneseCharactersPerMinute) * 60.0 : 0
        case .english:
            let wordCount = stripped.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
            duration = wordCount > 0 ? (Double(wordCount) / englishWordsPerMinute) * 60.0 : 0
        }

        return SpokenMetrics(charCount: charCount, duration: duration)
    }
}
