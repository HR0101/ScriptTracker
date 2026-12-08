import Foundation
import Testing
@testable import ScriptTracker

// MARK: - Mock Speech Stream Harness (VirtualClock + Chunk Stream)

final class VirtualClock: @unchecked Sendable {
    private(set) var now: TimeInterval

    init(startAt: TimeInterval = 0) {
        self.now = startAt
    }

    func advance(by seconds: TimeInterval) {
        precondition(seconds >= 0, "VirtualClock cannot move backwards")
        now += seconds
    }

    func set(to timestamp: TimeInterval) {
        precondition(timestamp >= now, "VirtualClock timestamps must be monotonic")
        now = timestamp
    }
}

enum TranscriptPhase: String, Equatable, Sendable {
    case partial
    case revision
    case final

    var isFinal: Bool { self == .final }
}

struct MockTranscriptChunk: Equatable, Sendable {
    let utteranceID: String
    let phase: TranscriptPhase
    let text: String
    let timestamp: TimeInterval

    init(utteranceID: String = "u1", phase: TranscriptPhase, text: String, timestamp: TimeInterval) {
        self.utteranceID = utteranceID
        self.phase = phase
        self.text = text
        self.timestamp = timestamp
    }
}

struct StreamSnapshot: Equatable, Sendable {
    let stepIndex: Int
    let phase: TranscriptPhase
    let timestamp: TimeInterval
    let tokenIndex: Int
    let sentenceIndex: Int
    let newlyCheckedCueIDs: [UUID]
    let focusedCueIndex: Int
    let elapsedMs: Double
}

final class MockSpeechStreamHarness {
    let clock: VirtualClock
    let aligner: ScriptAligner?
    let cueEngine: InterviewCueEngine?
    private var queue: [MockTranscriptChunk] = []
    private(set) var snapshots: [StreamSnapshot] = []

    init(aligner: ScriptAligner? = nil, cueEngine: InterviewCueEngine? = nil, clock: VirtualClock = VirtualClock()) {
        self.aligner = aligner
        self.cueEngine = cueEngine
        self.clock = clock
    }

    @discardableResult
    func enqueue(_ chunks: [MockTranscriptChunk]) -> Self {
        queue.append(contentsOf: chunks)
        return self
    }

    @discardableResult
    func emitNext() -> StreamSnapshot? {
        guard !queue.isEmpty else { return nil }
        let chunk = queue.removeFirst()
        if chunk.timestamp > clock.now { clock.set(to: chunk.timestamp) }

        let start = CFAbsoluteTimeGetCurrent()
        if let aligner {
            _ = aligner.update(recognizedText: chunk.text, isFinal: chunk.phase.isFinal, at: clock.now)
        }
        let checkedIDs = cueEngine?.ingest(transcript: chunk.text, isFinal: chunk.phase.isFinal, at: clock.now) ?? []
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        let snap = StreamSnapshot(
            stepIndex: snapshots.count,
            phase: chunk.phase,
            timestamp: clock.now,
            tokenIndex: aligner?.currentTokenIndex ?? 0,
            sentenceIndex: aligner?.currentSentenceIndex ?? 0,
            newlyCheckedCueIDs: checkedIDs,
            focusedCueIndex: cueEngine?.focusedItemIndex ?? 0,
            elapsedMs: elapsedMs
        )
        snapshots.append(snap)
        return snap
    }

    @discardableResult
    func runAll() -> [StreamSnapshot] {
        var emitted: [StreamSnapshot] = []
        while let snap = emitNext() { emitted.append(snap) }
        return emitted
    }

    var allCheckedCueIDs: [UUID] { snapshots.flatMap(\.newlyCheckedCueIDs) }
}

private func parseJP(_ raw: String) -> ParsedScript {
    ScriptParser.parse(raw, language: .japanese)
}

@Suite("ScriptAligner & InterviewCueEngine Edge Case Tests (20 Cases)")
struct ScriptAlignerEdgeCaseTests {

