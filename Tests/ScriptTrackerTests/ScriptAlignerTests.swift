import Testing
@testable import ScriptTracker

@Suite("ScriptAligner & Japanese Normalization Tests")
struct ScriptAlignerTests {
    @Test("漢字とひらがなの読み正規化が一致すること")
    func japanesePhoneticNormalizationMatchesKanjiAndHiragana() {
        let kanji = TextNormalizer.toPhoneticHiragana("発表を行います。")
        let hiragana = TextNormalizer.toPhoneticHiragana("はっぴょうをおこないます")
        #expect(!kanji.isEmpty)
        #expect(kanji == hiragana)
    }

    @Test("日本語の見出し・段落・文・トークン分割が正しいこと")
    func parserSplitsJapaneseHeadingsAndSentences() {
        let raw = """
        # 導入
        皆さん、こんにちは。本日は新しいツールを紹介します。

        ## まとめ
        ご清聴ありがとうございました。
        """
        let parsed = ScriptParser.parse(raw, language: .japanese)
        #expect(parsed.title == "導入")
        #expect(parsed.sentences.count == 3)
        #expect(parsed.sentences[0].sectionTitle == "導入")
        #expect(parsed.sentences[2].sectionTitle == "まとめ")
        #expect(parsed.tokens.count > 5)
    }

    @Test("日本語の逐次音声認識で現在位置が前進すること")
    func alignerTracksJapaneseProgressiveSpeech() {
        let raw = """
        # 導入
        皆さん、こんにちは。
        本日はリアルタイムに原稿を追従するアプリをご紹介します。
        次に実際の動作デモをお見せします。
        最後に今後の展望をまとめて終わります。
        """
        let parsed = ScriptParser.parse(raw, language: .japanese)
        let aligner = ScriptAligner(script: parsed)

        let r1 = aligner.update(recognizedText: "みなさんこんにちは", isFinal: false)
        #expect(r1.sentenceIndex == 0)

        let r2 = aligner.update(recognizedText: "本日はリアルタイムに原稿を追従するアプリをご紹介します", isFinal: false)
        #expect(r2.sentenceIndex == 1)

        let r3 = aligner.update(recognizedText: "次に実際の動作デモをお見せします", isFinal: false)
        #expect(r3.sentenceIndex == 2)
    }

    @Test("途中の文をスキップしても先の文へジャンプ復帰できること")
    func alignerRecoversWhenSkippingAhead() {
        let raw = """
        最初の導入スライドを説明します。
        ここでは背景と課題を詳しく述べます。
        続いてシステム構成の全体像を見ていきます。
        最後に評価結果とまとめをお伝えします。
        """
        let parsed = ScriptParser.parse(raw, language: .japanese)
        let aligner = ScriptAligner(script: parsed)

        _ = aligner.update(recognizedText: "最初の導入スライドを説明します", isFinal: true)
        #expect(aligner.currentSentenceIndex == 0)

        _ = aligner.update(recognizedText: "最後に評価結果とまとめをお伝えします", isFinal: false)
        let jumped = aligner.update(recognizedText: "最後に評価結果とまとめをお伝えします", isFinal: true)
        #expect(jumped.sentenceIndex == 3)
    }

    @Test("英語原稿でも正常に追従できること")
    func alignerTracksEnglishScript() {
        let raw = """
        # Introduction
        Good afternoon everyone and thank you for joining us today.
        Our app listens to your voice and highlights your current sentence in real time.
        Thank you for listening and I would love to answer your questions.
        """
        let parsed = ScriptParser.parse(raw, language: .english)
        let aligner = ScriptAligner(script: parsed)

        let r1 = aligner.update(recognizedText: "good afternoon everyone and thank you for joining us today", isFinal: false)
        #expect(r1.sentenceIndex == 0)

        let r2 = aligner.update(recognizedText: "our app listens to your voice and highlights your current sentence", isFinal: false)
        #expect(r2.sentenceIndex == 1)
    }
}
