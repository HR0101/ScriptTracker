import Foundation

// MARK: - Markdown Import Preset

/// 構造化Markdownから原稿・時間配分・用語辞書・注意事項を抽出する際の見出しおよびキー設定．
public struct MarkdownImportPreset: Codable, Equatable, Sendable {
    public var spokenSectionHeadings: [String]
    public var pacingMemoHeadings: [String]
    public var glossaryHeadings: [String]
    public var noticeHeadings: [String]
    public var targetDurationKeys: [String]
    public var autoInjectFigurePauseCues: Bool

    public static let standard = MarkdownImportPreset()

    public init(
        spokenSectionHeadings: [String] = ["原稿", "本文", "Script", "Spoken"],
        pacingMemoHeadings: [String] = ["時間調整用のメモ", "時間調整", "Pacing"],
        glossaryHeadings: [String] = ["記号の一覧", "記号一覧", "用語辞書", "Glossary"],
        noticeHeadings: [String] = ["発表時の注意", "注意点", "Notes"],
        targetDurationKeys: [String] = ["目安時間", "target_minutes", "duration"],
        autoInjectFigurePauseCues: Bool = true
    ) {
        self.spokenSectionHeadings = spokenSectionHeadings
        self.pacingMemoHeadings = pacingMemoHeadings
        self.glossaryHeadings = glossaryHeadings
        self.noticeHeadings = noticeHeadings
        self.targetDurationKeys = targetDurationKeys
        self.autoInjectFigurePauseCues = autoInjectFigurePauseCues
    }
}

// MARK: - Section Time Budget

/// 各発表セクションの開始・終了時刻と所要時間の目安．
public struct SectionTimeBudget: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let sectionTitle: String
    public let startSeconds: TimeInterval
    public let endSeconds: TimeInterval

    public var durationSeconds: TimeInterval {
        max(0, endSeconds - startSeconds)
    }

    public init(
        id: String = UUID().uuidString,
        sectionTitle: String,
        startSeconds: TimeInterval,
        endSeconds: TimeInterval
    ) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

// MARK: - Pacing Adjustment Hints

/// 発表中のペース調整（巻き・伸ばし・追加Q&A誘導）に関するメモ．
public struct PacingAdjustmentHints: Codable, Equatable, Sendable {
    public let speedUpHints: [String]
    public let slowDownHints: [String]
    public let bonusQAHints: [String]

    public static let empty = PacingAdjustmentHints(
        speedUpHints: [],
        slowDownHints: [],
        bonusQAHints: []
    )

    public var isEmpty: Bool {
        speedUpHints.isEmpty && slowDownHints.isEmpty && bonusQAHints.isEmpty
    }

    public init(
        speedUpHints: [String] = [],
        slowDownHints: [String] = [],
        bonusQAHints: [String] = []
    ) {
        self.speedUpHints = speedUpHints
        self.slowDownHints = slowDownHints
        self.bonusQAHints = bonusQAHints
    }
}

// MARK: - Structured Script Document

/// 構造化Markdownから正規化抽出された発表原稿および付帯メタデータの共通モデル．
public struct StructuredScriptDocument: Equatable, Sendable {
    public let title: String
    public let spokenMarkdown: String
    public let targetMinutes: Double?
    public let sectionBudgets: [SectionTimeBudget]
    public let pacingHints: PacingAdjustmentHints
    public let glossaryEntries: [PronunciationEntry]
    public let presentationNotices: [String]
    public let linkedQANoteNames: [String]
    public let wasStructuredExtraction: Bool

    public init(
        title: String,
        spokenMarkdown: String,
        targetMinutes: Double? = nil,
        sectionBudgets: [SectionTimeBudget] = [],
        pacingHints: PacingAdjustmentHints = .empty,
        glossaryEntries: [PronunciationEntry] = [],
        presentationNotices: [String] = [],
        linkedQANoteNames: [String] = [],
        wasStructuredExtraction: Bool = false
    ) {
        self.title = title
        self.spokenMarkdown = spokenMarkdown
        self.targetMinutes = targetMinutes
        self.sectionBudgets = sectionBudgets
        self.pacingHints = pacingHints
        self.glossaryEntries = glossaryEntries
        self.presentationNotices = presentationNotices
        self.linkedQANoteNames = linkedQANoteNames
        self.wasStructuredExtraction = wasStructuredExtraction
    }
}

// MARK: - Structured Q&A Category

/// 構造化Q&Aカードの分類カテゴリ．
public enum StructuredQACategory: String, CaseIterable, Codable, Equatable, Sendable {
    case preSubmitted
    case priority
    case reverseQuestion
    case general

    public var displayLabel: String {
        switch self {
        case .preSubmitted:
            return "事前送付"
        case .priority:
            return "重要"
        case .reverseQuestion:
            return "逆質問"
        case .general:
            return "一般"
        }
    }
}

// MARK: - Structured Q&A Card

/// 質疑応答デッキで扱う構造化Q&Aカードモデル．
public struct StructuredQACard: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public let code: String
    public let question: String
    public let shortOralAnswer: String
    public let detailedOralAnswer: String?
    public let fullAnswer: String
    public let followUpPrompt: String?
    public let referenceLocation: String?
    public let figureRefs: [String]
    public let pageNumber: Int?
    public let keywords: [String]
    public let relatedCodes: [String]
    public let category: StructuredQACategory
    public let isStarred: Bool
    public let isDuplicateWarning: Bool

    public init(
        id: String,
        code: String,
        question: String,
        shortOralAnswer: String,
        detailedOralAnswer: String? = nil,
        fullAnswer: String,
        followUpPrompt: String? = nil,
        referenceLocation: String? = nil,
        figureRefs: [String] = [],
        pageNumber: Int? = nil,
        keywords: [String] = [],
        relatedCodes: [String] = [],
        category: StructuredQACategory = .general,
        isStarred: Bool = false,
        isDuplicateWarning: Bool = false
    ) {
        self.id = id
        self.code = code
        self.question = question
        self.shortOralAnswer = shortOralAnswer
        self.detailedOralAnswer = detailedOralAnswer
        self.fullAnswer = fullAnswer
        self.followUpPrompt = followUpPrompt
        self.referenceLocation = referenceLocation
        self.figureRefs = figureRefs
        self.pageNumber = pageNumber
        self.keywords = keywords
        self.relatedCodes = relatedCodes
        self.category = category
        self.isStarred = isStarred
        self.isDuplicateWarning = isDuplicateWarning
    }
}
