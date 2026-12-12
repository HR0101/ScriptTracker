import Foundation

public struct FillerOccurrence: Identifiable, Equatable, Sendable {
    public let id: String
    public let word: String
    public let count: Int

    public init(id: String, word: String, count: Int) {
        self.id = id
        self.word = word
        self.count = count
    }

    public init(word: String, count: Int) {
        self.init(id: word, word: word, count: count)
    }
}

public struct SentenceMatchStatus: Identifiable, Equatable, Sendable {
    public let id: Int
    public let sectionTitle: String?
    public let text: String
    public let similarity: Double
    public let isCovered: Bool

    public init(id: Int, sectionTitle: String?, text: String, similarity: Double, isCovered: Bool) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.text = text
        self.similarity = similarity
        self.isCovered = isCovered
    }
}

public struct SpeechCoachReport: Equatable, Sendable {
    public let scriptTitle: String
    public let durationSeconds: TimeInterval
    public let spokenCharCount: Int
    public let charsPerMinute: Double
    public let paceAssessment: String
    public let coverageRate: Double
    public let totalFillerCount: Int
    public let fillerBreakdown: [FillerOccurrence]
    public let sentenceStatuses: [SentenceMatchStatus]
    public let skippedSentences: [SentenceMatchStatus]

    var hasMeasuredPace: Bool { durationSeconds > 0 && spokenCharCount > 0 }
    var paceDisplayValue: String {
        hasMeasuredPace ? "\(Int(charsPerMinute.rounded())) 字/分" : "未計測"
    }

    public init(
        scriptTitle: String,
        durationSeconds: TimeInterval,
        spokenCharCount: Int,
        charsPerMinute: Double,
        paceAssessment: String,
        coverageRate: Double,
        totalFillerCount: Int,
        fillerBreakdown: [FillerOccurrence],
        sentenceStatuses: [SentenceMatchStatus],
        skippedSentences: [SentenceMatchStatus]
    ) {
        self.scriptTitle = scriptTitle
        self.durationSeconds = durationSeconds
        self.spokenCharCount = spokenCharCount
        self.charsPerMinute = charsPerMinute
        self.paceAssessment = paceAssessment
        self.coverageRate = coverageRate
        self.totalFillerCount = totalFillerCount
        self.fillerBreakdown = fillerBreakdown
        self.sentenceStatuses = sentenceStatuses
        self.skippedSentences = skippedSentences
    }

    public func toMarkdown() -> String {
        var lines: [String] = [
            "# スピーチ診断レポート: \(scriptTitle)",
            "",
            "- **所要時間**: \(durationSeconds > 0 ? Self.formatDuration(durationSeconds) : "未計測")",
            "- **発話文字数**: \(spokenCharCount)文字",
            "- **話すペース**: \(hasMeasuredPace ? "\(paceDisplayValue)（\(paceAssessment)）" : paceDisplayValue)",
            "- **台本カバー率**: \(Int((coverageRate * 100).rounded()))%（\(sentenceStatuses.count - skippedSentences.count)/\(sentenceStatuses.count)文）",
            "- **フィラー語合計**: \(totalFillerCount)回",
            "",
            "## フィラー語内訳"
        ]
        if fillerBreakdown.isEmpty {
            lines.append("- 検出なし")
        } else {
            for item in fillerBreakdown {
                lines.append("- \(item.word): \(item.count)回")
            }
        }
        lines.append("")
        lines.append("## 読み飛ばし／言い換え候補")
        if skippedSentences.isEmpty {
            lines.append("- なし")
        } else {
            for item in skippedSentences {
                let sec = item.sectionTitle.map { "[\($0)] " } ?? ""
                lines.append("- #\(item.id + 1) \(sec)\(item.text)")
            }
        }
        return lines.joined(separator: "\n")
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        return String(format: "%d分%02d秒", clamped / 60, clamped % 60)
    }
}

public enum SpeechDiffAnalyzer {
    public static let coverageThreshold: Double = 0.35

    private static let japaneseFillers: [String] = [
        "えーと", "えっと", "あのー", "あー", "えー", "なんか", "まあ", "そのー"
    ]
    private static let englishFillers: [String] = [
        "um", "uh", "like", "you know"
    ]

