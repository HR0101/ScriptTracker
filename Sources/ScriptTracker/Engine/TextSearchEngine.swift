import Foundation

public struct TextSearchOptions: Equatable, Hashable, Sendable {
    public var isCaseSensitive: Bool
    public var isRegularExpression: Bool
    public var isWidthInsensitive: Bool

    public init(
        isCaseSensitive: Bool = false,
        isRegularExpression: Bool = false,
        isWidthInsensitive: Bool = true
    ) {
        self.isCaseSensitive = isCaseSensitive
        self.isRegularExpression = isRegularExpression
        self.isWidthInsensitive = isWidthInsensitive
    }
}

public struct TextSearchMatch: Equatable, Hashable, Sendable {
    public let nsRange: NSRange
    public let sectionTitle: String?

    public init(nsRange: NSRange, sectionTitle: String? = nil) {
        self.nsRange = nsRange
        self.sectionTitle = sectionTitle
    }
}

public enum TextSearchError: Error, Equatable, Sendable, LocalizedError {
    case patternTooLong(limit: Int)
    case invalidRegularExpression(String)

    public var errorDescription: String? {
        switch self {
        case .patternTooLong(let limit):
            return "正規表現パターンが長すぎます（上限: \(limit)文字）。"
        case .invalidRegularExpression(let detail):
            return "正規表現が不正です: \(detail)"
        }
    }
}

public enum TextSearchEngine {
    public static let maxRegexPatternLength = 256

    private struct HeadingEntry: Sendable {
        let location: Int
        let title: String
    }

    private struct TokenSpan: Sendable {
        let tokenID: Int
        let range: NSRange
    }

    public static func findMatches(
        in text: String,
        query: String,
        options: TextSearchOptions = .init()
    ) throws -> [TextSearchMatch] {
        guard !query.isEmpty else {
            return []
        }

        let nsText = text as NSString
        let matchedRanges: [NSRange]

        if options.isRegularExpression {
            matchedRanges = try findRegexRanges(in: nsText, pattern: query, options: options)
        } else {
            matchedRanges = findLiteralRanges(in: nsText, query: query, options: options)
        }

        guard !matchedRanges.isEmpty else {
            return []
        }

        let headings = parseMarkdownHeadings(in: nsText)
        var headingCursor = -1
        var results: [TextSearchMatch] = []
        results.reserveCapacity(matchedRanges.count)

        for range in matchedRanges {
            while headingCursor + 1 < headings.count && headings[headingCursor + 1].location <= range.location {
                headingCursor += 1
            }
            let title = headingCursor >= 0 ? headings[headingCursor].title : nil
            results.append(TextSearchMatch(nsRange: range, sectionTitle: title))
        }

        return results
    }

    public static func replaceSingle(
        in text: String,
        match: TextSearchMatch,
        replacement: String
    ) -> (updatedText: String, newCaretLocation: Int) {
        let mutable = NSMutableString(string: text)
        let totalLength = mutable.length
        let clampedLocation = max(0, min(match.nsRange.location, totalLength))
        let clampedLength = max(0, min(match.nsRange.length, totalLength - clampedLocation))
        let safeRange = NSRange(location: clampedLocation, length: clampedLength)

        mutable.replaceCharacters(in: safeRange, with: replacement)
        let newCaretLocation = clampedLocation + (replacement as NSString).length
        return (updatedText: mutable as String, newCaretLocation: newCaretLocation)
    }

    public static func replaceAll(
        in text: String,
        query: String,
        replacement: String,
        options: TextSearchOptions = .init()
    ) throws -> (updatedText: String, replacementCount: Int, matchedRanges: [NSRange]) {
        let matches = try findMatches(in: text, query: query, options: options)
        guard !matches.isEmpty else {
            return (updatedText: text, replacementCount: 0, matchedRanges: [])
        }

        let matchedRanges = matches.map(\.nsRange)
        let mutable = NSMutableString(string: text)

        for range in matchedRanges.reversed() {
            let totalLength = mutable.length
            guard range.location >= 0,
                  range.length >= 0,
                  range.location + range.length <= totalLength else {
                continue
            }
            mutable.replaceCharacters(in: range, with: replacement)
        }

        return (
            updatedText: mutable as String,
            replacementCount: matchedRanges.count,
            matchedRanges: matchedRanges
        )
    }

