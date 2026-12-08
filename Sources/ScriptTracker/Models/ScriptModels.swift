import Foundation
import SwiftUI

public enum ScriptLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case japanese = "ja-JP"
    case english = "en-US"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .japanese:
            return "日本語"
        case .english:
            return "English"
        }
    }

    public var shortCode: String {
        switch self {
        case .japanese: return "JA"
        case .english: return "EN"
        }
    }

    public var locale: Locale {
        Locale(identifier: rawValue)
    }

    public var iso639Code: String {
        switch self {
        case .japanese: return "ja"
        case .english: return "en"
        }
    }
}

public enum SpeechEngineType: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleSpeech
    case cohereNanoLocal
    case cohereAPI

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleSpeech: return "Apple 純正"
        case .cohereNanoLocal: return "Cohere Local"
        case .cohereAPI: return "Cohere API"
        }
    }

    public var consoleTag: String {
        switch self {
        case .appleSpeech: return "APPLE ASR"
        case .cohereNanoLocal: return "COHERE 2 NANO • LOCAL"
        case .cohereAPI: return "COHERE 2 • API"
        }
    }
}

public enum HighlightTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case purple
    case amber
    case cyan
    case emerald

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .purple:
            return "パープル"
        case .amber:
            return "アンバー"
        case .cyan:
            return "シアン"
        case .emerald:
            return "エメラルド"
        }
    }

    public var accentColor: Color {
        switch self {
        case .purple:
            return Color(red: 0.545, green: 0.361, blue: 0.965) // Obsidian Amethyst #8B5CF6
        case .amber:
            return Color(red: 1.0, green: 0.651, blue: 0.0)
        case .cyan:
            return Color(red: 0.0, green: 0.780, blue: 1.0)
        case .emerald:
            return Color(red: 0.0, green: 0.800, blue: 0.522)
        }
    }

    public var highlightBackground: Color {
        accentColor.opacity(0.20)
    }
}

public enum TrackingState: Equatable, Sendable {
    case idle
    case requestingPermission
    case listening
    case paused
    case error(String)

    public var isListening: Bool {
        if case .listening = self {
            return true
        }
        return false
    }

    public var statusLabel: String {
        switch self {
        case .idle:
            return "待機中"
        case .requestingPermission:
            return "権限確認中..."
        case .listening:
            return "追従中"
        case .paused:
            return "一時停止"
        case .error(let message):
            return "エラー: \(message)"
        }
    }
}

public enum CountdownAlertLevel: Equatable, Sendable {
    case normal
    case warning
    case overtime
}

public struct ScriptToken: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String
    public let normalized: String
    public let phonetic: String
    public let sentenceIndex: Int
    public let paragraphIndex: Int
    public let charOffset: Int
    public let charLength: Int
    public let mathLatex: String?
    public let isDisplayMath: Bool

    public init(
        id: Int,
        text: String,
        normalized: String,
        phonetic: String,
        sentenceIndex: Int,
        paragraphIndex: Int,
        charOffset: Int,
        charLength: Int,
        mathLatex: String? = nil,
        isDisplayMath: Bool = false
    ) {
        self.id = id
        self.text = text
        self.normalized = normalized
        self.phonetic = phonetic
        self.sentenceIndex = sentenceIndex
        self.paragraphIndex = paragraphIndex
        self.charOffset = charOffset
        self.charLength = charLength
        self.mathLatex = mathLatex
        self.isDisplayMath = isDisplayMath
    }
}

public struct ScriptSentence: Identifiable, Equatable, Sendable {
    public let id: Int
    public let text: String
    public let paragraphIndex: Int
    public let sectionTitle: String?
    public let tokenRange: Range<Int>
    public let estimatedDuration: TimeInterval

