import Foundation

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
}

func expect(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw TestFailure(message: message) }
}

struct EdgeTestRunner {
    private(set) var passed = 0
    private(set) var failed = 0

    mutating func run(_ id: String, _ name: String, _ body: () throws -> Void) {
        do {
            try body()
            passed += 1
            print("[PASS] \(id): \(name)")
        } catch {
            failed += 1
            print("[FAIL] \(id): \(name) -> \(error)")
        }
    }
}

func parseJP(_ text: String) -> ParsedScript {
    ScriptParser.parse(text, language: .japanese)
}

@main
struct EdgeTestMain {
    static func main() {
        var runner = EdgeTestRunner()

// T01
runner.run("T01", "空原稿・空文字・記号のみでクラッシュせず位置維持") {
    let aligner = ScriptAligner(script: .empty)
    _ = aligner.update(recognizedText: "", isFinal: false, at: 0.1)
    _ = aligner.update(recognizedText: "  \n ", isFinal: true, at: 0.2)
    _ = aligner.update(recognizedText: "。、！？", isFinal: true, at: 0.3)
    try expect(aligner.currentSentenceIndex == 0 && aligner.currentTokenIndex == 0, "Expected (0,0)")
}

// T02
runner.run("T02", "フィラー・記号のみ連続入力で現在位置不動") {
    let aligner = ScriptAligner(script: parseJP("本日は発表します。\n開発背景を説明します。\n設計の詳細を述べます。"))
    _ = aligner.update(recognizedText: "開発背景を説明します", isFinal: true, at: 1.0)
    let anchorS = aligner.currentSentenceIndex
    let anchorT = aligner.currentTokenIndex
    for (i, t) in ["えーと", "あのー、まあ", "！？。、", "えっと、そのー"].enumerated() {
        _ = aligner.update(recognizedText: t, isFinal: i == 3, at: 1.5 + Double(i) * 0.3)
        try expect(aligner.currentSentenceIndex == anchorS && aligner.currentTokenIndex == anchorT, "Moved on filler")
    }
}

// T03
runner.run("T03", "漢字・英字・絵文字混在の境界整合") {
    let aligner = ScriptAligner(script: parseJP("🚀SwiftUIとCombineで構築しました。\nREST APIとGraphQLを統合しました。\nCI/CDと自動テストを導入しました。"))
    _ = aligner.update(recognizedText: "SwiftUIとCombineで構築しました", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "REST APIとGraphQLを統合しました", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "CI CDと自動テストを導入しました", isFinal: true, at: 3.0)
    try expect(aligner.currentSentenceIndex == 2, "Expected 2, got \(aligner.currentSentenceIndex)")
}

// T04
runner.run("T04", "軽微な言い直しでの微小逆戻り抑止") {
    let aligner = ScriptAligner(script: parseJP("背景を説明します。\nシステム構成を解説します。\n障害対応の強化を述べます。\n最後に成果をまとめます。"))
    _ = aligner.update(recognizedText: "背景を説明します", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "システム構成を解説します", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "障害対応の強化を述べます", isFinal: true, at: 3.0)
    let before = aligner.currentSentenceIndex
    _ = aligner.update(recognizedText: "えっと障害対応、いや成果を", isFinal: false, at: 3.4)
    _ = aligner.update(recognizedText: "最後に成果をまとめます", isFinal: true, at: 4.0)
    try expect(aligner.currentSentenceIndex >= before && aligner.currentSentenceIndex == 3, "Expected 3")
}

// T05
runner.run("T05", "ASR中間結果の末尾フリッカー耐性") {
    let aligner = ScriptAligner(script: parseJP("設計レビューを共有します。\n描画遅延が課題でした。\n非同期キャッシュを導入しました。\nフレームレートが安定しました。"))
    _ = aligner.update(recognizedText: "設計レビューを共有します", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "描画遅延が", isFinal: false, at: 1.3)
    _ = aligner.update(recognizedText: "描画", isFinal: false, at: 1.5)
    _ = aligner.update(recognizedText: "描画遅延が課題でした", isFinal: true, at: 1.8)
    try expect(aligner.currentSentenceIndex == 1, "Expected 1, got \(aligner.currentSentenceIndex)")
}

// T06
runner.run("T06", "段落単位の大逆戻り復帰") {
    let aligner = ScriptAligner(script: parseJP("第一段落として自己紹介と経歴をお話しします。\n大学では分散システムと機械学習を専攻しました。\n第二段落ではインターンシップでの開発経験を述べます。\n第三段落では入社後に挑戦したい領域を説明します。"))
    _ = aligner.update(recognizedText: "第一段落として自己紹介と経歴をお話しします", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "第二段落ではインターンシップでの開発経験を述べます", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "第三段落では入社後に挑戦したい領域を説明します", isFinal: true, at: 3.0)
    try expect(aligner.currentSentenceIndex >= 2, "Should advance first")
    _ = aligner.update(recognizedText: "第一段落として自己紹介と経歴をお話しします", isFinal: true, at: 5.0)
    _ = aligner.update(recognizedText: "大学では分散システムと機械学習を専攻しました", isFinal: true, at: 6.0)
    try expect(aligner.currentSentenceIndex <= 1, "Should recover to paragraph 1, got \(aligner.currentSentenceIndex)")
}

// T07
runner.run("T07", "同一中間テキスト連続コールバックの冪等性") {
    let aligner = ScriptAligner(script: parseJP("開発体制の概要です。\n二チーム構成で進めています。\n毎週振り返りを実施しています。"))
    let first = aligner.update(recognizedText: "二チーム構成で", isFinal: false, at: 0.2).sentenceIndex
    for i in 2...6 {
        let s = aligner.update(recognizedText: "二チーム構成で", isFinal: false, at: Double(i) * 0.2).sentenceIndex
        try expect(s == first, "Changed on identical partial: \(first) -> \(s)")
    }
}

// T08
runner.run("T08", "デッドゾーン（+110文字超）スキップ復帰") {
    let aligner = ScriptAligner(script: parseJP("""
    冒頭のご挨拶として本日は参加いただきありがとうございます。
    ここから中間セクションの詳細背景を順番に補足説明しますので少々長くなりますがご容赦ください。
    さらに過去三年間の運用統計データと移行計画の細かい経緯についても補足事項として記載しています。
    加えて関係各部署との調整履歴や外部ベンダーとの契約条件の比較検討内容もここに含まれています。
    ここから本題である次世代アーキテクチャの革新的な設計方針について具体的にご提案いたします。
    """))
    _ = aligner.update(recognizedText: "冒頭のご挨拶として本日は参加いただきありがとうございます", isFinal: true, at: 1.0)
    let r2 = aligner.update(recognizedText: "ここから本題である次世代アーキテクチャの革新的な設計方針について具体的にご提案いたします", isFinal: true, at: 3.0)
    try expect(aligner.currentSentenceIndex == 4, "Expected 4, got \(aligner.currentSentenceIndex) (conf=\(r2.confidence), jump=\(r2.didJump))")
}

// T09
runner.run("T09", "重複定型句でのユニーク性拮抗解除（デッドロック回避）") {
    let aligner = ScriptAligner(script: parseJP("""
    一つ目の取り組みについて説明します。
    その結果として大きな成果を得ることができました。
    具体的にはテストカバレッジを大幅に引き上げました。
    二つ目の取り組みについて説明します。
    その結果として大きな成果を得ることができました。
    具体的にはデプロイ時間を半分に短縮しました。
    """))
    _ = aligner.update(recognizedText: "一つ目の取り組みについて説明します", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "具体的にはテストカバレッジを大幅に引き上げました", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "二つ目の取り組みについて説明します", isFinal: true, at: 3.0)
    _ = aligner.update(recognizedText: "その結果として大きな成果を得ることができました", isFinal: true, at: 4.0)
    _ = aligner.update(recognizedText: "具体的にはデプロイ時間を半分に短縮しました", isFinal: true, at: 5.0)
    try expect(aligner.currentSentenceIndex == 5, "Expected 5, got \(aligner.currentSentenceIndex)")
}

// T10
runner.run("T10", "1イベントで長文が一括確定到着") {
    let aligner = ScriptAligner(script: parseJP("課題認識を共有します。\nバッチ処理が深夜に集中していました。\nイベント駆動へ段階移行しました。\n運用コストを削減できました。"))
    _ = aligner.update(recognizedText: "課題認識を共有しますバッチ処理が深夜に集中していましたイベント駆動へ段階移行しました", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "運用コストを削減できました", isFinal: true, at: 4.0)
    try expect(aligner.currentSentenceIndex == 3, "Expected 3, got \(aligner.currentSentenceIndex)")
}

// T11
runner.run("T11", "同音異義語トラップ（要点キーワード偽陽性0件）") {
    let decks = InterviewCueParser.parseDecks(from: "## 技術面接\n- [A] システム構成の最適化\n- [R] 要件定義と障害復旧")
    let cue = InterviewCueEngine(decks: decks)
    let checked = cue.ingest(transcript: "厚生労働省の広報資料と実写映画の用件を確認しました", isFinal: true, at: 1.0)
    try expect(checked.isEmpty, "False positive homophone match")
}

// T12
runner.run("T12", "ノイズ・雑談大量混入下での位置維持と本題復帰") {
    let aligner = ScriptAligner(script: parseJP("自己紹介を行います。\n分散データベースの研究について話します。\n長期インターンの経験を共有します。"))
    _ = aligner.update(recognizedText: "自己紹介を行います", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "あー今日は雨ですねマイク聞こえていますでしょうか", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "はい大丈夫ですありがとうございますでは始めます", isFinal: true, at: 3.0)
    try expect(aligner.currentSentenceIndex == 0, "Noise moved cursor")
    _ = aligner.update(recognizedText: "分散データベースの研究について話します", isFinal: true, at: 4.0)
    try expect(aligner.currentSentenceIndex == 1, "Failed to recover")
}

// T13
runner.run("T13", "専門用語最長一致＆フィラー境界破壊防止") {
    let expanded = PronunciationDictionary.expandTechnicalTerms("SwiftUIとAPI")
    try expect(expanded.contains("すうぃふとゆーあい") && expanded.contains("えーぴーあい"), "Expansion failed: \(expanded)")
    let cleaned = PronunciationDictionary.removeFillers("えーと、可能性をあのかいしゃで検証しました")
    try expect(cleaned.contains("可能性") && !cleaned.contains("えーと"), "Filler removal corrupted text: \(cleaned)")
}

// T14
runner.run("T14", "数値・単位表記揺れ＆桁違い防御（3%/300%/130%拒否）") {
    let decks = InterviewCueParser.parseDecks(from: "## 定量成果\n- [#] 30%|30パーセント\n- [#] 2倍|2ばい")
    let cue = InterviewCueEngine(decks: decks)
    let bad = cue.ingest(transcript: "3%や300%や130%ではなく30分で2番目の案でした", isFinal: true, at: 1.0)
    try expect(bad.isEmpty, "Digit boundary violated")
    _ = cue.ingest(transcript: "応答時間をさんじゅっぱーせんと短縮しました", isFinal: true, at: 2.0)
    _ = cue.ingest(transcript: "スループットを2倍に向上しました", isFinal: true, at: 3.0)
    try expect(cue.activeDeck?.checkedOutCount == 2, "Expected 2 checked out, got \(cue.activeDeck?.checkedOutCount ?? -1)")
}

// T15
runner.run("T15", "語順入れ替え＆必須数値欠落ガード") {
    let decks = InterviewCueParser.parseDecks(from: "## STAR\n- [R] 応答速度を30%改善")
    let cue = InterviewCueEngine(decks: decks)
    _ = cue.ingest(transcript: "応答速度を大幅に改善しました", isFinal: true, at: 1.0)
    try expect(cue.activeDeck?.checkedOutCount == 0, "Should not check out without 30%")
    _ = cue.ingest(transcript: "30%ほど応答速度を改善できました", isFinal: true, at: 2.0)
    try expect(cue.activeDeck?.checkedOutCount == 1, "Should check out with reordered 30%")
}

// T16
runner.run("T16", "中間結果の一瞬誤一致でのラッチ防止とロールバック") {
    let decks = InterviewCueParser.parseDecks(from: "## 技術\n- [A] キャッシュ層を内製")
    let cue = InterviewCueEngine(decks: decks)
    _ = cue.ingest(transcript: "キャッシュ層を内製", isFinal: false, at: 1.0)
    try expect(cue.activeDeck?.items[0].isTentative == true && cue.activeDeck?.items[0].isCheckedOut == false, "Should be tentative")
    _ = cue.ingest(transcript: "別チームの担当領域でした", isFinal: false, at: 1.3)
    try expect(cue.activeDeck?.items[0].isTentative == false && cue.activeDeck?.items[0].isCheckedOut == false, "Should rollback")
    _ = cue.ingest(transcript: "キャッシュ層を内製しました", isFinal: true, at: 2.0)
    try expect(cue.activeDeck?.items[0].isCheckedOut == true, "Should confirm on final")
}

// T17
runner.run("T17", "10,000文字超の長文スクロール＆処理時間上限") {
    let topics = ["音声認識基盤", "画面共有制御", "数式組版エンジン", "分散キャッシュ層", "自動テスト基盤", "メモリ最適化処理"]
    let suffixes = ["を確認します", "を検証します", "を最適化します", "を構築します", "を評価します", "を統合します"]
    let lines = (1...210).map { i in
        let topic = topics[i % topics.count]
        let suffix = suffixes[(i / 6 + i) % suffixes.count]
        return "第\(i)章では\(topic)における固有設計と評価指標および詳細手順ナンバー\(i * 17)番の\(topic)\(suffix)。"
    }
    let raw = lines.joined(separator: "\n")
    try expect(raw.count > 10_000, "Fixture too short")
    let aligner = ScriptAligner(script: parseJP(raw))
    let start = CFAbsoluteTimeGetCurrent()
    for step in stride(from: 1, through: 210, by: 6) {
        _ = aligner.update(recognizedText: lines[step - 1], isFinal: true, at: Double(step))
    }
    let elapsed = CFAbsoluteTimeGetCurrent() - start
    try expect(aligner.currentSentenceIndex > 100, "Did not advance far enough: \(aligner.currentSentenceIndex)")
    try expect(elapsed < 3.0, "Too slow: \(elapsed)s")
}

// T18
runner.run("T18", "原稿末尾到達後の余剰発話クランプ") {
    let aligner = ScriptAligner(script: parseJP("最初の導入です。\n本題の説明です。\n以上で発表を終わります。"))
    _ = aligner.update(recognizedText: "最初の導入です", isFinal: true, at: 1.0)
    _ = aligner.update(recognizedText: "本題の説明です", isFinal: true, at: 2.0)
    _ = aligner.update(recognizedText: "以上で発表を終わります", isFinal: true, at: 3.0)
    _ = aligner.update(recognizedText: "ご質問はありますでしょうか", isFinal: true, at: 4.0)
    _ = aligner.update(recognizedText: "ありがとうございました", isFinal: true, at: 5.0)
    try expect(aligner.currentSentenceIndex == 2, "Expected 2, got \(aligner.currentSentenceIndex)")
}

// T19
runner.run("T19", "手動介入クールダウン中のスナップバック防止") {
    let aligner = ScriptAligner(script: parseJP("一文目の内容です。\n二文目の内容です。\n三文目の内容です。"))
    _ = aligner.jumpTo(sentenceIndex: 2)
    aligner.registerManualOverride(until: 5.0)
    _ = aligner.update(recognizedText: "一文目の内容です", isFinal: true, at: 3.5)
    try expect(aligner.currentSentenceIndex == 2, "Snapped back during cooldown")
}

// T20
runner.run("T20", "要点キューの手動トグル・Undo・デッキ切替・リセット") {
    let cue = InterviewCueEngine(decks: InterviewCueParser.sampleDecks)
    try expect(cue.decks.count >= 3, "Expected >= 3 sample decks")
    cue.moveFocus(by: -99, at: 1.0)
    cue.toggleFocusedItem(at: 1.2)
    try expect(cue.activeDeck?.items[0].isCheckedOut == true, "Manual toggle failed")
    try expect(cue.undoLastManualOrAutoCheckout(at: 1.5) == true, "Undo failed")
    try expect(cue.activeDeck?.items[0].isCheckedOut == false, "Undo did not revert")
    cue.nextDeck()
    try expect(cue.activeDeckIndex == 1, "Next deck failed")
    cue.previousDeck()
    try expect(cue.activeDeckIndex == 0, "Previous deck failed")
    cue.toggleFocusedItem(at: 2.0)
    cue.resetActiveDeck()
    try expect(cue.activeDeck?.checkedOutCount == 0, "Reset failed")
}

        print("Summary: \(runner.passed) passed, \(runner.failed) failed (total \(runner.passed + runner.failed))")
        if runner.failed == 0 && runner.passed == 20 {
            print("ALL_20_EDGE_TESTS_PASSED")
            exit(0)
        } else {
            exit(1)
        }
    }
}
