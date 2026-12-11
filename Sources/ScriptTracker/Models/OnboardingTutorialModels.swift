import Combine
import SwiftUI

/// オンボーディングチュートリアルで強調表示する UI 要素のアンカー識別子。
public enum TutorialAnchorID: String, CaseIterable, Hashable, Sendable {
    /// 音声追従を開始ボタン
    case voiceTracking
    /// 発表ステージ / 原稿エディタ切替
    case modeSwitcher
    /// 目標時間カウントダウン
    case countdownTimer
    /// マイ原稿 / アウトライン & 新規作成
    case scriptLibrary
    /// 前の文 / 次の文 / 先頭へ
    case actionDeckNav
    /// デモ / カンペHUD / 集中モード
    case actionDeckTools
    /// 診断前 / Q&A / 録音文字起こし
    case actionDeckPrep
    /// 設定ボタン
    case settingsButton
}

/// ポップアップチュートリアルをアンカーのどの辺へ優先配置するかを表す方向。
public enum TutorialPopupEdge: String, Equatable, Sendable {
    case trailing
    case leading
    case top
    case bottom
}

/// チュートリアルの 1 ステップ分の表示内容と配置設定。
public struct TutorialStep: Identifiable, Equatable, Sendable {
    public let id: TutorialAnchorID
    public let stepNumber: Int
    public let title: String
    public let description: String
    public let shortcutHint: String?
    public let systemImage: String
    public let preferredEdge: TutorialPopupEdge

    public init(
        id: TutorialAnchorID,
        stepNumber: Int,
        title: String,
        description: String,
        shortcutHint: String?,
        systemImage: String,
        preferredEdge: TutorialPopupEdge
    ) {
        self.id = id
        self.stepNumber = stepNumber
        self.title = title
        self.description = description
        self.shortcutHint = shortcutHint
        self.systemImage = systemImage
        self.preferredEdge = preferredEdge
    }

    /// 初回起動時に表示する標準の 8 ステップ定義。
    public static let defaultSteps: [TutorialStep] = [
        TutorialStep(
            id: .voiceTracking,
            stepNumber: 1,
            title: "音声追従を開始",
            description: "話し始めるとマイク音声をリアルタイム認識し、いま読んでいる文へ自動でハイライトとスクロールを追従させます。",
            shortcutHint: "⌘↩",
            systemImage: "mic.fill",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .modeSwitcher,
            stepNumber: 2,
            title: "発表ステージと原稿エディタの切替",
            description: "本番用の発表ステージと、原稿を編集・検索できるエディタ画面をワンクリックで切り替えられます。",
            shortcutHint: "⌘⌥E",
            systemImage: "play.display",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .countdownTimer,
            stepNumber: 3,
            title: "目標時間カウントダウン",
            description: "発表の持ち時間に合わせて残り時間をカウントダウン表示し、ペース配分をひと目で確認できます。",
            shortcutHint: "⌘T",
            systemImage: "timer",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .scriptLibrary,
            stepNumber: 4,
            title: "マイ原稿とアウトライン",
            description: "保存した原稿の切り替えや新規作成、セクションごとのアウトライン移動をまとめて管理できます。",
            shortcutHint: "⌘N",
            systemImage: "doc.text",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .actionDeckNav,
            stepNumber: 5,
            title: "原稿ナビゲーション",
            description: "前の文・次の文への手動移動や先頭へのリセットを行い、言い直しやリハーサル時に素早く位置を調整できます。",
            shortcutHint: "⌘⌥↑↓",
            systemImage: "arrow.up.arrow.down.circle",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .actionDeckTools,
            stepNumber: 6,
            title: "デモ・カンペHUD・集中モード",
            description: "マイクなしで試せるデモ再生、他アプリ上に重ねて見られるカンペHUD、画面をすっきり保つ集中モードを呼び出せます。",
            shortcutHint: "⌘⌥U",
            systemImage: "sparkles",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .actionDeckPrep,
            stepNumber: 7,
            title: "発表前の準備ツール",
            description: "本番前の環境診断、想定Q&Aの確認、録音からの文字起こしを使って発表準備をスムーズに進められます。",
            shortcutHint: "⌘⌥P",
            systemImage: "checklist.checked",
            preferredEdge: .trailing
        ),
        TutorialStep(
            id: .settingsButton,
            stepNumber: 8,
            title: "設定・自動アップデート",
            description: "音声認識エンジンや表示サイズ、GitHubからの自動アップデート設定を調整できます。チュートリアルの再表示もここから行えます。",
            shortcutHint: nil,
            systemImage: "slider.horizontal.3",
            preferredEdge: .trailing
        )
    ]
}