    public static func analyze(
        script: ParsedScript,
        transcript: String,
        durationSeconds: TimeInterval
    ) -> SpeechCoachReport {
        let safeDuration = durationSeconds.isFinite ? max(0.0, durationSeconds) : 0
        let spokenCharCount = transcript.reduce(into: 0) { count, ch in
            if !ch.isWhitespace && !ch.isNewline { count += 1 }
        }
        let charsPerMinute = safeDuration > 0.0 ? Double(spokenCharCount) / (safeDuration / 60.0) : 0.0
        let paceAssessment = assessPace(charsPerMinute: charsPerMinute, durationSeconds: safeDuration, spokenCharCount: spokenCharCount)

        let fillerBreakdown = countFillers(in: transcript)
        let totalFillerCount = fillerBreakdown.reduce(0) { $0 + $1.count }

        let transcriptPhonetic = sanitizePhonetic(TextNormalizer.toPhoneticHiragana(transcript))
        let transcriptBigrams = makeBigramFrequencies(from: transcriptPhonetic)

        let sentenceStatuses: [SentenceMatchStatus] = script.sentences.map { sentence in
            let sentencePhonetic = sanitizePhonetic(TextNormalizer.toPhoneticHiragana(sentence.text))
            let similarity = computeBigramOverlap(
                sentencePhonetic: sentencePhonetic,
                transcriptPhonetic: transcriptPhonetic,
                transcriptBigrams: transcriptBigrams
            )
            return SentenceMatchStatus(
                id: sentence.id,
                sectionTitle: sentence.sectionTitle,
                text: sentence.text,
                similarity: similarity,
                isCovered: similarity >= coverageThreshold
            )
        }

        let skippedSentences = sentenceStatuses.filter { !$0.isCovered }
        let coveredCount = sentenceStatuses.count - skippedSentences.count
        let coverageRate = sentenceStatuses.isEmpty ? 0.0 : Double(coveredCount) / Double(sentenceStatuses.count)

        return SpeechCoachReport(
            scriptTitle: script.title,
            durationSeconds: safeDuration,
            spokenCharCount: spokenCharCount,
            charsPerMinute: charsPerMinute,
            paceAssessment: paceAssessment,
            coverageRate: coverageRate,
            totalFillerCount: totalFillerCount,
            fillerBreakdown: fillerBreakdown,
            sentenceStatuses: sentenceStatuses,
            skippedSentences: skippedSentences
        )
    }

    private static func assessPace(charsPerMinute: Double, durationSeconds: TimeInterval, spokenCharCount: Int) -> String {
        guard durationSeconds > 0.0, spokenCharCount > 0 else { return "計測不可" }
        switch charsPerMinute {
        case ..<240.0: return "ゆっくり"
        case 240.0..<300.0: return "ややゆっくり"
        case 300.0...360.0: return "ちょうど良いペース (300〜360字/分)"
        case 360.0...420.0: return "やや早口"
        default: return "早口"
        }
    }

    private static func countFillers(in transcript: String) -> [FillerOccurrence] {
        guard !transcript.isEmpty else { return [] }
        var counts: [String: Int] = [:]

        let sortedJP = japaneseFillers.sorted { $0.count > $1.count }
        var index = transcript.startIndex
        while index < transcript.endIndex {
            var matched: String?
            for filler in sortedJP where transcript[index...].hasPrefix(filler) {
                matched = filler
                break
            }
            if let filler = matched {
                counts[filler, default: 0] += 1
                index = transcript.index(index, offsetBy: filler.count)
            } else {
                index = transcript.index(after: index)
            }
        }

        let tokens = tokenizeEnglishWords(in: transcript.lowercased())
        var i = 0
        while i < tokens.count {
            if tokens[i] == "you", i + 1 < tokens.count, tokens[i + 1] == "know" {
                counts["you know", default: 0] += 1
                i += 2
            } else if tokens[i] == "um" || tokens[i] == "uh" || tokens[i] == "like" {
                counts[tokens[i], default: 0] += 1
                i += 1
            } else {
                i += 1
            }
        }

        let ordered = japaneseFillers + englishFillers
        let orderIndex = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($1, $0) })
        return counts
            .filter { $0.value > 0 }
            .map { FillerOccurrence(word: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return (orderIndex[lhs.word] ?? Int.max) < (orderIndex[rhs.word] ?? Int.max)
            }
    }

    private static func tokenizeEnglishWords(in text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        for scalar in text.unicodeScalars {
            let isWord = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57) || scalar == "'"
            if isWord {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                tokens.append(current)
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func sanitizePhonetic(_ text: String) -> String {
        String(text.filter { !$0.isWhitespace && !$0.isNewline && !$0.isPunctuation })
    }

    private static func makeBigramFrequencies(from text: String) -> [String: Int] {
        let chars = Array(text)
        guard chars.count >= 2 else { return [:] }
        var freq: [String: Int] = [:]
        for i in 0..<(chars.count - 1) {
            let bg = String([chars[i], chars[i + 1]])
            freq[bg, default: 0] += 1
        }
        return freq
    }

    private static func computeBigramOverlap(
        sentencePhonetic: String,
        transcriptPhonetic: String,
        transcriptBigrams: [String: Int]
    ) -> Double {
        guard !sentencePhonetic.isEmpty, !transcriptPhonetic.isEmpty else { return 0.0 }
        let chars = Array(sentencePhonetic)
        if chars.count == 1 { return transcriptPhonetic.contains(chars[0]) ? 1.0 : 0.0 }
        let sentenceBigrams = makeBigramFrequencies(from: sentencePhonetic)
        let total = chars.count - 1
        guard total > 0 else { return 0.0 }
        var matched = 0
        for (bg, req) in sentenceBigrams {
            if let avail = transcriptBigrams[bg] { matched += min(req, avail) }
        }
        return min(max(Double(matched) / Double(total), 0.0), 1.0)
    }
}
