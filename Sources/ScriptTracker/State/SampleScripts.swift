import AppKit
import Foundation
import UniformTypeIdentifiers

public struct SampleScript: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let language: ScriptLanguage
    public let targetMinutes: Double
    public let content: String

    public init(id: String, title: String, language: ScriptLanguage, targetMinutes: Double = 5.0, content: String) {
        self.id = id
        self.title = title
        self.language = language
        self.targetMinutes = targetMinutes
        self.content = content
    }
}

public enum SampleScripts {
    public static let all: [SampleScript] = [
        SampleScript(
            id: "product-ai-assistant",
            title: "プロダクト発表サンプル（AIアシスタント開発）",
            language: .japanese,
            targetMinutes: 5.0,
            content: """
            # 導入
            [笑顔] 皆さん、こんにちは。
            本日は、日々の開発業務を支援する新しいAIアシスタントのプロダクトをご紹介します。
            チームでのソフトウェア開発では、コードを書く時間以上に調査やレビューに多くの時間がかかっています。
            私たちは、その見えないボトルネックを解消するためにこのツールを設計しました。

            ## 課題
            [スライド切替] 従来のチャット型AIは、毎回前提となる仕様やファイル構成を説明し直す手間がありました。
            また、プロジェクト固有の規約や過去の設計判断を十分に踏まえた提案が難しいという課題もありました。
            [ゆっくり] 開発者が本当に求めているのは、文脈を理解したうえで必要なときだけ静かに手を貸してくれる相棒です。

            ## 解決策とデモ
            [デモ開始] そこで私たちが開発したのが、リポジトリ全体の文脈を継続的に把握するローカル連携型のAIアシスタントです。
            変更されたファイルやテスト結果を自動で読み込み、現在のタスクに即した修正案をリアルタイムに提示します。
            失敗したユニットテストを選択すると、原因の仮説と最小限の修正パッチが数秒で生成されます。
            ワンクリックで差分を確認して適用できるため、思考を途切れさせずに開発を進められます。

            ## 今後の展望
            [スライド切替] 現在は社内チームでの先行運用を行っており、レビュー待ち時間が平均で約3割短縮されました。
            [間を空ける] 来月にはパブリックベータ版の公開を予定していますので、ぜひフィードバックをお寄せください。
            以上で発表を終わります、ご清聴ありがとうございました。
            """
        ),
        SampleScript(
            id: "research-realtime-speech",
            title: "研究・LT発表サンプル（リアルタイム音声処理）",
            language: .japanese,
            targetMinutes: 5.0,
            content: """
            ## 背景
            本発表では、発表原稿にリアルタイムで追従する音声処理システムについて紹介します。
            プレゼンテーション中に原稿を目で追う作業は、話し手にとって大きな認知負荷になります。
            特に早口になったり言い換えが発生したりすると、従来の単純な文字列一致では追従が外れてしまいます。

            ## 手法
            [スライド切替] 本手法では、ストリーミング音声認識の途中結果に対して、局所的なアライメント探索を適用しています。
            まず認識テキストと原稿の双方をひらがな読みに正規化し、表記揺れや句読点の違いを吸収します。
            次に現在位置の前後ウィンドウ内だけを対象に類似度スコアを計算し、誤ジャンプを防ぎながら進行位置を更新します。

            ## 評価結果
            [強調] 日本語および英語の模擬発表データを用いて評価した結果、言い換えを含む発話でも94パーセント以上の文で正確な現在位置を維持できました。
            発話からハイライト更新までの平均遅延は約180ミリ秒となり、発表者が違和感を覚えにくい水準を達成しています。

            ## まとめ
            [ゆっくり] 局所探索と読み正規化の活用により、低遅延かつ頑健な原稿追従を実現できました。
            以上でLTを終わります、ありがとうございました。
            """
        ),
        SampleScript(
            id: "product-pitch-english",
            title: "Product Pitch Demo (English)",
            language: .english,
            targetMinutes: 3.0,
            content: """
            # Introduction
            [smile] Good afternoon, everyone, and thank you for joining us today.
            I am excited to introduce ScriptTracker, a real-time teleprompter built for natural, confident presentations.

            ## The Problem
            [slide] Most teleprompters rely on manual controls or rigid timers that break down the moment you pause or improvise.
            When the text falls behind or races ahead, presenters lose eye contact and break their rhythm.

            ## Live Demo
            [demo] Let me show you how ScriptTracker handles a live presentation right now.
            As I read through this script, the active sentence stays highlighted and the view scrolls smoothly without any keyboard input.

            ## Conclusion
            [slow] Our goal is simple: let you focus on your audience while your script quietly keeps up.
            Thank you for listening, and I would love to answer your questions.
            """
        ),
    ]