/// 各 UI 要素の画面領域アンカーを収集する PreferenceKey。
public struct TutorialAnchorBoundsKey: PreferenceKey {
    public static var defaultValue: [TutorialAnchorID: Anchor<CGRect>] { [:] }

    public static func reduce(
        value: inout [TutorialAnchorID: Anchor<CGRect>],
        nextValue: () -> [TutorialAnchorID: Anchor<CGRect>]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

public extension View {
    /// この View の境界をチュートリアル強調表示用のアンカーとして登録します。
    func tutorialAnchor(_ id: TutorialAnchorID) -> some View {
        anchorPreference(key: TutorialAnchorBoundsKey.self, value: .bounds) { [id: $0] }
    }
}

/// オンボーディングチュートリアルの表示状態とステップ遷移を管理するコントローラ。
@MainActor
public final class OnboardingTutorialController: ObservableObject {
    @Published public private(set) var isPresented: Bool = false
    @Published public private(set) var currentStepIndex: Int = 0

    public let steps: [TutorialStep]
    public var onCompleteOrSkip: (() -> Void)?

    public init(steps: [TutorialStep] = TutorialStep.defaultSteps) {
        self.steps = steps
    }

    /// 現在表示中のステップ。範囲外またはステップが空の場合は `nil`。
    public var currentStep: TutorialStep? {
        guard steps.indices.contains(currentStepIndex) else {
            return nil
        }
        return steps[currentStepIndex]
    }

    /// 最初のステップにいるかどうか。
    public var isFirstStep: Bool {
        currentStepIndex <= 0
    }

    /// 最後のステップにいるかどうか。
    public var isLastStep: Bool {
        steps.isEmpty || currentStepIndex >= steps.count - 1
    }

    /// 現在の進捗率（0.0 〜 1.0）。
    public var progressFraction: Double {
        guard !steps.isEmpty else {
            return 0.0
        }
        let clampedPosition = min(max(currentStepIndex + 1, 0), steps.count)
        return Double(clampedPosition) / Double(steps.count)
    }

    /// 未完了かつ未表示の場合に限り、最初のステップからチュートリアルを開始します。
    public func startIfNeeded(hasCompleted: Bool) {
        guard !hasCompleted, !isPresented, !steps.isEmpty else {
            return
        }
        currentStepIndex = 0
        isPresented = true
    }

    /// 完了状態に関わらず、いつでも最初のステップからチュートリアルを開始します。
    public func startTour() {
        guard !steps.isEmpty else {
            return
        }
        currentStepIndex = 0
        isPresented = true
    }

    /// 次のステップへ進みます。最後のステップの場合は完了処理を実行します。
    public func next() {
        if isLastStep {
            complete()
        } else {
            currentStepIndex += 1
        }
    }

    /// 1 つ前のステップへ戻ります。
    public func previous() {
        if currentStepIndex > 0 {
            currentStepIndex -= 1
        }
    }

    /// チュートリアルをスキップして閉じ、完了コールバックを呼び出します。
    public func skip() {
        isPresented = false
        onCompleteOrSkip?()
    }

    /// チュートリアルを完了して閉じ、完了コールバックを呼び出します。
    public func complete() {
        isPresented = false
        onCompleteOrSkip?()
    }
}