    public static func nextMatchIndex(currentIndex: Int?, totalCount: Int) -> Int? {
        guard totalCount > 0 else {
            return nil
        }
        guard let currentIndex else {
            return 0
        }
        if currentIndex < 0 || currentIndex >= totalCount {
            return 0
        }
        return (currentIndex + 1) % totalCount
    }

    public static func previousMatchIndex(currentIndex: Int?, totalCount: Int) -> Int? {
        guard totalCount > 0 else {
            return nil
        }
        guard let currentIndex else {
            return totalCount - 1
        }
        if currentIndex < 0 || currentIndex >= totalCount {
            return totalCount - 1
        }
        return (currentIndex - 1 + totalCount) % totalCount
    }

    public static func findTeleprompterMatchTokenIDs(
        in tokens: [ScriptToken],
        query: String,
        options: TextSearchOptions = .init()
    ) throws -> [Int] {
        guard !query.isEmpty else {
            return []
        }

        if options.isRegularExpression {
            _ = try compileRegularExpression(pattern: query, options: options)
        }

        guard !tokens.isEmpty else {
            return []
        }

        var matchedIDs = Set<Int>()

        for token in tokens {
            let singleMatches = try findMatches(in: token.text, query: query, options: options)
            if !singleMatches.isEmpty {
                matchedIDs.insert(token.id)
            }
        }

        if tokens.count > 1 {
            try collectJoinedTokenMatches(
                in: tokens,
                separator: "",
                query: query,
                options: options,
                into: &matchedIDs
            )

            if options.isRegularExpression || query.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
                try collectJoinedTokenMatches(
                    in: tokens,
                    separator: " ",
                    query: query,
                    options: options,
                    into: &matchedIDs
                )
            }
        }