    public init(
        id: Int,
        text: String,
        paragraphIndex: Int,
        sectionTitle: String?,
        tokenRange: Range<Int>,
        estimatedDuration: TimeInterval
    ) {
        self.id = id
        self.text = text
        self.paragraphIndex = paragraphIndex
        self.sectionTitle = sectionTitle
        self.tokenRange = tokenRange
        self.estimatedDuration = estimatedDuration
    }
}

public struct ScriptParagraph: Identifiable, Equatable, Sendable {
    public let id: Int
    public let sectionTitle: String?
    public let sentenceIndices: [Int]
    public let isHeading: Bool

    public init(
        id: Int,
        sectionTitle: String?,
        sentenceIndices: [Int],
        isHeading: Bool
    ) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.sentenceIndices = sentenceIndices
        self.isHeading = isHeading
    }
}

public struct ParsedScript: Equatable, Sendable {
    public let rawText: String
    public let title: String
    public let paragraphs: [ScriptParagraph]
    public let sentences: [ScriptSentence]
    public let tokens: [ScriptToken]
    public let totalCharacters: Int
    public let estimatedTotalDuration: TimeInterval

    public init(
        rawText: String,
        title: String,
        paragraphs: [ScriptParagraph],
        sentences: [ScriptSentence],
        tokens: [ScriptToken],
        totalCharacters: Int,
        estimatedTotalDuration: TimeInterval
    ) {
        self.rawText = rawText
        self.title = title
        self.paragraphs = paragraphs
        self.sentences = sentences
        self.tokens = tokens
        self.totalCharacters = totalCharacters
        self.estimatedTotalDuration = estimatedTotalDuration
    }

    public static let empty = ParsedScript(
        rawText: "",
        title: "",
        paragraphs: [],
        sentences: [],
        tokens: [],
        totalCharacters: 0,
        estimatedTotalDuration: 0
    )
}

public struct TrackingMatchResult: Equatable, Sendable {
    public let tokenIndex: Int
    public let sentenceIndex: Int
    public let confidence: Double
    public let matchedSnippet: String
    public let didJump: Bool

    public init(
        tokenIndex: Int,
        sentenceIndex: Int,
        confidence: Double,
        matchedSnippet: String,
        didJump: Bool
    ) {
        self.tokenIndex = tokenIndex
        self.sentenceIndex = sentenceIndex
        self.confidence = confidence
        self.matchedSnippet = matchedSnippet
        self.didJump = didJump
    }
}

public struct PresentationPaceMetrics: Equatable, Sendable {
    public var elapsedTime: TimeInterval
    public var progress: Double
    public var charactersPerMinute: Double
    public var estimatedRemainingTime: TimeInterval
    public var currentSentenceIndex: Int
    public var totalSentences: Int
    public var countdownRemaining: TimeInterval
    public var targetDuration: TimeInterval
    public var alertLevel: CountdownAlertLevel

    public init(
        elapsedTime: TimeInterval,
        progress: Double,
        charactersPerMinute: Double,
        estimatedRemainingTime: TimeInterval,
        currentSentenceIndex: Int,
        totalSentences: Int,
        countdownRemaining: TimeInterval = 300,
        targetDuration: TimeInterval = 300,
        alertLevel: CountdownAlertLevel = .normal
    ) {
        self.elapsedTime = elapsedTime
        self.progress = progress
        self.charactersPerMinute = charactersPerMinute
        self.estimatedRemainingTime = estimatedRemainingTime
        self.currentSentenceIndex = currentSentenceIndex
        self.totalSentences = totalSentences
        self.countdownRemaining = countdownRemaining
        self.targetDuration = targetDuration
        self.alertLevel = alertLevel
    }

    public static let zero = PresentationPaceMetrics(
        elapsedTime: 0,
        progress: 0,
        charactersPerMinute: 0,
        estimatedRemainingTime: 0,
        currentSentenceIndex: 0,
        totalSentences: 0,
        countdownRemaining: 300,
        targetDuration: 300,
        alertLevel: .normal
    )
}
