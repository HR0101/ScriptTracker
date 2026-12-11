import Foundation

// MARK: - SessionGlossaryMerger

/// 永続辞書とセッション限定辞書を統合する純粋ヘルパー．
/// 同一 `surface` が存在する場合は `session` 側を優先し，空エントリを除外したうえで
/// 長い `surface` 順に安定ソートして返す．
public struct SessionGlossaryMerger: Sendable {
    public init() {}

    public static func merge(
        persistent: [PronunciationEntry],
        session: [PronunciationEntry]
    ) -> [PronunciationEntry] {
        var deduplicated: [String: (priorityRank: Int, entry: PronunciationEntry)] = [:]
        deduplicated.reserveCapacity(persistent.count + session.count)

        var nextOrder = 0

        for entry in session {
            guard let key = normalizedSurfaceKey(for: entry) else { continue }
            deduplicated[key] = (priorityRank: nextOrder, entry: entry)
            nextOrder += 1
        }

        for entry in persistent {
            guard let key = normalizedSurfaceKey(for: entry) else { continue }
            if deduplicated[key] == nil {
                deduplicated[key] = (priorityRank: nextOrder, entry: entry)
                nextOrder += 1
            }
        }

        return deduplicated.values
            .sorted { lhs, rhs in
                let lhsCount = lhs.entry.surface.trimmingCharacters(in: .whitespacesAndNewlines).count
                let rhsCount = rhs.entry.surface.trimmingCharacters(in: .whitespacesAndNewlines).count
                if lhsCount != rhsCount {
                    return lhsCount > rhsCount
                }
                return lhs.priorityRank < rhs.priorityRank
            }
            .map(\.entry)
    }

    private static func normalizedSurfaceKey(for entry: PronunciationEntry) -> String? {
        let trimmedSurface = entry.surface.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedReading = entry.reading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSurface.isEmpty, !trimmedReading.isEmpty else {
            return nil
        }
        return PronunciationDictionary.normalizeMathCharacters(trimmedSurface).lowercased()
    }
}

// MARK: - PronunciationDictionary Enhancements

public extension PronunciationDictionary {
    /// 数学・情報工学・通信工学一般で頻出する標準略語および追加 TeX コマンドの読みテーブル．
    static let builtInAcademicReadings: [(term: String, reading: String)] = [
        ("eb/n0", "イービーエヌゼロ"),
        ("es/n0", "イーエスエヌゼロ"),
        ("bpsk", "ビーピーエスケー"),
        ("qpsk", "キューピーエスケー"),
        ("qam", "キュアム"),
        ("ofdm", "オーエフディーエム"),
        ("cdma", "シーディーエムエー"),
        ("tdma", "ティーディーエムエー"),
        ("fdma", "エフディーエムエー"),
        ("mimo", "マイモ"),
        ("fsk", "エフエスケー"),
        ("psk", "ピーエスケー"),
        ("ask", "エーエスケー"),
        ("bch", "ビーシーエイチ"),
        ("ldpc", "エルディーピーシー"),
        ("crc", "シーアールシー"),
        ("fec", "エフイーシー"),
        ("arq", "エーアールキュー"),
        ("sinr", "エスアイエヌアール"),
        ("snr", "エスエヌアール"),
        ("cnr", "シーエヌアール"),
        ("ber", "ビーイーアール"),
        ("ser", "エスイーアール"),
        ("fer", "エフイーアール"),
        ("awgn", "エーダブリュージーエヌ"),
        ("isi", "アイエスアイ"),
        ("ici", "アイシーアイ"),
        ("ifft", "アイエフエフティー"),
        ("fft", "エフエフティー"),
        ("idft", "アイディーエフティー"),
        ("dft", "ディーエフティー"),
        ("psd", "ピーエスディー"),
        ("pdf", "ピーディーエフ"),
        ("cdf", "シーディーエフ"),
        ("pmf", "ピーエムエフ"),
        ("i.i.d.", "アイアイディー"),
        ("iid", "アイアイディー"),
        ("mlse", "エムエルエスイー"),
        ("mmse", "エムエムエスイー"),
        ("lms", "エルエムエス"),
        ("rls", "アールエルエス"),
        ("fir", "エフアイアール"),
        ("iir", "アイアイアール"),
        ("gf(2)", "ジーエフツー"),
        ("ghz", "ギガヘルツ"),
        ("mhz", "メガヘルツ"),
        ("khz", "キロヘルツ"),
        ("gbps", "ギガビーピーエス"),
        ("mbps", "メガビーピーエス"),
        ("kbps", "キロビーピーエス"),
        ("bps", "ビーピーエス"),

        ("\\binom", "二項係数"),
        ("\\underbrace", "アンダーブレース"),
        ("\\overbrace", "オーバーブレース"),
        ("\\lfloor", "フロア"),
        ("\\rfloor", ""),
        ("\\lceil", "シーリング"),
        ("\\rceil", ""),
        ("\\mathbf", ""),
        ("\\mathrm", ""),
        ("\\text", ""),
        ("\\textbf", ""),
        ("\\textit", ""),
        ("\\textrm", ""),
        ("\\mathcal", ""),
        ("\\mathbb", ""),
        ("\\boldsymbol", ""),
        ("\\operatorname", ""),
        ("\\argmax", "アーグマックス"),
        ("\\argmin", "アーグミン"),
        ("\\Pr", "確率"),
        ("\\Var", "分散"),
        ("\\Cov", "共分散"),
        ("\\det", "行列式"),
        ("\\tr", "トレース"),
        ("\\rank", "ランク"),
        ("\\pmod", "モッド"),
        ("\\mod", "モッド")
    ]

