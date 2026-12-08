import Foundation
import SwiftUI

public enum ScriptCueKind: String, Codable, Equatable, Sendable, CaseIterable {
    case slow
    case pause
    case slide
    case demo
    case emphasis
    case smile
    case custom

    public var symbolName: String {
        switch self {
        case .slow: return "tortoise.fill"
        case .pause: return "pause.circle.fill"
        case .slide: return "rectangle.on.rectangle"
        case .demo: return "laptopcomputer"
        case .emphasis: return "speaker.wave.3.fill"
        case .smile: return "face.smiling.fill"
        case .custom: return "tag.fill"
        }
    }

    public var badgeColor: Color {
        switch self {
        case .slow: return .teal
        case .pause: return .indigo
        case .slide: return .blue
        case .demo: return .orange
        case .emphasis: return .red
        case .smile: return .green
        case .custom: return .gray
        }
    }
}

public struct ScriptCue: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let kind: ScriptCueKind

    public init(id: String, label: String, kind: ScriptCueKind) {
        self.id = id
        self.label = label
        self.kind = kind
    }
}

public enum ScriptCueParser {
    private static let maxCueLength = 24

    private static let cueRegex: NSRegularExpression? = {
        let pattern = #"(?:\[([^\[\]\r\n]+)\](?!\()|【([^【】\r\n]+)】)"#
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    private static let multiSpaceRegex: NSRegularExpression? = {
        try? NSRegularExpression(pattern: #"[ \t]{2,}"#, options: [])
    }()

    public static func extractCues(from text: String) -> [ScriptCue] {
        guard let cueRegex, !text.isEmpty else { return [] }
        let fullRange = NSRange(location: 0, length: (text as NSString).length)
        let matches = cueRegex.matches(in: text, options: [], range: fullRange)
        let protectedMathRanges = TeXMathParser.mathRanges(in: text)

        var cues: [ScriptCue] = []
        cues.reserveCapacity(matches.count)

        for match in matches {
            if isInsideMath(match.range, mathRanges: protectedMathRanges) { continue }
            guard let label = extractValidLabel(from: text, match: match) else { continue }
            let kind = classify(label)
            let id = "\(cues.count)-\(kind.rawValue)-\(label)"
            cues.append(ScriptCue(id: id, label: label, kind: kind))
        }

        return cues
    }

    public static func strippingCues(from text: String) -> String {
        let withoutCues = extractDisplayText(from: text)
        let withoutBold = withoutCues.replacingOccurrences(of: "**", with: "")
        return normalizeLines(withoutBold)
    }

    public static func extractDisplayText(from text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        var cleanedLines: [String] = []
        cleanedLines.reserveCapacity(lines.count)

        for line in lines {
            let wasBlank = line.trimmingCharacters(in: .whitespaces).isEmpty
            let stripped = removingValidCues(in: line)
            let normalized = collapseHorizontalSpaces(stripped).trimmingCharacters(in: .whitespaces)
            if !wasBlank && normalized.isEmpty {
                continue
            }
            cleanedLines.append(normalized)
        }

        return cleanedLines.joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    public static func classify(_ label: String) -> ScriptCueKind {
        let normalized = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if matchesAny(normalized, keywords: ["スライド", "切替", "切り替え", "めくる", "ページ", "次へ", "slide", "next"])
            || normalized == "次" {
            return .slide
        }
        if matchesAny(normalized, keywords: ["デモ", "実演", "画面", "操作", "ライブ", "demo", "live"]) {
            return .demo
        }
        if matchesAny(normalized, keywords: ["ゆっくり", "丁寧", "落ち着いて", "落とす", "スロー", "slow", "calm"]) {
            return .slow
        }
        if normalized == "間"
            || matchesAny(normalized, keywords: ["間を", "間空け", "一呼吸", "ポーズ", "沈黙", "止める", "待つ", "pause", "wait", "breath"]) {
            return .pause
        }
        if matchesAny(normalized, keywords: ["強調", "大きく", "はっきり", "強く", "重要", "ポイント", "emphasis", "loud", "stress"]) {
            return .emphasis
        }
        if matchesAny(normalized, keywords: ["笑顔", "目線", "会場", "聴衆", "アイコンタクト", "見る", "smile", "eye", "look"]) {
            return .smile
        }
        return .custom
    }

    private static func isInsideMath(_ range: NSRange, mathRanges: [NSRange]) -> Bool {
        for mathRange in mathRanges {
            if NSIntersectionRange(range, mathRange).length > 0 {
                return true
            }
        }
        return false
    }

    private static func extractValidLabel(from text: String, match: NSTextCheckingResult) -> String? {
        let captureRange: NSRange
        if match.numberOfRanges > 1, match.range(at: 1).location != NSNotFound {
            captureRange = match.range(at: 1)
        } else if match.numberOfRanges > 2, match.range(at: 2).location != NSNotFound {
            captureRange = match.range(at: 2)
        } else {
            return nil
        }

        guard let swiftRange = Range(captureRange, in: text) else { return nil }
        let trimmed = text[swiftRange].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxCueLength else { return nil }
        return trimmed
    }

    private static func removingValidCues(in line: String) -> String {
        guard let cueRegex, !line.isEmpty else { return line }
        let nsLine = line as NSString
        let totalLength = nsLine.length
        let fullRange = NSRange(location: 0, length: totalLength)
        let matches = cueRegex.matches(in: line, options: [], range: fullRange)
        guard !matches.isEmpty else { return line }
        let protectedMathRanges = TeXMathParser.mathRanges(in: line)

        var output = ""
        output.reserveCapacity(line.count)
        var cursor = 0

        for match in matches {
            let mRange = match.range
            guard mRange.location != NSNotFound,
                  mRange.location >= cursor,
                  mRange.location + mRange.length <= totalLength else {
                continue
            }
            if isInsideMath(mRange, mathRanges: protectedMathRanges) {
                continue
            }
            guard extractValidLabel(from: line, match: match) != nil else {
                continue
            }
            if mRange.location > cursor {
                output.append(nsLine.substring(with: NSRange(location: cursor, length: mRange.location - cursor)))
            }
            cursor = mRange.location + mRange.length
        }

        if cursor < totalLength {
            output.append(nsLine.substring(with: NSRange(location: cursor, length: totalLength - cursor)))
        }
        return output
    }

    private static func collapseHorizontalSpaces(_ text: String) -> String {
        guard let multiSpaceRegex, !text.isEmpty else { return text }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return multiSpaceRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: " ")
    }

    private static func normalizeLines(_ text: String) -> String {
        text
            .components(separatedBy: .newlines)
            .map { collapseHorizontalSpaces($0).trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .trimmingCharacters(in: .newlines)
    }

    private static func matchesAny(_ target: String, keywords: [String]) -> Bool {
        keywords.contains { target.contains($0) }
    }
}
