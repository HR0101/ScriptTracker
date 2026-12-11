import Foundation
import XCTest
@testable import ScriptTracker

final class StructuredMarkdownAndQATests: XCTestCase {

    // MARK: - 1. StructuredMarkdownImporter Tests

    /// 1. YAML `目安時間: 8分` の抽出と `## 原稿` のみの厳密抽出（`## 添削` や `## 式の解説` が混入しないこと）
    func testParseScriptExtractsYAMLDurationAndStrictScriptSectionOnly() {
        let markdown = """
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

        let result = StructuredMarkdownImporter.parseScript(
            markdown,
            fallbackTitle: "フォールバックタイトル"
        )

        XCTAssertTrue(result.wasStructuredExtraction)
        XCTAssertEqual(result.targetMinutes, 8.0)
        XCTAssertEqual(result.title, "合成テスト発表")
        XCTAssertTrue(result.spokenMarkdown.contains("本日は標本化定理の基礎について説明します．"))
        XCTAssertTrue(result.spokenMarkdown.contains("帯域制限された信号は標本化周波数で復元できます．"))
        XCTAssertFalse(result.spokenMarkdown.contains("ここは解説メモであり"))
        XCTAssertFalse(result.spokenMarkdown.contains("語尾をもう少し簡潔にする"))
    }

    /// 2. 構造化見出しがない通常Markdownのフォールバック（`wasStructuredExtraction == false`）
    func testParseScriptFallbackForPlainMarkdownWithoutStructuredHeadings() {
        let plainMarkdown = """
        # 通常ドキュメント

        特別なセクション見出しを持たない一般的なMarkdown本文です．
        そのまま原稿としてフォールバック読み込みされることを確認します．
        """

        let result = StructuredMarkdownImporter.parseScript(
            plainMarkdown,
            fallbackTitle: "通常フォールバック"
        )

        XCTAssertFalse(result.wasStructuredExtraction)
        XCTAssertTrue(result.spokenMarkdown.contains("特別なセクション見出しを持たない一般的なMarkdown本文です．"))
        XCTAssertTrue(result.spokenMarkdown.contains("そのまま原稿としてフォールバック読み込みされることを確認します．"))
    }

    /// 3. `### 導入（0:00-0:30）` / `### 本論 (0:30-3:00)` の `SectionTimeBudget` 抽出
    func testParseScriptExtractsSectionTimeBudgetsWithFullWidthAndHalfWidthParens() {
        let markdown = """
        ---
        目安時間: 5分
        ---

        ## 原稿
        ### 導入（0:00-0:30）
        導入のテキストです．

        ### 本論 (0:30-3:00)
        本論のテキストです．

        ### まとめ（3:00-5:00）
        まとめのテキストです．
        """

        let result = StructuredMarkdownImporter.parseScript(
            markdown,
            fallbackTitle: "時間配分テスト"
        )

        XCTAssertEqual(result.sectionBudgets.count, 3)

        let intro = result.sectionBudgets[0]
        XCTAssertEqual(intro.sectionTitle, "導入")
        XCTAssertEqual(intro.startSeconds, 0)
        XCTAssertEqual(intro.endSeconds, 30)

        let body = result.sectionBudgets[1]
        XCTAssertEqual(body.sectionTitle, "本論")
        XCTAssertEqual(body.startSeconds, 30)
        XCTAssertEqual(body.endSeconds, 180)

        let summary = result.sectionBudgets[2]
        XCTAssertEqual(summary.sectionTitle, "まとめ")
        XCTAssertEqual(summary.startSeconds, 180)
        XCTAssertEqual(summary.endSeconds, 300)
    }

    /// 4. `## 時間調整用のメモ`（巻きたい・余った・聞かれたら）抽出
    func testParseScriptExtractsTimeAdjustmentNotes() {
        let markdown = """
        ## 原稿
        ### 本論 (0:00-4:00)
        メインの説明を行います．

        ## 時間調整用のメモ
        - 巻きたい: 途中の数値例を省略して結論へ進む
        - 余った: 雑音電力の物理的な意味を補足する
        - 聞かれたら: 補間フィルタの理想特性について回答する
        """

        let result = StructuredMarkdownImporter.parseScript(
            markdown,
            fallbackTitle: "時間調整メモテスト"
        )

        XCTAssertTrue(result.pacingHints.speedUpHints.contains { $0.contains("途中の数値例を省略") })
        XCTAssertTrue(result.pacingHints.slowDownHints.contains { $0.contains("雑音電力の物理的な意味") })
        XCTAssertTrue(result.pacingHints.bonusQAHints.contains { $0.contains("補間フィルタの理想特性") })
    }

    /// 5. `## 記号の一覧` テーブルで `$|x|$` のパイプ衝突を起こさず `PronunciationEntry` を抽出
    func testParseScriptExtractsSymbolTableWithoutPipeCollisionInMath() {
        let markdown = """
        ## 原稿
        ### 本論 (0:00-2:00)
        信号の振幅 $|x|$ と電力密度 $S_n(f)$ を用います．

        ## 記号の一覧
        | 記号 | 読み方 | 意味 |
        | --- | --- | --- |
        | $|x|$ | エックスの絶対値 | 信号の振幅 |
        | $S_n(f)$ | エスエヌエフ | 雑音電力スペクトル密度 |
        | $\\|y\\|$ | ワイのノルム | ベクトル長 |
        """

        let result = StructuredMarkdownImporter.parseScript(
            markdown,
            fallbackTitle: "記号テーブルテスト"
        )

        XCTAssertEqual(result.glossaryEntries.count, 3)

        let absEntry = result.glossaryEntries.first { $0.surface.contains("|x|") }
        XCTAssertNotNil(absEntry)
        XCTAssertEqual(absEntry?.reading, "エックスの絶対値")

        let psdEntry = result.glossaryEntries.first { $0.surface.contains("S_n(f)") }
        XCTAssertNotNil(psdEntry)
        XCTAssertEqual(psdEntry?.reading, "エスエヌエフ")

        let normEntry = result.glossaryEntries.first { $0.surface.contains("y") }
        XCTAssertNotNil(normEntry)
        XCTAssertEqual(normEntry?.reading, "ワイのノルム")
    }

    /// 6. `図6.18をご覧ください` への `[図6.18 / 一呼吸]` 自動付与と重複付与防止
    func testParseScriptAutoInsertsFigureBreathingCueWithoutDuplication() {
        let markdown = """
        ## 原稿
        ### 本論 (0:00-2:00)
        まず図6.18をご覧ください．波形が周期的に繰り返されています．
        次に[図6.19 / 一呼吸]図6.19をご覧ください．こちらは帯域制限後の波形です．
        """

        let result = StructuredMarkdownImporter.parseScript(
            markdown,
            fallbackTitle: "図参照キューテスト"
        )

        XCTAssertTrue(result.spokenMarkdown.contains("[図6.18 / 一呼吸]"))
        let fig19CueCount = result.spokenMarkdown.components(separatedBy: "[図6.19 / 一呼吸]").count - 1
        XCTAssertEqual(fig19CueCount, 1, "既存の [図6.19 / 一呼吸] に対して重複付与されないこと")
    }

    // MARK: - 2. StructuredQADeckParser Tests

    /// 7. `**S1** ★〔送られた質問〕〔キーワード: ...〕` + 口頭15秒/30秒 + 追い質問 + 見る所 + 関連 の完全解析
    func testParseQADeckFullStructuredCardWithShortLongFollowUpReferenceAndRelated() {
        let qaMarkdown = """
        ### カテゴリA：基礎概念

        **S1** ★〔送られた質問〕〔キーワード: 標本化, 折り返し雑音, エイリアシング〕
        質問: 標本化周波数が不足すると何が起きますか？
        - 口頭で（約15秒）: 元の周波数成分が重なり合い，折り返し雑音が発生して元の信号を復元できなくなります．
        - 口頭で（約30秒）: 帯域幅Wに対して2W未満で標本化すると，周波数領域でスペクトルが重なります．その結果，低域フィルタを通しても高周波成分が低周波へ折り返されたまま残り，復元誤差が生じます．
        - 追い質問: 事前に帯域制限フィルタを入れる理由は？ → 折り返し成分を標本化前に除去するためです．
        - 見る所：5ページ 図6.21
        - 関連：G3, D8
        """

        let cards = StructuredQADeckParser.parseQADeck(qaMarkdown)

        XCTAssertEqual(cards.count, 1)
        let card = cards[0]
        XCTAssertEqual(card.code, "S1")
        XCTAssertEqual(card.category, .preSubmitted)
        XCTAssertTrue(card.isStarred)
        XCTAssertTrue(card.keywords.contains("標本化"))
        XCTAssertTrue(card.keywords.contains("折り返し雑音"))
        XCTAssertTrue(card.keywords.contains("エイリアシング"))
        XCTAssertTrue(card.shortOralAnswer.contains("折り返し雑音が発生"))
        XCTAssertTrue(card.detailedOralAnswer?.contains("帯域幅Wに対して2W未満") ?? false)
        XCTAssertTrue(card.followUpPrompt?.contains("事前に帯域制限フィルタ") ?? false)
        XCTAssertEqual(card.referenceLocation, "5ページ 図6.21")
        XCTAssertEqual(card.pageNumber, 5)
        XCTAssertEqual(card.relatedCodes, ["G3", "D8"])
    }

    /// 8. 番号付き形式（`1. ...` / `### Q1`）のフォールバック解析
    func testParseQADeckFallbackForNumberedAndHeadingFormats() {
        let numberedMarkdown = """
        1. 量子化誤差とは何ですか？
        回答: 連続値を離散レベルへ丸める際に生じる誤差です．

        2. 信号対雑音比を改善する方法は？
        回答: 量子化ビット数を増やすことで改善できます．
        """

        let headingMarkdown = """
        ### Q1 白色雑音の定義は？
        すべての周波数帯域にわたって電力スペクトル密度が一定の雑音です．

        ### Q2 整合フィルタの役割は？
        受信時点での出力信号対雑音比を最大化することです．
        """

        let numberedCards = StructuredQADeckParser.parseQADeck(numberedMarkdown)
        XCTAssertEqual(numberedCards.count, 2)
        XCTAssertTrue(numberedCards[0].question.contains("量子化誤差"))
        XCTAssertTrue(numberedCards[0].shortOralAnswer.contains("離散レベル"))

        let headingCards = StructuredQADeckParser.parseQADeck(headingMarkdown)
        XCTAssertEqual(headingCards.count, 2)
        XCTAssertEqual(headingCards[0].code, "Q1")
        XCTAssertTrue(headingCards[0].question.contains("白色雑音の定義"))
        XCTAssertTrue(headingCards[1].shortOralAnswer.contains("最大化"))
    }

    /// 9. `parseListenerQuestions` で `> [!warning]` 重複質問に `isDuplicateWarning = true` が付くこと
    func testParseListenerQuestionsFlagsWarningCalloutAsDuplicate() {
        let listenerMarkdown = """
        ## 聴講メモからの質問案

        ### L1 フィルタ次数のトレードオフ
        質問: フィルタ次数を上げると遅延はどう変化しますか？

        > [!warning] 重複注意
        > ### L2 折り返し雑音の発生条件
        > 質問: 標本化周波数が低いと何が起きますか？（S1と重複）
        """

        let items = StructuredQADeckParser.parseListenerQuestions(listenerMarkdown)

        XCTAssertEqual(items.count, 2)
        let uniqueItem = items.first { $0.code == "L1" }
        let duplicateItem = items.first { $0.code == "L2" }

        XCTAssertNotNil(uniqueItem)
        XCTAssertFalse(uniqueItem?.isDuplicateWarning ?? true)

        XCTAssertNotNil(duplicateItem)
        XCTAssertTrue(duplicateItem?.isDuplicateWarning ?? false)
    }

    /// 10. `search` で論理ID（`図6.21`, `6.66`）とコード（`S1`）が最上位にヒットし，`hideDuplicates: true` で重複が隠れること
    func testQASearchPrioritizesLogicalIDAndCodeAndHidesDuplicates() {
        let deckMarkdown = """
        **S1** 〔キーワード: 標本化, 図6.21〕
        質問: 標本化スペクトルの重なりについて
        - 口頭で（約15秒）: 図6.21のとおり重なりが生じます．
        - 見る所：5ページ 図6.21

        **D8** 〔キーワード: 電力計算, 6.66〕
        質問: 式6.66の導出手順は？
        - 口頭で（約15秒）: 式6.66は期待値の線形性から導けます．
        - 見る所：8ページ 式6.66

        > [!warning] 重複
        > **L2** 〔キーワード: 標本化, 図6.21〕
        > 質問: 図6.21の重複質問です．
        > - 口頭で（約15秒）: S1と同じ内容です．
        > - 見る所：5ページ 図6.21
        """

        let cards = StructuredQADeckParser.parseQADeck(deckMarkdown)

        let byCode = StructuredQADeckParser.search(
            cards,
            query: "S1",
            hideDuplicates: true,
            categoryFilter: nil
        )
        XCTAssertEqual(byCode.first?.code, "S1")

        let byFigureID = StructuredQADeckParser.search(
            cards,
            query: "図6.21",
            hideDuplicates: true,
            categoryFilter: nil
        )
        XCTAssertEqual(byFigureID.first?.code, "S1")
        XCTAssertFalse(byFigureID.contains { $0.isDuplicateWarning })

        let byFigureIDIncludingDup = StructuredQADeckParser.search(
            cards,
            query: "図6.21",
            hideDuplicates: false,
            categoryFilter: nil
        )
        XCTAssertTrue(byFigureIDIncludingDup.contains { $0.code == "L2" })

        let byEquationID = StructuredQADeckParser.search(
            cards,
            query: "6.66",
            hideDuplicates: true,
            categoryFilter: nil
        )
        XCTAssertEqual(byEquationID.first?.code, "D8")
    }

    /// 11. `formatReferenceLocation` で `pageOffset = +1` / `-10`（1未満クランプ）が正しく機能すること
    func testFormatReferenceLocationAppliesPositiveOffsetAndClampsBelowOne() {
        let card = StructuredQACard(
            id: "ref-test",
            code: "S1",
            question: "テスト質問",
            shortOralAnswer: "テスト回答",
            fullAnswer: "テスト回答",
            referenceLocation: "5ページ 図6.21",
            figureRefs: ["図6.21"],
            pageNumber: 5
        )

        let plusOne = StructuredQADeckParser.formatReferenceLocation(card, pageOffset: 1)
        XCTAssertTrue(plusOne?.contains("p.6") ?? false)
        XCTAssertTrue(plusOne?.contains("+1p") ?? false)

        let clamped = StructuredQADeckParser.formatReferenceLocation(card, pageOffset: -10)
        XCTAssertTrue(clamped?.contains("p.1") ?? false)

        let zeroOffset = StructuredQADeckParser.formatReferenceLocation(card, pageOffset: 0)
        XCTAssertEqual(zeroOffset, "5ページ 図6.21")
    }

    /// 12. `suggestFromTranscript` がキーワード一致で最大3件を返し，無関係発話では空を返すこと
    func testSuggestFromTranscriptReturnsUpToThreeMatchesAndEmptyForUnrelatedSpeech() {
        let deckMarkdown = """
        **S1** 〔キーワード: 標本化, 折り返し雑音〕
        質問: 標本化周波数の条件は？
        - 口頭で（約15秒）: 2倍以上が必要です．

        **S2** 〔キーワード: 標本化, 復元フィルタ〕
        質問: 標本化後の復元方法は？
        - 口頭で（約15秒）: 低域通過フィルタを使います．

        **S3** 〔キーワード: 標本化, インパルス列〕
        質問: 理想標本化のモデルは？
        - 口頭で（約15秒）: インパルス列との積で表します．

        **S4** 〔キーワード: 標本化, 帯域制限〕
        質問: 標本化前の帯域制限は？
        - 口頭で（約15秒）: 折り返し防止のため必須です．
        """

        let cards = StructuredQADeckParser.parseQADeck(deckMarkdown)

        let matched = StructuredQADeckParser.suggestFromTranscript(
            cards,
            recentTranscript: "さきほどの標本化と折り返し雑音の関係について教えてください",
            limit: 3
        )
        XCTAssertEqual(matched.count, 3)
        XCTAssertEqual(matched.first?.code, "S1")

        let unrelated = StructuredQADeckParser.suggestFromTranscript(
            cards,
            recentTranscript: "明日の天気と昼食の予定について話しています",
            limit: 3
        )
        XCTAssertTrue(unrelated.isEmpty)
    }

    // MARK: - 3. KnowledgeFileSecurityGuard Tests

    /// 13a. バックアップファイルや一時ファイル名を確実に拒否すること
    func testSecurityGuardRejectsBackupAndTemporaryFilenames() {
        XCTAssertTrue(KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename("script.md.bak_20261204"))
        XCTAssertTrue(KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename("notes.md~"))
        XCTAssertTrue(KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename(".draft.md.swp"))
        XCTAssertTrue(KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename("~$presentation.md"))
        XCTAssertFalse(KnowledgeFileSecurityGuard.isBackupOrTemporaryFilename("seminar_script.md"))
    }

    /// 13b. 許可外拡張子（`.pdf`, `.tex`, `.ai`）および2MB超ファイルを確実に拒否すること
    func testSecurityGuardRejectsDisallowedExtensionsAndOversizedFiles() {
        let disallowedURLs = [
            URL(fileURLWithPath: "/tmp/synthetic_backup.md.bak_20261204"),
            URL(fileURLWithPath: "/tmp/synthetic_slides.pdf"),
            URL(fileURLWithPath: "/tmp/synthetic_paper.tex"),
            URL(fileURLWithPath: "/tmp/synthetic_figure.ai")
        ]

        for url in disallowedURLs {
            let verdict = KnowledgeFileSecurityGuard.validateForReadOnlyImport(url: url, fileSize: 1_024)
            XCTAssertFalse(verdict.isAllowed, "許可外のファイル \(url.lastPathComponent) は拒否されるべき")
        }

        let validURL = URL(fileURLWithPath: "/tmp/synthetic_valid.md")
        let overTwoMegabytes = (2 * 1024 * 1024) + 1
        let oversizedVerdict = KnowledgeFileSecurityGuard.validateForReadOnlyImport(
            url: validURL,
            fileSize: overTwoMegabytes
        )
        XCTAssertFalse(oversizedVerdict.isAllowed)

        let allowedVerdict = KnowledgeFileSecurityGuard.validateForReadOnlyImport(
            url: validURL,
            fileSize: 32_768
        )
        XCTAssertTrue(allowedVerdict.isAllowed)
    }

    /// 13c. NULバイトを含むバイナリ混入データを拒否し，正常なUTF-8テキストを許可すること
    func testSecurityGuardRejectsNulBytesAndAllowsValidUTF8Text() {
        let dataWithNul = Data([0x48, 0x65, 0x6C, 0x00, 0x6F])
        XCTAssertFalse(KnowledgeFileSecurityGuard.validateTextData(dataWithNul).isAllowed)

        let validData = Data("正常なMarkdownテキスト\n## 原稿\n本文です．".utf8)
        XCTAssertTrue(KnowledgeFileSecurityGuard.validateTextData(validData).isAllowed)
    }

    /// 13d. 外部ディスプレイ向けテキストサニタイズが学籍番号風ID・Slackメンションをマスクすること
    func testSecurityGuardSanitizesTextForExternalDisplay() {
        let raw = "担当 24A1234 および <@U01234567> のメモ"
        let sanitized = KnowledgeFileSecurityGuard.sanitizeForExternalDisplay(raw)

        XCTAssertFalse(sanitized.contains("24A1234"))
        XCTAssertFalse(sanitized.contains("<@U01234567>"))
        XCTAssertTrue(sanitized.contains("[REDACTED]"))
    }

    /// 14. `shouldWarnExternalDisplayExposure` がミラーリング時に警告を返し，単独画面で `nil` を返すこと
    func testShouldWarnExternalDisplayExposureForMirroringAndSingleScreen() {
        let mirroringWarning = KnowledgeFileSecurityGuard.shouldWarnExternalDisplayExposure(
            isMirroring: true,
            connectedScreenCount: 2,
            hasSensitiveQADeckLoaded: true
        )
        XCTAssertNotNil(mirroringWarning)
        XCTAssertFalse(mirroringWarning?.isEmpty ?? true)

        let singleScreenResult = KnowledgeFileSecurityGuard.shouldWarnExternalDisplayExposure(
            isMirroring: false,
            connectedScreenCount: 1,
            hasSensitiveQADeckLoaded: true
        )
        XCTAssertNil(singleScreenResult)
    }

    // MARK: - 4. SessionKnowledgeStore Tests

    /// 15. `SessionKnowledgeStore` の Read-Freeze 中は `applyStructuredDocument` が上書きをブロックすること
    @MainActor
    func testSessionKnowledgeStoreReadFreezeBlocksApplyStructuredDocument() {
        let store = SessionKnowledgeStore()

        let initialDoc = StructuredMarkdownImporter.parseScript(
            """
            ---
            目安時間: 5分
            ---
            ## 原稿
            ### 導入（0:00-1:00）
            初期の合成原稿です．
            """,
            fallbackTitle: "初期原稿"
        )
        let updatedDoc = StructuredMarkdownImporter.parseScript(
            """
            ---
            目安時間: 10分
            ---
            ## 原稿
            ### 導入（0:00-2:00）
            上書き試行の合成原稿です．
            """,
            fallbackTitle: "更新原稿"
        )

        store.applyStructuredDocument(initialDoc)
        store.setReadFrozen(true)
        store.applyStructuredDocument(updatedDoc)

        XCTAssertEqual(store.structuredDocument?.targetMinutes, 5.0)
        XCTAssertTrue(store.structuredDocument?.spokenMarkdown.contains("初期の合成原稿です．") ?? false)
        XCTAssertFalse(store.structuredDocument?.spokenMarkdown.contains("上書き試行の合成原稿です．") ?? true)

        store.setReadFrozen(false)
        store.applyStructuredDocument(updatedDoc)
        XCTAssertEqual(store.structuredDocument?.targetMinutes, 10.0)
        XCTAssertTrue(store.structuredDocument?.spokenMarkdown.contains("上書き試行の合成原稿です．") ?? false)
    }

    /// 16. `activePacingHint` が -30s以下で巻くヒント，+30s以上で余りヒント，±10sで `nil` を返すこと
    @MainActor
    func testSessionKnowledgeStoreActivePacingHintThresholds() {
        let store = SessionKnowledgeStore()
        let doc = StructuredMarkdownImporter.parseScript(
            """
            ## 原稿
            ### 本論 (0:00-3:00)
            本論の説明です．

            ## 時間調整用のメモ
            - 巻きたい: 数値例をスキップして要約へ移る
            - 余った: 背景の直感的イメージを補足する
            """,
            fallbackTitle: "ペースヒントテスト"
        )
        store.applyStructuredDocument(doc)

        let shortenHint = store.activePacingHint(paceDeltaSeconds: -30)
        XCTAssertNotNil(shortenHint)
        XCTAssertTrue(shortenHint?.isBehind ?? false)
        XCTAssertTrue(shortenHint?.hint.contains("数値例をスキップ") ?? false)

        let expandHint = store.activePacingHint(paceDeltaSeconds: 30)
        XCTAssertNotNil(expandHint)
        XCTAssertFalse(expandHint?.isBehind ?? true)
        XCTAssertTrue(expandHint?.hint.contains("背景の直感的イメージ") ?? false)

        XCTAssertNil(store.activePacingHint(paceDeltaSeconds: -10))
        XCTAssertNil(store.activePacingHint(paceDeltaSeconds: 0))
        XCTAssertNil(store.activePacingHint(paceDeltaSeconds: 10))
    }

    /// 16b. `loadQADeck`, `adjustPageOffset`, `sectionBudgetDelta`, `updatePassiveSuggestions` の連携検証
    @MainActor
    func testSessionKnowledgeStoreLoadQADeckPageOffsetAndPassiveSuggestions() {
        let store = SessionKnowledgeStore()
        let doc = StructuredMarkdownImporter.parseScript(
            """
            ## 原稿
            ### 導入（0:00-0:30）
            導入です．
            ### 本論（0:30-2:30）
            本論です．
            """,
            fallbackTitle: "連携テスト"
        )
        store.applyStructuredDocument(doc)

        let deckMarkdown = """
        **S1** 〔キーワード: 標本化, 折り返し雑音〕
        質問: 折り返し雑音の原因は？
        - 口頭で（約15秒）: 標本化周波数が不足しているためです．
        - 見る所：5ページ 図6.21
        """
        let loadedCount = store.loadQADeck(from: deckMarkdown, sourceName: "synthetic_qa.md")
        XCTAssertEqual(loadedCount, 1)

        store.adjustPageOffset(by: 2)
        XCTAssertEqual(store.pageOffset, 2)

        store.adjustPageOffset(by: 10)
        XCTAssertEqual(store.pageOffset, 5, "pageOffset は +5 にクランプされること")

        let sectionDelta = store.sectionBudgetDelta(for: "導入", elapsedTime: 45)
        XCTAssertEqual(sectionDelta?.remainingSeconds, -15)

        store.updatePassiveSuggestions(transcript: "折り返し雑音について質問します")
        XCTAssertEqual(store.passiveASRSuggestions.first?.code, "S1")
    }

    // MARK: - 5. PronunciationDictionary & SessionGlossaryMerger Tests

    /// 17a. `PronunciationDictionary.normalizeMathCharacters`（`U+2212 −` → `-`）とセッション辞書展開
    func testPronunciationDictionaryNormalizesMathMinusAndExpandsWithSessionEntries() {
        let rawMath = "x \u{2212} y = \u{2212}1"
        let normalized = PronunciationDictionary.normalizeMathCharacters(rawMath)
        XCTAssertEqual(normalized, "x - y = -1")

        let persistent = [PronunciationEntry(surface: "SNR", reading: "えすえぬあーる")]
        let session = [PronunciationEntry(surface: "SNR", reading: "しんごうたいざつおんひ")]

        let expanded = PronunciationDictionary.expandWithSessionEntries(
            "受信側の SNR と BPSK を比較します",
            persistentEntries: persistent,
            sessionEntries: session
        )
        XCTAssertTrue(expanded.contains("しんごうたいざつおんひ"))
        XCTAssertTrue(expanded.contains("ビーピーエスケー"))
    }

    /// 17b. `SessionGlossaryMerger.merge` がセッション側を優先し長い surface 順にソートすること
    func testSessionGlossaryMergerPrioritizesSessionAndSortsByLength() {
        let persistent = [
            PronunciationEntry(surface: "f", reading: "えふ"),
            PronunciationEntry(surface: "f_s", reading: "えふえす旧")
        ]
        let session = [
            PronunciationEntry(surface: "f_s", reading: "ひょうほんかしゅうはすう"),
            PronunciationEntry(surface: "   ", reading: "空は無視")
        ]

        let merged = SessionGlossaryMerger.merge(persistent: persistent, session: session)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].surface, "f_s")
        XCTAssertEqual(merged[0].reading, "ひょうほんかしゅうはすう")
        XCTAssertEqual(merged[1].surface, "f")
    }
}