    /// Unicode マイナス・ダッシュ類，全角括弧・演算子・数字・英字を半角へ正規化し，
    /// `g_{n-k-1}` や `2^{n-k}` のような裸の添字・上付き記法の波括弧を安全に展開する．
    static func normalizeMathCharacters(_ text: String) -> String {
        guard !text.isEmpty else { return text }

        var normalized = String()
        normalized.reserveCapacity(text.count)

        for scalar in text.unicodeScalars {
            normalized.unicodeScalars.append(normalizeMathScalar(scalar))
        }

        let unwrapped = unwrapSubscriptAndSuperscriptBraces(normalized, maxDepth: 8)
        return collapseHorizontalWhitespace(unwrapped)
    }

    /// 数式文字正規化 -> セッション優先辞書マージ適用 -> 既存の専門用語展開 -> 標準学術読みテーブル適用
    /// の順で読み展開文字列を生成する．
    static func expandWithSessionEntries(
        _ text: String,
        persistentEntries: [PronunciationEntry],
        sessionEntries: [PronunciationEntry]
    ) -> String {
        guard !text.isEmpty else { return text }

        var result = normalizeMathCharacters(text)

        let mergedEntries = SessionGlossaryMerger.merge(
            persistent: persistentEntries,
            session: sessionEntries
        )
        result = applyMergedEntries(mergedEntries, to: result)
        result = expandTechnicalTerms(result)
        result = unwrapTexCommands(result)
        result = applyBuiltInAcademicReadings(to: result)

        return collapseHorizontalWhitespace(result)
    }
}

// MARK: - Private Normalization & Expansion Helpers

private extension PronunciationDictionary {
    static let texFormattingWrapperCommands: [String] = [
        "\\operatorname",
        "\\boldsymbol",
        "\\mathcal",
        "\\mathbb",
        "\\mathbf",
        "\\mathrm",
        "\\textbf",
        "\\textit",
        "\\textrm",
        "\\text"
    ]

