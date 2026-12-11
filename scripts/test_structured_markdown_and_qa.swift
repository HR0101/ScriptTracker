#!/usr/bin/env swift
import Foundation

// Command Line Tools 単体で本番ソースを直接コンパイルして 22 件の構造化Markdown・Q&A・セキュリティ・セッション辞書テストを実行するランナー．
let fm = FileManager.default
let root = URL(fileURLWithPath: fm.currentDirectoryPath)
let driverPath = URL(fileURLWithPath: "/tmp/structured_markdown_qa_driver.swift")
let binaryPath = URL(fileURLWithPath: "/tmp/structured_markdown_qa_test_bin")

let driverSource = #"""
import Foundation

var passed = 0
var failed = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if condition() {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
    }
}

func runAllTests() async {
    // 1. YAML 目安時間 + ## 原稿 のみの厳密抽出
    do {
        let md = """
        ---
        title: 合成テスト発表
        目安時間: 8分
        ---

        # 合成テスト発表

        ## 式の解説
        ここは解説メモであり，原稿本体には含めないこと．

        ## 原稿
        ### 導入（0:00-0:30）
        本日は標本化定理の基礎について説明します．

        ### 本論 (0:30-3:00)
        帯域制限された信号は標本化周波数で復元できます．

        ## 添削
        語尾をもう少し簡潔にする．ここも原稿に混入してはいけない．
        """
        let doc = StructuredMarkdownImporter.parseScript(md, fallbackTitle: "フォールバック")
        check(doc.wasStructuredExtraction, "1: wasStructuredExtraction should be true")
        check(doc.targetMinutes == 8.0, "1: targetMinutes should be 8.0, got \(String(describing: doc.targetMinutes))")
        check(doc.title == "合成テスト発表", "1: title mismatch")
        check(doc.spokenMarkdown.contains("本日は標本化定理の基礎について説明します．"), "1: spoken body missing")
        check(!doc.spokenMarkdown.contains("ここは解説メモであり"), "1: non-spoken section leaked")
        check(!doc.spokenMarkdown.contains("語尾をもう少し簡潔にする"), "1: review section leaked")
    }

    // 2. 通常Markdownのフォールバック
    do {
        let plain = "# 通常ドキュメント\n\n特別なセクション見出しを持たない一般的なMarkdown本文です．"
        let doc = StructuredMarkdownImporter.parseScript(plain, fallbackTitle: "通常")
        check(!doc.wasStructuredExtraction, "2: plain markdown should not be structured extraction")
        check(doc.spokenMarkdown.contains("特別なセクション見出しを持たない"), "2: plain body preserved")
    }

    // 3. SectionTimeBudget 抽出
    do {
        let md = """
        ## 原稿
        ### 導入（0:00-0:30）
        導入
        ### 本論 (0:30-3:00)
        本論
        ### まとめ（3:00-5:00）
        まとめ
        """
        let doc = StructuredMarkdownImporter.parseScript(md)
        check(doc.sectionBudgets.count == 3, "3: expected 3 budgets, got \(doc.sectionBudgets.count)")
        if doc.sectionBudgets.count == 3 {
            check(doc.sectionBudgets[0].sectionTitle == "導入" && doc.sectionBudgets[0].endSeconds == 30, "3: intro budget")
            check(doc.sectionBudgets[1].sectionTitle == "本論" && doc.sectionBudgets[1].startSeconds == 30 && doc.sectionBudgets[1].endSeconds == 180, "3: body budget")
            check(doc.sectionBudgets[2].sectionTitle == "まとめ" && doc.sectionBudgets[2].endSeconds == 300, "3: summary budget")
        }
    }

    // 4. 時間調整用のメモ抽出
    do {
        let md = """
        ## 原稿
        本文です．
        ## 時間調整用のメモ
        - 巻きたい: 途中の数値例を省略して結論へ進む
        - 余った: 雑音電力の物理的な意味を補足する
        - 聞かれたら: 補間フィルタの理想特性について回答する
        """
        let doc = StructuredMarkdownImporter.parseScript(md)
        check(doc.pacingHints.speedUpHints.contains { $0.contains("途中の数値例を省略") }, "4: speedUpHints")
        check(doc.pacingHints.slowDownHints.contains { $0.contains("雑音電力の物理的な意味") }, "4: slowDownHints")
        check(doc.pacingHints.bonusQAHints.contains { $0.contains("補間フィルタの理想特性") }, "4: bonusQAHints")
    }

    // 5. 記号の一覧テーブル（$|x|$ パイプ衝突耐性）
    do {
        let md = """
        ## 原稿
        信号 $|x|$ を用います．
        ## 記号の一覧
        | 記号 | 読み方 | 意味 |
        | --- | --- | --- |
        | $|x|$ | エックスの絶対値 | 振幅 |
        | $S_n(f)$ | エスエヌエフ | 雑音電力スペクトル密度 |
        | $\\|y\\|$ | ワイのノルム | ベクトル長 |
        """
        let doc = StructuredMarkdownImporter.parseScript(md)
        check(doc.glossaryEntries.count == 3, "5: expected 3 glossary entries, got \(doc.glossaryEntries.count)")
        check(doc.glossaryEntries.first { $0.surface.contains("|x|") }?.reading == "エックスの絶対値", "5: |x| entry")
        check(doc.glossaryEntries.first { $0.surface.contains("S_n(f)") }?.reading == "エスエヌエフ", "5: S_n(f) entry")
    }

    // 6. 図参照への一呼吸キュー自動付与と重複防止
    do {
        let md = """
        ## 原稿
        まず図6.18をご覧ください．波形が周期的に繰り返されています．
        次に[図6.19 / 一呼吸]図6.19をご覧ください．こちらは帯域制限後の波形です．
        """
        let doc = StructuredMarkdownImporter.parseScript(md)
        check(doc.spokenMarkdown.contains("[図6.18 / 一呼吸]"), "6: auto cue for 図6.18")
        let count19 = doc.spokenMarkdown.components(separatedBy: "[図6.19 / 一呼吸]").count - 1
        check(count19 == 1, "6: no duplicate cue for 図6.19")
    }

    // 7. 系統A Q&Aデッキ完全解析
    do {
        let qa = """
        **S1** ★〔送られた質問〕〔キーワード: 標本化, 折り返し雑音, エイリアシング〕
        質問: 標本化周波数が不足すると何が起きますか？
        - 口頭で（約15秒）: 元の周波数成分が重なり合い，折り返し雑音が発生します．
        - 口頭で（約30秒）: 帯域幅Wに対して2W未満で標本化するとスペクトルが重なります．
        - 追い質問: 事前に帯域制限フィルタを入れる理由は？
        - 見る所：5ページ 図6.21
        - 関連：G3, D8
        """
        let cards = StructuredQADeckParser.parseQADeck(qa)
        check(cards.count == 1, "7: expected 1 card, got \(cards.count)")
        if let c = cards.first {
            check(c.code == "S1" && c.category == .preSubmitted && c.isStarred, "7: code/category/star")
            check(c.keywords.contains("折り返し雑音"), "7: keywords")
            check(c.shortOralAnswer.contains("折り返し雑音が発生"), "7: 15s oral answer")
            check(c.detailedOralAnswer?.contains("2W未満") == true, "7: 30s oral answer")
            check(c.followUpPrompt?.contains("帯域制限フィルタ") == true, "7: followUp")
            check(c.pageNumber == 5 && c.figureRefs.contains("図6.21"), "7: pageNumber/figureRefs")
            check(c.relatedCodes == ["G3", "D8"], "7: relatedCodes")
        }
    }

    // 8. 番号付き・見出しQ&Aフォールバック
    do {
        let num = "1. 量子化誤差とは何ですか？\n回答: 丸め誤差です．\n\n2. 改善方法は？\n回答: ビット数を増やします．"
        let head = "### Q1 白色雑音の定義は？\nすべての周波数で一定です．\n### Q2 整合フィルタは？\nSNRを最大化します．"
        check(StructuredQADeckParser.parseQADeck(num).count == 2, "8: numbered cards")
        let hCards = StructuredQADeckParser.parseQADeck(head)
        check(hCards.count == 2 && hCards[0].code == "Q1", "8: heading cards")
    }

    // 9. 聴講質問 > [!warning] 重複フラグ
    do {
        let listener = """
        ### L1 フィルタ次数のトレードオフ
        質問: 遅延はどう変化しますか？

        > [!warning] 重複注意
        > ### L2 折り返し雑音の発生条件
        > 質問: 標本化周波数が低いと何が起きますか？（重複）
        """
        let items = StructuredQADeckParser.parseListenerQuestions(listener)
        check(items.count == 2, "9: listener count")
        check(items.first { $0.code == "L1" }?.isDuplicateWarning == false, "9: L1 not duplicate")
        check(items.first { $0.code == "L2" }?.isDuplicateWarning == true, "9: L2 flagged duplicate")
    }

    // 10. search ランキング + 重複非表示
    do {
        let deck = """
        **S1** 〔キーワード: 標本化, 図6.21〕
        質問: 標本化スペクトルについて
        - 口頭で（約15秒）: 図6.21のとおりです．
        - 見る所：5ページ 図6.21

        **D8** 〔キーワード: 電力計算, 6.66〕
        質問: 式6.66の導出手順は？
        - 口頭で（約15秒）: 期待値の線形性から導けます．
        - 見る所：8ページ 式6.66

        > [!warning] 重複
        > **L2** 〔キーワード: 標本化, 図6.21〕
        > 質問: 図6.21の重複質問です．
        """
        let cards = StructuredQADeckParser.parseQADeck(deck)
        check(StructuredQADeckParser.search(cards, query: "S1").first?.code == "S1", "10: code exact search")
        let figRes = StructuredQADeckParser.search(cards, query: "図6.21", hideDuplicates: true)
        check(figRes.first?.code == "S1" && !figRes.contains { $0.isDuplicateWarning }, "10: figure search hides dup")
        check(StructuredQADeckParser.search(cards, query: "図6.21", hideDuplicates: false).contains { $0.code == "L2" }, "10: show dup when false")
        check(StructuredQADeckParser.search(cards, query: "6.66").first?.code == "D8", "10: eq id search")
    }

    // 11. formatReferenceLocation ページオフセット補正 & クランプ
    do {
        let card = StructuredQACard(
            id: "r1", code: "S1", question: "q", shortOralAnswer: "a", fullAnswer: "a",
            referenceLocation: "5ページ 図6.21", figureRefs: ["図6.21"], pageNumber: 5
        )
        check(StructuredQADeckParser.formatReferenceLocation(card, pageOffset: 1)?.contains("p.6") == true, "11: +1 offset")
        check(StructuredQADeckParser.formatReferenceLocation(card, pageOffset: -10)?.contains("p.1") == true, "11: clamped to p.1")
        check(StructuredQADeckParser.formatReferenceLocation(card, pageOffset: 0) == "5ページ 図6.21", "11: zero offset")
    }

    // 12. suggestFromTranscript 最大3件 & 無関係発話空
    do {
        let deck = """
        **S1** 〔キーワード: 標本化, 折り返し雑音〕
        質問: 条件は？
        **S2** 〔キーワード: 標本化, 復元フィルタ〕
        質問: 復元は？
        **S3** 〔キーワード: 標本化, インパルス列〕
        質問: モデルは？
        **S4** 〔キーワード: 標本化, 帯域制限〕
        質問: 帯域制限は？
        """
        let cards = StructuredQADeckParser.parseQADeck(deck)
        let matched = StructuredQADeckParser.suggestFromTranscript(cards, recentTranscript: "標本化と折り返し雑音について", limit: 3)
        check(matched.count == 3 && matched.first?.code == "S1", "12: top-3 suggestions")
        let unrelated = StructuredQADeckParser.suggestFromTranscript(cards, recentTranscript: "明日の天気と昼食の予定", limit: 3)
        check(unrelated.isEmpty, "12: unrelated speech empty")
    }

    // 13 & 14. KnowledgeFileSecurityGuard
    do {
        check(KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename("script.md.bak_20261204"), "13: .bak rejected")
        check(!KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename("seminar_script.md"), "13: .md allowed")
        for path in ["/tmp/a.md.bak_20261204", "/tmp/a.pdf", "/tmp/a.tex", "/tmp/a.ai"] {
            check(!KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: URL(fileURLWithPath: path), fileSize: 100).isAllowed, "13: \(path) rejected")
        }
        let validURL = URL(fileURLWithPath: "/tmp/valid.md")
        check(!KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: validURL, fileSize: 2 * 1024 * 1024 + 1).isAllowed, "13: >2MB rejected")
        check(KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: validURL, fileSize: 1024).isAllowed, "13: valid md allowed")
        check(!KnowledgeFileSecurityGuard.validateTextData(Data([0x41, 0x00, 0x42])).isAllowed, "13: NUL byte rejected")
        check(KnowledgeFileSecurityGuard.validateTextData(Data("正常テキスト".utf8)).isAllowed, "13: UTF-8 allowed")
        let sanitized = KnowledgeFileSecurityGuard.sanitizeForExternalDisplay("担当 24A1234 <@U99999>")
        check(!sanitized.contains("24A1234") && !sanitized.contains("<@U99999>"), "13: sanitize redacts tokens")
        check(KnowledgeFileSecurityGuard.shouldWarnExternalDisplayExposure(isMirroring: true, connectedScreenCount: 2, hasSensitiveQADeckLoaded: true) != nil, "14: mirroring warning")
        check(KnowledgeFileSecurityGuard.shouldWarnExternalDisplayExposure(isMirroring: false, connectedScreenCount: 1, hasSensitiveQADeckLoaded: true) == nil, "14: single screen nil")
    }

    // 15 & 16. SessionKnowledgeStore (Read-Freeze, pacing hints, pageOffset, sectionBudgetDelta, suggestions)
    await MainActor.run {
        let store = SessionKnowledgeStore()
        let doc1 = StructuredMarkdownImporter.parseScript("---\n目安時間: 5分\n---\n## 原稿\n### 導入（0:00-0:30）\n初期です．\n## 時間調整用のメモ\n- 巻きたい: 数値例をスキップ\n- 余った: 背景を補足")
        let doc2 = StructuredMarkdownImporter.parseScript("---\n目安時間: 10分\n---\n## 原稿\n上書きです．")
        store.applyStructuredDocument(doc1)
        store.setReadFrozen(true)
        store.applyStructuredDocument(doc2)
        check(store.structuredDocument?.targetMinutes == 5.0, "15: Read-Freeze blocks overwrite")
        check(store.activePacingHint(paceDeltaSeconds: -30)?.isBehind == true, "16: -30s speedUp hint")
        check(store.activePacingHint(paceDeltaSeconds: 30)?.isBehind == false, "16: +30s slowDown hint")
        check(store.activePacingHint(paceDeltaSeconds: 10) == nil, "16: +10s nil")
        check(store.sectionBudgetDelta(for: "導入", elapsedTime: 45)?.remainingSeconds == -15, "16: section delta")

        let count = store.loadQADeck(from: "**S1** 〔キーワード: 標本化, 折り返し雑音〕\n質問: 原因は？\n- 口頭で（約15秒）: 不足です．", sourceName: "qa.md")
        check(count == 1, "16: loadQADeck count")
        store.adjustPageOffset(by: 10)
        check(store.pageOffset == 5, "16: pageOffset clamped to +5")
        store.updatePassiveSuggestions(transcript: "折り返し雑音について")
        check(store.passiveASRSuggestions.first?.code == "S1", "16: passive suggestions")

        store.setReadFrozen(false)
        store.applyStructuredDocument(doc2)
        check(store.structuredDocument?.targetMinutes == 10.0, "15: unfrozen allows overwrite")
    }

    // 17. PronunciationDictionary & SessionGlossaryMerger
    do {
        check(PronunciationDictionary.normalizeMathCharacters("x \u{2212} y = \u{2212}1") == "x - y = -1", "17: unicode minus normalized")
        let persistent = [PronunciationEntry(surface: "SNR", reading: "えすえぬあーる"), PronunciationEntry(surface: "f", reading: "えふ")]
        let session = [PronunciationEntry(surface: "SNR", reading: "しんごうたいざつおんひ"), PronunciationEntry(surface: "   ", reading: "空")]
        let merged = SessionGlossaryMerger.merge(persistent: persistent, session: session)
        check(merged.count == 2 && merged[0].surface == "SNR" && merged[0].reading == "しんごうたいざつおんひ", "17: session priority merge")
        let expanded = PronunciationDictionary.expandWithSessionEntries("SNR と BPSK", persistentEntries: persistent, sessionEntries: session)
        check(expanded.contains("しんごうたいざつおんひ") && expanded.contains("ビーピーエスケー"), "17: expandWithSessionEntries")
    }

    print("StructuredMarkdownAndQATests: \(passed) assertions passed, \(failed) failed.")
    if failed > 0 { exit(1) }
}

@main
struct StructuredTestRunner {
    static func main() async {
        await runAllTests()
    }
}
"""#

try driverSource.write(to: driverPath, atomically: true, encoding: .utf8)

let sourceFiles = [
    "Sources/ScriptTracker/Engine/PronunciationDictionary.swift",
    "Sources/ScriptTracker/Engine/PronunciationAndNormalizerEnhancements.swift",
    "Sources/ScriptTracker/Models/StructuredMarkdownModels.swift",
    "Sources/ScriptTracker/Engine/StructuredMarkdownImporter.swift",
    "Sources/ScriptTracker/Engine/StructuredQADeckParser.swift",
    "Sources/ScriptTracker/System/KnowledgeFileSecurityGuard.swift",
    "Sources/ScriptTracker/State/SessionKnowledgeStore.swift"
].map { root.appendingPathComponent($0).path }

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = ["-swift-version", "5", "-parse-as-library", "-o", binaryPath.path] + sourceFiles + [driverPath.path]
try compile.run()
compile.waitUntilExit()
guard compile.terminationStatus == 0 else {
    fputs("Compilation failed with exit code \(compile.terminationStatus)\n", stderr)
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binaryPath
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
