import Foundation
import Testing
@testable import ScriptTracker

@Suite("Comprehensive ScriptTracker Tests")
struct ComprehensiveTests {

    @Test("Inline reading alias strips reading for display and expands for matching")
    func inlineAliasDisplayAndMatching() {
        let raw = "本日は[RAG|らぐ]と[LLM|えるえるえむ]について[ゆっくり]説明します。"
        let display = PronunciationDictionary.stripAliasesForDisplay(raw)
        let matching = PronunciationDictionary.expandAliasesForMatching(raw)

        #expect(display == "本日はRAGとLLMについて[ゆっくり]説明します。")
        #expect(matching == "本日はらぐとえるえるえむについて[ゆっくり]説明します。")
    }

    @Test("TeX and CS terms expand cleanly without corrupting partial words")
    func technicalTermsExpansion() {
        let input = #"損失関数は \sum_{i} \alpha_i と PyTorch の API で計算します。"#
        let expanded = PronunciationDictionary.expandTechnicalTerms(input)

        #expect(expanded.contains("しぐま"))
        #expect(expanded.contains("あるふぁ"))
        #expect(expanded.contains("ぱいとーち"))
        #expect(expanded.contains("えーぴーあい"))

        let nonAcronym = PronunciationDictionary.expandTechnicalTerms("rapid development")
        #expect(nonAcronym == "rapid development")
    }

    @Test("Filler removal removes fillers without harming normal words")
    func fillerRemoval() {
        let spoken = "えーと、本日は、あのー、新しいアーキテクチャを紹介します。"
        let cleaned = PronunciationDictionary.removeFillers(spoken)
        #expect(!cleaned.contains("えーと"))
        #expect(!cleaned.contains("あのー"))
        #expect(cleaned.contains("本日は"))
        #expect(cleaned.contains("新しいアーキテクチャ"))

        let eng = "Um, today we will discuss uh performance."
        let cleanedEng = PronunciationDictionary.removeFillers(eng)
        #expect(!cleanedEng.lowercased().contains("um,"))
        #expect(cleanedEng.contains("today"))
        #expect(cleanedEng.contains("performance"))
    }

    @Test("Marp Markdown importer extracts presenter notes and inserts slide cues")
    func marpMarkdownImport() {
        let md = """
        ---
        marp: true
        theme: default
        ---

        # はじめに

        スライド本文

        <!--
        みなさんこんにちは。発表を始めます。
        -->

        ---

        # 実験結果

        <!--
        paginate: true
        -->

        グラフの通りです。
        """

        let imported = SlideDeckImporter.convertMarpMarkdown(md, title: "DemoDeck")
        #expect(imported.title == "DemoDeck")
        #expect(imported.slideCount == 2)
        #expect(imported.content.contains("## Slide 1: はじめに"))
        #expect(imported.content.contains("みなさんこんにちは。発表を始めます。"))
        #expect(imported.content.contains("[スライド切替]"))
        #expect(imported.content.contains("グラフの通りです。"))
        #expect(!imported.content.contains("paginate: true"))
    }

    @Test("SpeechDiffAnalyzer computes coverage, pace, fillers, and skipped sentences")
    func speechDiffAnalysis() {
        let rawScript = """
        # 導入
        本日は新しいシステムについて発表します。
        従来の手法では遅延が大きな課題でした。
        提案手法ではローカル推論により大幅に高速化しました。
        """
        let parsed = ScriptParser.parse(rawScript, language: .japanese)
        let transcript = "えーと、本日は新しいシステムについて発表します。あのー、提案手法ではローカル推論により大幅に高速化しました。"

        let report = SpeechDiffAnalyzer.analyze(
            script: parsed,
            transcript: transcript,
            durationSeconds: 30.0
        )

        #expect(report.totalFillerCount == 2)
        #expect(report.sentenceStatuses.count == parsed.sentences.count)
        #expect(report.skippedSentences.count >= 1)
        #expect(report.coverageRate > 0.3 && report.coverageRate < 1.0)
        #expect(report.charsPerMinute > 0)
        #expect(report.toMarkdown().contains("スピーチ診断レポート"))
    }

    @Test("CohereSecurityValidator validates model IDs, ports, and redacts log tokens")
    func cohereSecurityValidation() {
        #expect(CohereSecurityValidator.validatedPort(8000) == 8000)
        #expect(CohereSecurityValidator.validatedPort(80) == 1024)
        #expect(CohereSecurityValidator.validatedPort(99999) == 65535)

        #expect(CohereSecurityValidator.validatedModelID("cohere-transcribe-2.0-nano") == "cohere-transcribe-2.0-nano")
        #expect(CohereSecurityValidator.validatedModelID("--malicious-flag") == "cohere-transcribe-2.0-nano")
        #expect(CohereSecurityValidator.validatedModelRepo(from: "../escape") == nil)
        #expect(CohereSecurityValidator.validatedModelRepo(from: "cohere-transcribe-2.0") == "CohereLabs/cohere-transcribe-2.0")

        let log = "Authorization: Bearer sampleTokenValue1234567890"
        let redacted = CohereSecurityValidator.redactLogLine(log)
        #expect(!redacted.contains("sampleTokenValue1234567890"))
        #expect(redacted.contains("[REDACTED]"))
    }

    @Test("ScriptCueParser detects slide cues and strips cue tags from display text")
    func scriptCueParsing() {
        let line = "[スライド切替] [ゆっくり] ここから実験結果の説明に入ります。"
        let cues = ScriptCueParser.extractCues(from: line)
        let display = ScriptCueParser.extractDisplayText(from: line)

        #expect(cues.contains(where: { $0.kind == .slide }))
        #expect(cues.contains(where: { $0.kind == .slow }))
        #expect(!display.contains("[スライド切替]"))
        #expect(display.contains("ここから実験結果の説明に入ります。"))
    }

    @Test("TeXMathParser converts LaTeX expressions to readable Unicode")
    func texMathUnicodeConversion() {
        let text = #"エネルギーは $E = mc^2$、角度は $\theta$ です。"#
        let readable = TeXMathParser.replaceMathWithReadableUnicode(in: text)
        #expect(readable.contains("θ"))
        #expect(!readable.contains(#"\theta"#))
    }
}