    static func normalizeMathScalar(_ scalar: UnicodeScalar) -> UnicodeScalar {
        let value = scalar.value

        switch value {
        case 0x2212,
             0x2010,
             0x2011,
             0x2012,
             0x2013,
             0x2014,
             0x2015,
             0xFF0D:
            return UnicodeScalar(0x2D)!
        default:
            break
        }

        if (0xFF10...0xFF19).contains(value), let ascii = UnicodeScalar(value - 0xFEE0) {
            return ascii
        }

        if ((0xFF21...0xFF3A).contains(value) || (0xFF41...0xFF5A).contains(value)),
           let ascii = UnicodeScalar(value - 0xFEE0) {
            return ascii
        }

        switch value {
        case 0xFF08: return UnicodeScalar(0x28)!
        case 0xFF09: return UnicodeScalar(0x29)!
        case 0xFF3B: return UnicodeScalar(0x5B)!
        case 0xFF3D: return UnicodeScalar(0x5D)!
        case 0xFF5B: return UnicodeScalar(0x7B)!
        case 0xFF5D: return UnicodeScalar(0x7D)!
        case 0xFF0B: return UnicodeScalar(0x2B)!
        case 0xFF0A: return UnicodeScalar(0x2A)!
        case 0xFF0F: return UnicodeScalar(0x2F)!
        case 0xFF1D: return UnicodeScalar(0x3D)!
        case 0xFF1C: return UnicodeScalar(0x3C)!
        case 0xFF1E: return UnicodeScalar(0x3E)!
        case 0xFF3E: return UnicodeScalar(0x5E)!
        case 0xFF3F: return UnicodeScalar(0x5F)!
        case 0xFF5C: return UnicodeScalar(0x7C)!
        case 0xFF5E: return UnicodeScalar(0x7E)!
        case 0xFF05: return UnicodeScalar(0x25)!
        case 0xFF06: return UnicodeScalar(0x26)!
        case 0xFF01: return UnicodeScalar(0x21)!
        case 0xFF1A: return UnicodeScalar(0x3A)!
        case 0xFF1B: return UnicodeScalar(0x3B)!
        default:
            return scalar
        }
    }

    static func unwrapSubscriptAndSuperscriptBraces(_ text: String, maxDepth: Int) -> String {
        guard maxDepth > 0, text.contains("{") else { return text }

        var output = String()
        output.reserveCapacity(text.count)

        var index = text.startIndex
        while index < text.endIndex {
            let char = text[index]
            if char == "_" || char == "^" {
                let nextIndex = text.index(after: index)
                if nextIndex < text.endIndex,
                   text[nextIndex] == "{",
                   let group = extractBalancedBraceGroup(in: text, openingBraceIndex: nextIndex) {
                    let inner = unwrapSubscriptAndSuperscriptBraces(group.content, maxDepth: maxDepth - 1)
                        .trimmingCharacters(in: .whitespaces)
                    if !inner.isEmpty {
                        if char == "_" {
                            if let last = output.last, !last.isWhitespace {
                                output.append(" ")
                            }
                            output.append(inner)
                        } else {
                            output.append("^")
                            output.append(inner)
                        }
                    }
                    index = group.afterClosingBrace
                    continue
                }
            }

            output.append(char)
            index = text.index(after: index)
        }

        return output
    }

    static func unwrapTexCommands(_ text: String) -> String {
        guard text.contains("\\") else { return text }

        var result = text

        result = replaceTwoArgTexCommand(in: result, command: "\\binom") { first, second in
            "\(first) シー \(second)"
        }

        result = replaceSingleArgTexCommand(in: result, command: "\\underbrace") { $0 }
        result = replaceSingleArgTexCommand(in: result, command: "\\overbrace") { $0 }

        for command in texFormattingWrapperCommands {
            result = replaceSingleArgTexCommand(in: result, command: command) { $0 }
        }

        return result
    }