        return matchedIDs.sorted()
    }

    private static func findLiteralRanges(
        in nsText: NSString,
        query: String,
        options: TextSearchOptions
    ) -> [NSRange] {
        let totalLength = nsText.length
        guard totalLength > 0 else {
            return []
        }

        var compareOptions: NSString.CompareOptions = []
        if !options.isCaseSensitive {
            compareOptions.insert(.caseInsensitive)
        }
        if options.isWidthInsensitive {
            compareOptions.insert(.widthInsensitive)
        }

        var ranges: [NSRange] = []
        var searchLocation = 0

        while searchLocation < totalLength {
            let searchRange = NSRange(location: searchLocation, length: totalLength - searchLocation)
            let found = nsText.range(of: query, options: compareOptions, range: searchRange, locale: nil)
            if found.location == NSNotFound {
                break
            }
            ranges.append(found)
            if found.length == 0 {
                searchLocation = found.location + 1
            } else {
                searchLocation = found.location + found.length
            }
        }

        return ranges
    }

    private static func compileRegularExpression(
        pattern: String,
        options: TextSearchOptions
    ) throws -> NSRegularExpression {
        if pattern.count > maxRegexPatternLength {
            throw TextSearchError.patternTooLong(limit: maxRegexPatternLength)
        }

        var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
        if !options.isCaseSensitive {
            regexOptions.insert(.caseInsensitive)
        }

        do {
            return try NSRegularExpression(pattern: pattern, options: regexOptions)
        } catch {
            throw TextSearchError.invalidRegularExpression(error.localizedDescription)
        }
    }

    private static func findRegexRanges(
        in nsText: NSString,
        pattern: String,
        options: TextSearchOptions
    ) throws -> [NSRange] {
        let regex = try compileRegularExpression(pattern: pattern, options: options)
        let fullRange = NSRange(location: 0, length: nsText.length)
        let swiftText = nsText as String

        return regex.matches(in: swiftText, options: [], range: fullRange)
            .map(\.range)
            .filter { $0.location != NSNotFound }
    }

    private static func parseMarkdownHeadings(in nsText: NSString) -> [HeadingEntry] {
        let totalLength = nsText.length
        guard totalLength > 0 else {
            return []
        }

        var headings: [HeadingEntry] = []
        var lineStart = 0

        while lineStart < totalLength {
            let lineRange = nsText.lineRange(for: NSRange(location: lineStart, length: 0))
            let rawLine = nsText.substring(with: lineRange)
            if let title = extractMarkdownHeadingTitle(from: rawLine) {
                headings.append(HeadingEntry(location: lineRange.location, title: title))
            }
            let nextStart = lineRange.location + lineRange.length
            if nextStart <= lineStart {
                break
            }
            lineStart = nextStart
        }

        return headings
    }

    private static func extractMarkdownHeadingTitle(from rawLine: String) -> String? {
        let trimmedLine = rawLine.trimmingCharacters(in: .newlines)
        var index = trimmedLine.startIndex

        var leadingSpaces = 0
        while index < trimmedLine.endIndex && trimmedLine[index] == " " && leadingSpaces < 3 {
            index = trimmedLine.index(after: index)
            leadingSpaces += 1
        }

        var hashCount = 0
        while index < trimmedLine.endIndex && trimmedLine[index] == "#" && hashCount < 6 {
            index = trimmedLine.index(after: index)
            hashCount += 1
        }

        guard hashCount > 0, index < trimmedLine.endIndex else {
            return nil
        }

        let afterHashes = trimmedLine[index]
        guard afterHashes == " " || afterHashes == "\t" else {
            return nil
        }

        var content = trimmedLine[index...].trimmingCharacters(in: .whitespaces)
        while content.hasSuffix("#") {
            let candidate = content.dropLast().trimmingCharacters(in: .whitespaces)
            if candidate.isEmpty {
                break
            }
            content = candidate
        }

        return content.isEmpty ? nil : content
    }

    private static func collectJoinedTokenMatches(
        in tokens: [ScriptToken],
        separator: String,
        query: String,
        options: TextSearchOptions,
        into matchedIDs: inout Set<Int>
    ) throws {
        let separatorLength = (separator as NSString).length
        var joined = ""
        var spans: [TokenSpan] = []
        spans.reserveCapacity(tokens.count)

        var offset = 0
        for (index, token) in tokens.enumerated() {
            if index > 0 && separatorLength > 0 {
                joined.append(separator)
                offset += separatorLength
            }
            let tokenLength = (token.text as NSString).length
            joined.append(token.text)
            spans.append(TokenSpan(tokenID: token.id, range: NSRange(location: offset, length: tokenLength)))
            offset += tokenLength
        }

        let matches = try findMatches(in: joined, query: query, options: options)
        guard !matches.isEmpty else {
            return
        }

        var spanCursor = 0
        for match in matches {
            let matchStart = match.nsRange.location
            let matchEnd = match.nsRange.location + match.nsRange.length

            while spanCursor < spans.count && (spans[spanCursor].range.location + spans[spanCursor].range.length) <= matchStart {
                spanCursor += 1
            }

            var probe = spanCursor
            while probe < spans.count {
                let span = spans[probe]
                let spanStart = span.range.location
                let spanEnd = span.range.location + span.range.length

                if match.nsRange.length == 0 {
                    if spanStart > matchStart {
                        break
                    }
                    if matchStart >= spanStart && matchStart <= spanEnd {
                        matchedIDs.insert(span.tokenID)
                    }
                } else {
                    if spanStart >= matchEnd {
                        break
                    }
                    if spanEnd > matchStart && spanStart < matchEnd {
                        matchedIDs.insert(span.tokenID)
                    }
                }
                probe += 1
            }
        }
    }
}