    public static let ltTemplate = """
    # タイトル・自己紹介
    [笑顔] 皆さん、こんにちは。今日は〇〇について5分間でお話しします。

    ## 1. 背景・課題
    [スライド切替] 普段の開発・研究で、こんな課題を感じたことはありませんか？
    ここに具体的なエピソードや数字を書きます。

    ## 2. 解決策・やったこと
    [スライド切替] そこで私が取り組んだのが、〇〇というアプローチです。
    [強調] 一番のポイントは〇〇です。

    ## 3. デモ・結果
    [デモ開始] 実際の動作（または結果）をご覧ください。
    結果として〇〇が改善しました。

    ## 4. まとめ
    [ゆっくり] 最後にまとめです。今日の発表で覚えて帰ってほしいのは〇〇です。
    [間を空ける] ご清聴ありがとうございました。
    """

    public static let researchTemplate = """
    # 研究背景と目的
    皆さん、こんにちは。本日は「〇〇に関する研究」について発表します。
    従来手法では〇〇という課題が残されていました。
    本研究の目的は、〇〇によってこの課題を解決することです。

    ## 提案手法
    [スライド切替] 提案手法の全体像をスライドに示します。
    大きく分けて2つの工夫があります。1つ目は〇〇、2つ目は〇〇です。

    ## 評価実験と結果
    [スライド切替] 提案手法の有効性を検証するため、〇〇のデータセットを用いて評価実験を行いました。
    [強調] 実験の結果、従来手法と比較して精度が〇〇パーセント向上しました。

    ## 考察と今後の課題
    一方で、〇〇の条件では精度が低下する傾向も見られました。
    今後は〇〇の改良を進めていく予定です。

    ## まとめ
    [ゆっくり] 以上、〇〇に関する研究の発表でした。ご清聴ありがとうございました。
    """

    public static var defaultScript: SampleScript { all[0] }
}

public enum ScriptDocumentIO {
    private static var openContentTypes: [UTType] {
        var types: [UTType] = [.plainText]
        if let mdType = UTType(filenameExtension: "md") {
            types.append(mdType)
        }
        if let markdownType = UTType(filenameExtension: "markdown"), !types.contains(markdownType) {
            types.append(markdownType)
        }
        return types
    }

    private static var saveContentTypes: [UTType] {
        var types: [UTType] = []
        if let mdType = UTType(filenameExtension: "md") {
            types.append(mdType)
        }
        types.append(.plainText)
        return types
    }

    @MainActor
    public static func openScriptPanel() -> (title: String, content: String, filePath: String)? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = openContentTypes

        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }

        let content: String
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) {
            content = utf8
        } else {
            var detectedEncoding = String.Encoding.utf8
            guard let fallback = try? String(contentsOf: url, usedEncoding: &detectedEncoding) else {
                return nil
            }
            content = fallback
        }

        let title = url.deletingPathExtension().lastPathComponent
        return (title: title, content: content, filePath: url.path)
    }

    @MainActor
    @discardableResult
    public static func saveScriptPanel(content: String, suggestedName: String) -> String? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = saveContentTypes
        panel.allowsOtherFileTypes = false

        let trimmedName = suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = trimmedName.isEmpty ? "script" : trimmedName
        let lowercased = baseName.lowercased()
        if lowercased.hasSuffix(".md") || lowercased.hasSuffix(".txt") {
            panel.nameFieldStringValue = baseName
        } else {
            panel.nameFieldStringValue = "\(baseName).md"
        }

        guard panel.runModal() == .OK, let url = panel.url else {
            return nil
        }

        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url.path
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
            return nil
        }
    }
}