    static func replaceSingleArgTexCommand(
        in text: String,
        command: String,
        transform: (String) -> String
    ) -> String {
        guard text.contains(command) else { return text }

        var output = String()
        output.reserveCapacity(text.count)

        var cursor = text.startIndex
        while let match = text.range(of: command, range: cursor..<text.endIndex) {
            if match.upperBound < text.endIndex, isASCIILetter(text[match.upperBound]) {
                output.append(contentsOf: text[cursor..<match.upperBound])
                cursor = match.upperBound
                continue
            }

            var braceStart = match.upperBound
            while braceStart < text.endIndex, text[braceStart] == " " || text[braceStart] == "\t" {
                braceStart = text.index(after: braceStart)
            }

            if braceStart < text.endIndex,
               text[braceStart] == "{",
               let group = extractBalancedBraceGroup(in: text, openingBraceIndex: braceStart) {
                output.append(contentsOf: text[cursor..<match.lowerBound])
                output.append(transform(unwrapTexCommands(group.content)))
                cursor = group.afterClosingBrace
            } else {
                output.append(contentsOf: text[cursor..<match.upperBound])
                cursor = match.upperBound
            }
        }

        output.append(contentsOf: text[cursor..<text.endIndex])
        return output
    }

    static func replaceTwoArgTexCommand(
        in text: String,
        command: String,
        transform: (String, String) -> String
    ) -> String {
        guard text.contains(command) else { return text }

        var output = String()
        output.reserveCapacity(text.count)

        var cursor = text.startIndex
        while let match = text.range(of: command, range: cursor..<text.endIndex) {
            if match.upperBound < text.endIndex, isASCIILetter(text[match.upperBound]) {
                output.append(contentsOf: text[cursor..<match.upperBound])
                cursor = match.upperBound
                continue
            }

            var firstStart = match.upperBound
            while firstStart < text.endIndex, text[firstStart] == " " || text[firstStart] == "\t" {
                firstStart = text.index(after: firstStart)
            }

            guard firstStart < text.endIndex,
                  text[firstStart] == "{",
                  let firstGroup = extractBalancedBraceGroup(in: text, openingBraceIndex: firstStart) else {
                output.append(contentsOf: text[cursor..<match.upperBound])
                cursor = match.upperBound
                continue
            }

            var secondStart = firstGroup.afterClosingBrace
            while secondStart < text.endIndex, text[secondStart] == " " || text[secondStart] == "\t" {
                secondStart = text.index(after: secondStart)
            }

            guard secondStart < text.endIndex,
                  text[secondStart] == "{",
                  let secondGroup = extractBalancedBraceGroup(in: text, openingBraceIndex: secondStart) else {
                output.append(contentsOf: text[cursor..<match.upperBound])
                cursor = match.upperBound
                continue
            }

            output.append(contentsOf: text[cursor..<match.lowerBound])
            let firstExpanded = unwrapTexCommands(firstGroup.content).trimmingCharacters(in: .whitespaces)
            let secondExpanded = unwrapTexCommands(secondGroup.content).trimmingCharacters(in: .whitespaces)
            output.append(transform(firstExpanded, secondExpanded))
            cursor = secondGroup.afterClosingBrace
        }

        output.append(contentsOf: text[cursor..<text.endIndex])
        return output
    }

    static func extractBalancedBraceGroup(
        in text: String,
        openingBraceIndex: String.Index
    ) -> (content: String, afterClosingBrace: String.Index)? {
        guard openingBraceIndex < text.endIndex, text[openingBraceIndex] == "{" else {
            return nil
        }

        var depth = 0
        var index = openingBraceIndex
        let contentStart = text.index(after: openingBraceIndex)

        while index < text.endIndex {
            let char = text[index]
            if char == "\\" {
                let escaped = text.index(after: index)
                if escaped < text.endIndex {
                    index = text.index(after: escaped)
                    continue
                }
            } else if char == "{" {
                depth += 1
            } else if char == "}" {
                depth -= 1
                if depth == 0 {
                    let content = String(text[contentStart..<index])
                    return (content: content, afterClosingBrace: text.index(after: index))
                }
            }
            index = text.index(after: index)
        }

        return nil
    }