    @Test("TC01: 空原稿・極短原稿と空ストリーム")
    func tc01_emptyAndUltraShort() {
        let aligner = ScriptAligner(script: .empty)
        let cue = InterviewCueEngine(decks: InterviewCueParser.parseDecks(from: ""))
        let harness = MockSpeechStreamHarness(aligner: aligner, cueEngine: cue)
        harness.enqueue([
            .init(phase: .partial, text: "", timestamp: 0.1),
            .init(phase: .revision, text: "   ", timestamp: 0.2),
            .init(phase: .final, text: "テスト", timestamp: 0.3),
        ])
        let snaps = harness.runAll()
        #expect(snaps.count == 3)
        #expect(aligner.currentSentenceIndex == 0)
        #expect(aligner.currentTokenIndex == 0)
        #expect(cue.activeDeck == nil)
        #expect(cue.undoLastManualOrAutoCheckout(at: 0.4) == false)
    }

    @Test("TC02: フィラー・記号のみ連続入力で現在位置不動")
    func tc02_fillersOnlyHoldPosition() {
        let aligner = ScriptAligner(script: parseJP("本日は発表します。\n開発背景を説明します。\n設計の詳細を述べます。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([.init(phase: .final, text: "開発背景を説明します", timestamp: 1.0)])
        _ = harness.runAll()
        let anchorS = aligner.currentSentenceIndex
        let anchorT = aligner.currentTokenIndex

        harness.enqueue([
            .init(phase: .partial, text: "えーと", timestamp: 1.5),
            .init(phase: .revision, text: "あのー、まあ...", timestamp: 1.8),
            .init(phase: .final, text: "！？。、…", timestamp: 2.1),
            .init(phase: .final, text: "えっと、そのー", timestamp: 2.5),
        ])
        for snap in harness.runAll() {
            #expect(snap.sentenceIndex == anchorS)
            #expect(snap.tokenIndex == anchorT)
        }
    }

    @Test("TC03: 漢字・英字・絵文字混在の境界整合")
    func tc03_mixedUnicodeBoundaries() {
        let aligner = ScriptAligner(script: parseJP("🚀SwiftUIとCombineで構築しました。\nREST APIとGraphQLを統合しました。\nCI/CDと自動テストを導入しました。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "SwiftUIとCombineで構築しました", timestamp: 1.0),
            .init(phase: .final, text: "REST APIとGraphQLを統合しました", timestamp: 2.0),
            .init(phase: .final, text: "CI CDと自動テストを導入しました", timestamp: 3.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 2)
    }

    @Test("TC04: 軽微な言い直しでの微小逆戻り抑止")
    func tc04_minorSelfCorrection() {
        let aligner = ScriptAligner(script: parseJP("背景を説明します。\nシステム構成を解説します。\n障害対応の強化を述べます。\n最後に成果をまとめます。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "背景を説明します", timestamp: 1.0),
            .init(phase: .final, text: "システム構成を解説します", timestamp: 2.0),
            .init(phase: .final, text: "障害対応の強化を述べます", timestamp: 3.0),
        ])
        _ = harness.runAll()
        let before = aligner.currentSentenceIndex
        harness.enqueue([
            .init(phase: .partial, text: "えっと障害対応、いや成果を", timestamp: 3.5),
            .init(phase: .final, text: "最後に成果をまとめます", timestamp: 4.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex >= before)
        #expect(aligner.currentSentenceIndex == 3)
    }

    @Test("TC05: ASR中間結果の末尾フリッカー")
    func tc05_partialRevisionFlicker() {
        let aligner = ScriptAligner(script: parseJP("設計レビューを共有します。\n描画遅延が課題でした。\n非同期キャッシュを導入しました。\nフレームレートが安定しました。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "設計レビューを共有します", timestamp: 1.0),
            .init(phase: .partial, text: "描画遅延が", timestamp: 1.3),
            .init(phase: .revision, text: "描画", timestamp: 1.5),
            .init(phase: .final, text: "描画遅延が課題でした", timestamp: 1.8),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 1)
    }

    @Test("TC06: 段落単位の大逆戻り復帰")
    func tc06_paragraphRestartRecovery() {
        let aligner = ScriptAligner(script: parseJP("""
        第一段落として自己紹介と経歴をお話しします。
        大学では分散システムと機械学習を専攻しました。
        第二段落ではインターンシップでの開発経験を述べます。
        第三段落では入社後に挑戦したい領域を説明します。
        """))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "第一段落として自己紹介と経歴をお話しします", timestamp: 1.0),
            .init(phase: .final, text: "第二段落ではインターンシップでの開発経験を述べます", timestamp: 2.0),
            .init(phase: .final, text: "第三段落では入社後に挑戦したい領域を説明します", timestamp: 3.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex >= 2)

        harness.enqueue([
            .init(phase: .final, text: "第一段落として自己紹介と経歴をお話しします", timestamp: 5.0),
            .init(phase: .final, text: "大学では分散システムと機械学習を専攻しました", timestamp: 6.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex <= 1)
    }

    @Test("TC07: 同一中間テキスト連続コールバックの冪等性")
    func tc07_repeatedIdenticalPartial() {
        let aligner = ScriptAligner(script: parseJP("開発体制の概要です。\n二チーム構成で進めています。\n毎週振り返りを実施しています。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        for i in 1...6 {
            harness.enqueue([.init(phase: .partial, text: "二チーム構成で", timestamp: Double(i) * 0.2)])
        }
        let snaps = harness.runAll()
        let firstS = snaps[0].sentenceIndex
        for s in snaps.dropFirst() { #expect(s.sentenceIndex == firstS) }
    }

    @Test("TC08: デッドゾーン（+110文字超）スキップ復帰")
    func tc08_deadZoneSkipRecovery() {
        let aligner = ScriptAligner(script: parseJP("""
        冒頭のご挨拶として本日は参加いただきありがとうございます。
        ここから中間セクションの詳細背景を順番に補足説明しますので少々長くなりますがご容赦ください。
        さらに過去三年間の運用統計データと移行計画の細かい経緯についても補足事項として記載しています。
        加えて関係各部署との調整履歴や外部ベンダーとの契約条件の比較検討内容もここに含まれています。
        ここから本題である次世代アーキテクチャの革新的な設計方針について具体的にご提案いたします。
        """))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "冒頭のご挨拶として本日は参加いただきありがとうございます", timestamp: 1.0),
            .init(phase: .final, text: "ここから本題である次世代アーキテクチャの革新的な設計方針について具体的にご提案いたします", timestamp: 3.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 4)
    }

    @Test("TC09: 重複定型句でのユニーク性拮抗解除")
    func tc09_duplicateBoilerplateTieBreak() {
        let aligner = ScriptAligner(script: parseJP("""
        一つ目の取り組みについて説明します。
        その結果として大きな成果を得ることができました。
        具体的にはテストカバレッジを大幅に引き上げました。
        二つ目の取り組みについて説明します。
        その結果として大きな成果を得ることができました。
        具体的にはデプロイ時間を半分に短縮しました。
        """))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "一つ目の取り組みについて説明します", timestamp: 1.0),
            .init(phase: .final, text: "具体的にはテストカバレッジを大幅に引き上げました", timestamp: 2.0),
            .init(phase: .final, text: "二つ目の取り組みについて説明します", timestamp: 3.0),
            .init(phase: .final, text: "その結果として大きな成果を得ることができました", timestamp: 4.0),
            .init(phase: .final, text: "具体的にはデプロイ時間を半分に短縮しました", timestamp: 5.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 5)
    }

    @Test("TC10: 1イベントで長文が一括確定到着")
    func tc10_bulkFinalArrival() {
        let aligner = ScriptAligner(script: parseJP("課題認識を共有します。\nバッチ処理が深夜に集中していました。\nイベント駆動へ段階移行しました。\n運用コストを削減できました。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "課題認識を共有しますバッチ処理が深夜に集中していましたイベント駆動へ段階移行しました", timestamp: 2.0),
            .init(phase: .final, text: "運用コストを削減できました", timestamp: 4.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 3)
    }

    @Test("TC11: 同音異義語トラップ（要点キーワード偽陽性0件）")
    func tc11_homophoneTrapZeroFalsePositive() {
        let decks = InterviewCueParser.parseDecks(from: """
        ## 技術面接
        - [A] システム構成の最適化
        - [R] 要件定義と障害復旧
        """)
        let cue = InterviewCueEngine(decks: decks)
        let harness = MockSpeechStreamHarness(cueEngine: cue)
        harness.enqueue([
            .init(phase: .final, text: "厚生労働省の広報資料と実写映画の用件を確認しました", timestamp: 1.0),
        ])
        _ = harness.runAll()
        #expect(harness.allCheckedCueIDs.isEmpty)
    }

    @Test("TC12: ノイズ・雑談大量混入下での位置維持と本題復帰")
    func tc12_noiseHoldAndRecovery() {
        let aligner = ScriptAligner(script: parseJP("自己紹介を行います。\n分散データベースの研究について話します。\n長期インターンの経験を共有します。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "自己紹介を行います", timestamp: 1.0),
            .init(phase: .final, text: "あー今日は雨ですねマイク聞こえていますでしょうか", timestamp: 2.0),
            .init(phase: .final, text: "はい大丈夫ですありがとうございますでは始めます", timestamp: 3.0),
            .init(phase: .final, text: "分散データベースの研究について話します", timestamp: 4.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 1)
    }

    @Test("TC13: 専門用語最長一致＆フィラー境界破壊防止")
    func tc13_dictionaryLongestMatchAndFillerBoundary() {
        let expanded = PronunciationDictionary.expandTechnicalTerms("SwiftUIとAPI")
        #expect(expanded.contains("すうぃふとゆーあい"))
        #expect(expanded.contains("えーぴーあい"))

        let cleaned = PronunciationDictionary.removeFillers("えーと、可能性をあのかいしゃで検証しました")
        #expect(cleaned.contains("可能性"))
        #expect(!cleaned.contains("えーと"))
    }

    @Test("TC14: 数値・単位表記揺れ＆桁違い防御")
    func tc14_numericUnitStrictBoundary() {
        let decks = InterviewCueParser.parseDecks(from: """
        ## 定量成果
        - [#] 30%|30パーセント
        - [#] 2倍|2ばい
        """)
        let cue = InterviewCueEngine(decks: decks)
        let harness = MockSpeechStreamHarness(cueEngine: cue)
        harness.enqueue([
            .init(phase: .final, text: "3%や300%や130%ではなく30分で2番目の案でした", timestamp: 1.0),
        ])
        _ = harness.runAll()
        #expect(harness.allCheckedCueIDs.isEmpty)

        harness.enqueue([
            .init(phase: .final, text: "応答時間をさんじゅっぱーせんと短縮しました", timestamp: 2.0),
            .init(phase: .final, text: "スループットを2倍に向上しました", timestamp: 3.0),
        ])
        _ = harness.runAll()
        #expect(cue.activeDeck?.checkedOutCount == 2)
    }

    @Test("TC15: 語順入れ替え＆必須数値欠落ガード")
    func tc15_wordOrderIndependentWithRequiredMetric() {
        let decks = InterviewCueParser.parseDecks(from: """
        ## STAR
        - [R] 応答速度を30%改善
        """)
        let cue = InterviewCueEngine(decks: decks)
        let harness = MockSpeechStreamHarness(cueEngine: cue)

        // 数値「30%」が欠落しているため未チェックのまま
        harness.enqueue([.init(phase: .final, text: "応答速度を大幅に改善しました", timestamp: 1.0)])
        _ = harness.runAll()
        #expect(cue.activeDeck?.checkedOutCount == 0)

        // 語順が入れ替わっても「30%」があればチェックアウト確定
        harness.enqueue([.init(phase: .final, text: "30%ほど応答速度を改善できました", timestamp: 2.0)])
        _ = harness.runAll()
        #expect(cue.activeDeck?.checkedOutCount == 1)
    }

    @Test("TC16: 中間結果の一瞬誤一致でのラッチ防止とロールバック")
    func tc16_partialBlipNoLatchRollback() {
        let decks = InterviewCueParser.parseDecks(from: """
        ## 技術
        - [A] キャッシュ層を内製
        """)
        let cue = InterviewCueEngine(decks: decks)
        let harness = MockSpeechStreamHarness(cueEngine: cue)

        // 1フレームだけの partial では tentative に留まり確定しない
        harness.enqueue([.init(phase: .partial, text: "キャッシュ層を内製", timestamp: 1.0)])
        _ = harness.runAll()
        #expect(cue.activeDeck?.items[0].isTentative == true)
        #expect(cue.activeDeck?.items[0].isCheckedOut == false)

        // revision で別語に書き換わったら tentative もロールバック
        harness.enqueue([.init(phase: .revision, text: "別チームの担当領域でした", timestamp: 1.3)])
        _ = harness.runAll()
        #expect(cue.activeDeck?.items[0].isTentative == false)
        #expect(cue.activeDeck?.items[0].isCheckedOut == false)

        // final で確定
        harness.enqueue([.init(phase: .final, text: "キャッシュ層を内製しました", timestamp: 2.0)])
        _ = harness.runAll()
        #expect(cue.activeDeck?.items[0].isCheckedOut == true)
    }

    @Test("TC17: 10,000文字超の長文スクロール＆処理時間上限")
    func tc17_longScriptThroughput() {
        let topics = ["音声認識基盤", "画面共有制御", "数式組版エンジン", "分散キャッシュ層", "自動テスト基盤", "メモリ最適化処理"]
        let suffixes = ["を確認します", "を検証します", "を最適化します", "を構築します", "を評価します", "を統合します"]
        let lines = (1...210).map { i in
            let topic = topics[i % topics.count]
            let suffix = suffixes[(i / 6 + i) % suffixes.count]
            return "第\(i)章では\(topic)における固有設計と評価指標および詳細手順ナンバー\(i * 17)番の\(topic)\(suffix)。"
        }
        let raw = lines.joined(separator: "\n")
        #expect(raw.count > 10_000)

        let aligner = ScriptAligner(script: parseJP(raw))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        let start = CFAbsoluteTimeGetCurrent()
        for step in stride(from: 1, through: 210, by: 6) {
            harness.enqueue([.init(phase: .final, text: lines[step - 1], timestamp: Double(step))])
        }
        _ = harness.runAll()
        let totalSeconds = CFAbsoluteTimeGetCurrent() - start

        #expect(aligner.currentSentenceIndex > 100)
        #expect(totalSeconds < 3.0)
    }

    @Test("TC18: 原稿末尾到達後の余剰発話クランプ")
    func tc18_trailingAdlibClampedAtEnd() {
        let aligner = ScriptAligner(script: parseJP("最初の導入です。\n本題の説明です。\n以上で発表を終わります。"))
        let harness = MockSpeechStreamHarness(aligner: aligner)
        harness.enqueue([
            .init(phase: .final, text: "最初の導入です", timestamp: 1.0),
            .init(phase: .final, text: "本題の説明です", timestamp: 2.0),
            .init(phase: .final, text: "以上で発表を終わります", timestamp: 3.0),
            .init(phase: .final, text: "ご質問はありますでしょうか", timestamp: 4.0),
            .init(phase: .final, text: "ありがとうございました", timestamp: 5.0),
        ])
        _ = harness.runAll()
        #expect(aligner.currentSentenceIndex == 2)
    }

    @Test("TC19: 手動介入クールダウン中のスナップバック防止")
    func tc19_manualOverrideCooldownPreventsSnapback() {
        let aligner = ScriptAligner(script: parseJP("一文目の内容です。\n二文目の内容です。\n三文目の内容です。"))
        _ = aligner.jumpTo(sentenceIndex: 2)
        aligner.registerManualOverride(until: 5.0)

        // クールダウン中（t=3.5）に遅延到着した一文目がスナップバックを起こさない
        _ = aligner.update(recognizedText: "一文目の内容です", isFinal: true, at: 3.5)
        #expect(aligner.currentSentenceIndex == 2)
    }

    @Test("TC20: 要点キューの手動トグル・Undo・デッキ切替・リセット")
    func tc20_cueManualToggleUndoDeckSwitchAndReset() {
        let cue = InterviewCueEngine(decks: InterviewCueParser.sampleDecks)
        #expect(cue.decks.count >= 3)

        cue.moveFocus(by: -10, at: 1.0)
        #expect(cue.focusedItemIndex == 0)
        cue.toggleFocusedItem(at: 1.2)
        #expect(cue.activeDeck?.items[0].isCheckedOut == true)

        #expect(cue.undoLastManualOrAutoCheckout(at: 1.5) == true)
        #expect(cue.activeDeck?.items[0].isCheckedOut == false)

        cue.nextDeck()
        #expect(cue.activeDeckIndex == 1)
        cue.previousDeck()
        #expect(cue.activeDeckIndex == 0)

        cue.toggleFocusedItem(at: 2.0)
        cue.resetActiveDeck()
        #expect(cue.activeDeck?.checkedOutCount == 0)
    }
}
