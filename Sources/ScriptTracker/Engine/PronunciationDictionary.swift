import Combine
import Foundation

public struct PronunciationEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var surface: String
    public var reading: String

    public init(id: UUID = UUID(), surface: String, reading: String) {
        self.id = id
        self.surface = surface
        self.reading = reading
    }
}

public enum PronunciationDictionary {
    public static let builtInTeXReadings: [(symbol: String, reading: String)] = [
        (#"\mathbb{R}"#, "じっすう"),
        (#"\mathbb{N}"#, "しぜんすう"),
        (#"\mathbb{Z}"#, "せいすう"),
        (#"\mathbb{Q}"#, "ゆうりすう"),
        (#"\mathbb{C}"#, "ふくそすう"),
        (#"\mathbb{E}"#, "きたいち"),
        (#"\arg\max"#, "あーぐまっくす"),
        (#"\arg\min"#, "あーぐみん"),
        (#"\partial"#, "へんびぶん"),
        (#"\approx"#, "およそ"),
        (#"\propto"#, "ひれい"),
        (#"\subseteq"#, "ぶぶんしゅうごう"),
        (#"\subset"#, "しんぶぶんしゅうごう"),
        (#"\notin"#, "ぞくさない"),
        (#"\equiv"#, "ごうどう"),
        (#"\forall"#, "すべての"),
        (#"\exists"#, "そんざいする"),
        (#"\Leftrightarrow"#, "どうち"),
        (#"\Rightarrow"#, "ならば"),
        (#"\rightarrow"#, "やじるし"),
        (#"\leftarrow"#, "ひだりやじるし"),
        (#"\infty"#, "むげんだい"),
        (#"\nabla"#, "なぶら"),
        (#"\Sigma"#, "しぐま"),
        (#"\sigma"#, "しぐま"),
        (#"\alpha"#, "あるふぁ"),
        (#"\beta"#, "べーた"),
        (#"\gamma"#, "がんま"),
        (#"\Delta"#, "でるた"),
        (#"\delta"#, "でるた"),
        (#"\varepsilon"#, "いぷしろん"),
        (#"\epsilon"#, "いぷしろん"),
        (#"\zeta"#, "ぜーた"),
        (#"\theta"#, "しーた"),
        (#"\lambda"#, "らむだ"),
        (#"\Omega"#, "おめが"),
        (#"\omega"#, "おめが"),
        (#"\varphi"#, "ふぁい"),
        (#"\phi"#, "ふぁい"),
        (#"\psi"#, "ぷさい"),
        (#"\chi"#, "かい"),
        (#"\rho"#, "ろー"),
        (#"\tau"#, "たう"),
        (#"\eta"#, "いーた"),
        (#"\mu"#, "みゅー"),
        (#"\nu"#, "にゅー"),
        (#"\xi"#, "くさい"),
        (#"\Pi"#, "ぱい"),
        (#"\pi"#, "ぱい"),
        (#"\times"#, "かける"),
        (#"\cdot"#, "どっと"),
        (#"\frac"#, "ぶんの"),
        (#"\sqrt"#, "るーと"),
        (#"\prod"#, "ぷろだくと"),
        (#"\sum"#, "しぐま"),
        (#"\int"#, "いんてぐらる"),
        (#"\lim"#, "りみっと"),
        (#"\log"#, "ろぐ"),
        (#"\exp"#, "いーえっくすぴー"),
        (#"\sin"#, "さいん"),
        (#"\cos"#, "こさいん"),
        (#"\tan"#, "たんじぇんと"),
        (#"\max"#, "まっくす"),
        (#"\min"#, "みん"),
        (#"\leq"#, "いか"),
        (#"\geq"#, "いじょう"),
        (#"\neq"#, "のっといこーる"),
        (#"\le"#, "いか"),
        (#"\ge"#, "いじょう"),
        (#"\ne"#, "のっといこーる"),
        (#"\pm"#, "ぷらすまいなす"),
        (#"\cup"#, "わしゅうごう"),
        (#"\cap"#, "せきしゅうごう"),
        (#"\in"#, "いん"),
        (#"\to"#, "やじるし")
    ]

    public static let builtInCSReadings: [(term: String, reading: String)] = [
        ("kubernetes", "くーばねてぃす"),
        ("transformer", "とらんすふぉーまー"),
        ("typescript", "たいぷすくりぷと"),
        ("javascript", "じゃばすくりぷと"),
        ("tensorflow", "てんそるふろー"),
        ("swiftui", "すうぃふとゆーあい"),
        ("graphql", "ぐらふきゅーえる"),
        ("pytorch", "ぱいとーち"),
        ("whisper", "うぃすぱー"),
        ("github", "ぎっとはぶ"),
        ("docker", "どっかー"),
        ("python", "ぱいそん"),
        ("cohere", "こひあ"),
        ("openai", "おーぷんえーあい"),
        ("claude", "くろーど"),
        ("gemini", "じぇみに"),
        ("macos", "まっくおーえす"),
        ("xcode", "えっくすこーど"),
        ("swift", "すうぃふと"),
        ("react", "りあくと"),
        ("https", "えいちてぃーてぃーぴーえす"),
        ("lora", "ろーら"),
        ("json", "じぇいそん"),
        ("http", "えいちてぃーてぃーぴー"),
        ("html", "えいちてぃーえむえる"),
        ("rlhf", "あーるえるえいちえふ"),
        ("llm", "えるえるえむ"),
        ("api", "えーぴーあい"),
        ("rag", "らぐ"),
        ("gpu", "じーぴーゆー"),
        ("cpu", "しーぴーゆー"),
        ("sql", "えすきゅーえる"),
        ("url", "ゆーあーるえる"),
        ("hud", "えいちゆーでぃー"),
        ("sdk", "えすでぃーけー"),
        ("cli", "しーえるあい"),
        ("gui", "じーゆーあい"),
        ("aws", "えーだぶりゅーえす"),
        ("gcp", "じーしーぴー"),
        ("nlp", "えぬえるぴー"),
        ("ios", "あいおーえす"),
        ("ai", "えーあい"),
        ("ml", "えむえる"),
        ("ui", "ゆーあい"),
        ("ux", "ゆーえっくす"),
        ("ci", "しーあい"),
        ("cd", "しーでぃー"),
        ("os", "おーえす")
    ]

    private static let sortedTeXReadings = builtInTeXReadings.sorted { $0.symbol.count > $1.symbol.count }
    private static let sortedCSReadings = builtInCSReadings.sorted { $0.term.count > $1.term.count }

    /// 表示用に `[表示テキスト|よみがな]` から `表示テキスト` のみを残す（通常の `[ゆっくり]` はそのまま保持）。
    public static func stripAliasesForDisplay(_ text: String) -> String {
        transformInlineAliases(in: text, keepReading: false)
    }

    /// アライメント用に `[表示テキスト|よみがな]` を `よみがな` に置換する。
    public static func expandAliasesForMatching(_ text: String) -> String {
        transformInlineAliases(in: text, keepReading: true)
    }

    private static func transformInlineAliases(in text: String, keepReading: Bool) -> String {
        var result = ""
        result.reserveCapacity(text.count)

        var idx = text.startIndex
        while idx < text.endIndex {
            guard text[idx] == "[" else {
                result.append(text[idx])
                idx = text.index(after: idx)
                continue
            }

            var scan = text.index(after: idx)
            var depth = 1
            var lastPipeIndex: String.Index?

            while scan < text.endIndex && depth > 0 {
                let ch = text[scan]
                if ch == "[" {
                    depth += 1
                } else if ch == "]" {
                    depth -= 1
                    if depth == 0 { break }
                } else if ch == "|" && depth == 1 {
                    lastPipeIndex = scan
                }
                scan = text.index(after: scan)
            }

            if depth == 0, let pipeIdx = lastPipeIndex {
                let contentStart = text.index(after: idx)
                let displayPart = text[contentStart..<pipeIdx]
                let readingStart = text.index(after: pipeIdx)
                let readingPart = text[readingStart..<scan]

                if !displayPart.isEmpty && !readingPart.isEmpty {
                    result.append(contentsOf: keepReading ? readingPart : displayPart)
                    idx = text.index(after: scan)
                    continue
                }
            }

            if depth == 0 {
                let afterClose = text.index(after: scan)
                result.append(contentsOf: text[idx..<afterClose])
                idx = afterClose
            } else {
                result.append(text[idx])
                idx = text.index(after: idx)
            }
        }
        return result
    }

    /// インラインエイリアス + カスタム辞書 + TeX記号 + 英字略語を展開する。
    public static func expandTechnicalTerms(
        _ text: String,
        customEntries: [PronunciationEntry] = []
    ) -> String {
        var output = expandAliasesForMatching(text)

        let validCustom = customEntries
            .filter { !$0.surface.isEmpty && !$0.reading.isEmpty }
            .sorted { $0.surface.count > $1.surface.count }
        if !validCustom.isEmpty {
            output = applyCustomEntries(validCustom, to: output)
        }

        output = expandTeXSymbols(in: output)
        output = expandCSTerms(in: output)
        return output
    }

    private static func applyCustomEntries(_ entries: [PronunciationEntry], to text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var idx = text.startIndex

        while idx < text.endIndex {
            var matched = false
            for entry in entries {
                let surface = entry.surface
                let isPureASCII = surface.allSatisfy(\.isASCII)
                let options: String.CompareOptions = isPureASCII ? [.anchored, .caseInsensitive] : [.anchored]

                guard let range = text.range(of: surface, options: options, range: idx..<text.endIndex) else {
                    continue
                }
                if let first = surface.first, isASCIIWordChar(first),
                   idx > text.startIndex, isASCIIWordChar(text[text.index(before: idx)]) {
                    continue
                }
                if let last = surface.last, isASCIIWordChar(last),
                   range.upperBound < text.endIndex, isASCIIWordChar(text[range.upperBound]) {
                    continue
                }
                if surface.hasPrefix(#"\"#), let last = surface.last, isASCIILetter(last),
                   range.upperBound < text.endIndex, isASCIILetter(text[range.upperBound]) {
                    continue
                }

                result.append(entry.reading)
                idx = range.upperBound
                matched = true
                break
            }
            if !matched {
                result.append(text[idx])
                idx = text.index(after: idx)
            }
        }
        return result
    }

    private static func expandTeXSymbols(in text: String) -> String {
        guard text.contains(#"\"#) else { return text }
        var result = ""
        result.reserveCapacity(text.count)
        var idx = text.startIndex

        while idx < text.endIndex {
            if text[idx] == "\\" {
                var matched = false
                for item in sortedTeXReadings {
                    guard let range = text.range(of: item.symbol, options: [.anchored], range: idx..<text.endIndex) else {
                        continue
                    }
                    if let last = item.symbol.last, isASCIILetter(last),
                       range.upperBound < text.endIndex, isASCIILetter(text[range.upperBound]) {
                        continue
                    }
                    result.append(item.reading)
                    idx = range.upperBound
                    matched = true
                    break
                }
                if matched { continue }
            }
            result.append(text[idx])
            idx = text.index(after: idx)
        }
        return result
    }

    private static func expandCSTerms(in text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var idx = text.startIndex

        while idx < text.endIndex {
            let precededByWord = idx > text.startIndex && isASCIIWordChar(text[text.index(before: idx)])
            if !precededByWord && isASCIIWordChar(text[idx]) {
                var matched = false
                for item in sortedCSReadings {
                    guard let range = text.range(of: item.term, options: [.anchored, .caseInsensitive], range: idx..<text.endIndex) else {
                        continue
                    }
                    if range.upperBound < text.endIndex && isASCIIWordChar(text[range.upperBound]) {
                        continue
                    }
                    result.append(item.reading)
                    idx = range.upperBound
                    matched = true
                    break
                }
                if matched { continue }
            }
            result.append(text[idx])
            idx = text.index(after: idx)
        }
        return result
    }

    // MARK: - Filler Removal

    private static let unambiguousJapaneseFillers: [String] = [
        "えーっと", "えっとー", "うーんと", "えーと", "えっと", "あのー", "あのう", "そのー", "うーん"
    ]

    private static let boundaryJapaneseFillers: [String] = [
        "なんか", "まあ", "まー", "あー", "えー", "うー", "んー"
    ]

    private static let unambiguousEnglishFillers: [String] = [
        "umm", "uhh", "uhm", "erm", "um", "uh"
    ]

    public static func removeFillers(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = ""
        result.reserveCapacity(text.count)
        var idx = text.startIndex

        while idx < text.endIndex {
            let atLeftBoundary = idx == text.startIndex || isDelimiter(text[text.index(before: idx)])
            if atLeftBoundary {
                var consumed: String.Index?
                for filler in unambiguousJapaneseFillers {
                    if let range = text.range(of: filler, options: [.anchored], range: idx..<text.endIndex) {
                        consumed = range.upperBound
                        break
                    }
                }
                if consumed == nil {
                    for filler in boundaryJapaneseFillers {
                        if let range = text.range(of: filler, options: [.anchored], range: idx..<text.endIndex),
                           range.upperBound == text.endIndex || isDelimiter(text[range.upperBound]) {
                            consumed = range.upperBound
                            break
                        }
                    }
                }
                if consumed == nil {
                    for filler in unambiguousEnglishFillers {
                        if let range = text.range(of: filler, options: [.anchored, .caseInsensitive], range: idx..<text.endIndex),
                           range.upperBound == text.endIndex || !isASCIIWordChar(text[range.upperBound]) {
                            consumed = range.upperBound
                            break
                        }
                    }
                }

                if var nextIdx = consumed {
                    if nextIdx < text.endIndex && (text[nextIdx] == "、" || text[nextIdx] == ",") {
                        nextIdx = text.index(after: nextIdx)
                    }
                    while nextIdx < text.endIndex && text[nextIdx] == " " {
                        nextIdx = text.index(after: nextIdx)
                    }
                    idx = nextIdx
                    continue
                }
            }

            result.append(text[idx])
            idx = text.index(after: idx)
        }

        while result.contains("  ") {
            result = result.replacingOccurrences(of: "  ", with: " ")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isASCIIWordChar(_ ch: Character) -> Bool {
        guard ch.isASCII, let s = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = s.value
        return (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    private static func isASCIILetter(_ ch: Character) -> Bool {
        guard ch.isASCII, let s = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = s.value
        return (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
    }

    private static func isDelimiter(_ ch: Character) -> Bool {
        ch.isWhitespace || "、。,.!?！？「」『』()（）\n\r".contains(ch)
    }
}

@MainActor
public final class PronunciationDictionaryStore: ObservableObject {
    @Published public private(set) var entries: [PronunciationEntry] = []
    @Published public private(set) var sessionEntries: [PronunciationEntry] = []

    public var effectiveEntries: [PronunciationEntry] {
        SessionGlossaryMerger.merge(persistent: entries, session: sessionEntries)
    }

    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let fm = FileManager.default
            let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = appSupport
                .appendingPathComponent("ScriptTracker", isDirectory: true)
                .appendingPathComponent("pronunciation_dict.json")
        }
        load()
    }

    public func setSessionEntries(_ newEntries: [PronunciationEntry]) {
        sessionEntries = newEntries
    }

    public func clearSessionEntries() {
        sessionEntries = []
    }

    public func add(surface: String, reading: String) {
        let s = surface.trimmingCharacters(in: .whitespacesAndNewlines)
        let r = reading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !r.isEmpty else { return }
        if let idx = entries.firstIndex(where: { $0.surface.caseInsensitiveCompare(s) == .orderedSame }) {
            entries[idx].reading = r
        } else {
            entries.insert(PronunciationEntry(surface: s, reading: r), at: 0)
        }
        save()
    }

    public func remove(id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([PronunciationEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded
    }

    private func save() {
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}