    static func applyMergedEntries(
        _ entries: [PronunciationEntry],
        to text: String
    ) -> String {
        guard !entries.isEmpty else { return text }

        var result = text
        for entry in entries {
            let surface = normalizeMathCharacters(entry.surface).trimmingCharacters(in: .whitespacesAndNewlines)
            let reading = entry.reading.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !surface.isEmpty, !reading.isEmpty else { continue }

            let isASCIIOnly = surface.unicodeScalars.allSatisfy(\.isASCII)
            result = replacingTerm(
                in: result,
                target: surface,
                replacement: reading,
                caseInsensitive: isASCIIOnly,
                requireASCIIWordBoundary: isASCIIOnly
            )
        }
        return result
    }

    static func applyBuiltInAcademicReadings(to text: String) -> String {
        let sortedReadings = builtInAcademicReadings.sorted { lhs, rhs in
            lhs.term.count > rhs.term.count
        }

        var result = text
        for item in sortedReadings {
            let isTexCommand = item.term.hasPrefix("\\")
            result = replacingTerm(
                in: result,
                target: item.term,
                replacement: item.reading,
                caseInsensitive: !isTexCommand,
                requireASCIIWordBoundary: true
            )
        }
        return result
    }

    static func replacingTerm(
        in text: String,
        target: String,
        replacement: String,
        caseInsensitive: Bool,
        requireASCIIWordBoundary: Bool
    ) -> String {
        guard !text.isEmpty, !target.isEmpty else { return text }

        let options: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
        let targetStartsWithASCIIWord = target.first.map(isASCIIWordCharacter) ?? false
        let targetEndsWithASCIIWord = target.last.map(isASCIIWordCharacter) ?? false
        let isTexCommand = target.first == "\\" && (target.last.map(isASCIILetter) ?? false)

        var output = String()
        output.reserveCapacity(text.count)

        var searchStart = text.startIndex
        while let range = text.range(of: target, options: options, range: searchStart..<text.endIndex) {
            var boundaryMatched = true

            if requireASCIIWordBoundary {
                if targetStartsWithASCIIWord, range.lowerBound > text.startIndex {
                    let prevChar = text[text.index(before: range.lowerBound)]
                    if isASCIIWordCharacter(prevChar) {
                        boundaryMatched = false
                    }
                }
                if boundaryMatched, targetEndsWithASCIIWord, range.upperBound < text.endIndex {
                    let nextChar = text[range.upperBound]
                    if isASCIIWordCharacter(nextChar) {
                        boundaryMatched = false
                    }
                }
                if boundaryMatched, isTexCommand, range.upperBound < text.endIndex {
                    let nextChar = text[range.upperBound]
                    if isASCIILetter(nextChar) {
                        boundaryMatched = false
                    }
                }
            }

            if boundaryMatched {
                output.append(contentsOf: text[searchStart..<range.lowerBound])
                output.append(replacement)
                searchStart = range.upperBound
            } else {
                let nextIndex = text.index(after: range.lowerBound)
                output.append(contentsOf: text[searchStart..<nextIndex])
                searchStart = nextIndex
            }
        }

        output.append(contentsOf: text[searchStart..<text.endIndex])
        return output
    }

    static func isASCIIWordCharacter(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
            return false
        }
        let value = scalar.value
        return (0x30...0x39).contains(value)
            || (0x41...0x5A).contains(value)
            || (0x61...0x7A).contains(value)
            || value == 0x5F
    }

    static func isASCIILetter(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else {
            return false
        }
        let value = scalar.value
        return (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value)
    }

    static func collapseHorizontalWhitespace(_ text: String) -> String {
        var output = String()
        output.reserveCapacity(text.count)

        var previousWasSpace = false
        for char in text {
            if char == " " || char == "\t" {
                if !previousWasSpace {
                    output.append(" ")
                    previousWasSpace = true
                }
            } else {
                if char == "\n", output.last == " " {
                    output.removeLast()
                }
                output.append(char)
                previousWasSpace = (char == "\n")
            }
        }

        if output.last == " " {
            output.removeLast()
        }
        return output
    }
}
