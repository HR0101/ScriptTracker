import Foundation
import Testing
@testable import ScriptTracker

@Suite("EditorAndSearchTests")
struct EditorAndSearchTests {

    // MARK: - TextSearchEngine

    @Test("空クエリで空配列を返す")
    func findMatches_emptyQueryReturnsEmptyArray() throws {
        let text = "こんにちは、ScriptTrackerのテスト原稿です。"
        let matches = try TextSearchEngine.findMatches(
            in: text,
            query: "",
            options: TextSearchOptions()
        )
        #expect(matches.isEmpty)
    }

    @Test("空クエリの全置換は何も変更しない")
    func replaceAll_emptyQueryDoesNothing() throws {
        let original = "変更されてはいけない原稿テキスト"
        let result = try TextSearchEngine.replaceAll(
            in: original,
            query: "",
            replacement: "置換後",
            options: TextSearchOptions()
        )
        #expect(result.updatedText == original)
        #expect(result.replacementCount == 0)
        #expect(result.matchedRanges.isEmpty)
    }

    @Test("大文字・小文字区別のオン・オフ")
    func findMatches_caseSensitivityOnAndOff() throws {
        let text = "Swift swift SWIFT SwIfT"

        let insensitive = try TextSearchEngine.findMatches(
            in: text,
            query: "swift",
            options: TextSearchOptions(isCaseSensitive: false)
        )
        #expect(insensitive.count == 4)

        let sensitive = try TextSearchEngine.findMatches(
            in: text,
            query: "swift",
            options: TextSearchOptions(isCaseSensitive: true)
        )
        #expect(sensitive.count == 1)
        let nsText = text as NSString
        #expect(nsText.substring(with: sensitive[0].nsRange) == "swift")
    }

    @Test("全角・半角の柔軟検索")
    func findMatches_widthInsensitiveMatchesFullWidthAndHalfWidth() throws {
        let text = "ＡＢＣ123とABC１２３とｶﾀｶﾅとカタカナ"

        let flexible = try TextSearchEngine.findMatches(
            in: text,
            query: "ABC123",
            options: TextSearchOptions(isCaseSensitive: false, isWidthInsensitive: true)
        )
        #expect(flexible.count == 2)
        let nsText = text as NSString
        #expect(nsText.substring(with: flexible[0].nsRange) == "ＡＢＣ123")
        #expect(nsText.substring(with: flexible[1].nsRange) == "ABC１２３")

        let strict = try TextSearchEngine.findMatches(
            in: text,
            query: "ABC123",
            options: TextSearchOptions(isCaseSensitive: true, isWidthInsensitive: false)
        )
        #expect(strict.isEmpty)
    }

    @Test("不正な正規表現で invalidRegularExpression を投げる")
    func findMatches_invalidRegularExpressionThrowsError() {
        #expect {
            try TextSearchEngine.findMatches(
                in: "サンプル本文",
                query: "[未閉じ括弧",
                options: TextSearchOptions(isRegularExpression: true)
            )
        } throws: { error in
            if case TextSearchError.invalidRegularExpression = error {
                return true
            }
            return false
        }
    }

    @Test("256文字を超える正規表現パターンで patternTooLong を投げる")
    func findMatches_regexPatternLongerThan256ThrowsPatternTooLong() {
        let overLimitQuery = String(repeating: "a", count: 257)
        #expect {
            try TextSearchEngine.findMatches(
                in: "本文テキスト",
                query: overLimitQuery,
                options: TextSearchOptions(isRegularExpression: true)
            )
        } throws: { error in
            if case TextSearchError.patternTooLong = error {
                return true
            }
            return false
        }
    }

    @Test("a を aa に全置換しても無限ループしない")
    func replaceAll_replacementContainingQueryDoesNotInfiniteLoop() throws {
        let original = "aba_a"
        let result = try TextSearchEngine.replaceAll(
            in: original,
            query: "a",
            replacement: "aa",
            options: TextSearchOptions(isCaseSensitive: true)
        )
        #expect(result.replacementCount == 3)
        #expect(result.updatedText == "aabaa_aa")
    }

    @Test("ゼロ長マッチ正規表現 ^ でもハングしない")
    func replaceAll_zeroLengthRegexMatchDoesNotHang() throws {
        let original = "1行目\n2行目\n3行目"
        let result = try TextSearchEngine.replaceAll(
            in: original,
            query: "^",
            replacement: "> ",
            options: TextSearchOptions(isRegularExpression: true)
        )
        #expect(result.replacementCount >= 1)
        #expect(result.updatedText.hasPrefix("> 1行目"))
    }

    @Test("日本語＋サロゲートペア絵文字でのUTF-16 NSRangeとsectionTitleの正確性")
    func findMatches_japaneseAndSurrogatePairEmojiUTF16RangeAndSectionTitle() throws {
        let familyEmoji = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
        let smileEmoji = "\u{1F600}"
        let text = """
        # 第1章 導入
        こんにちは\(familyEmoji)テスト開始
        # 第2章 本論
        絵文字\(smileEmoji)の直後にターゲットがあります。
        """

        let matches = try TextSearchEngine.findMatches(
            in: text,
            query: "ターゲット",
            options: TextSearchOptions()
        )
        #expect(matches.count == 1)

        let match = try #require(matches.first)
        let nsText = text as NSString
        #expect(nsText.substring(with: match.nsRange) == "ターゲット")
        #expect(match.nsRange == nsText.range(of: "ターゲット"))
        #expect(match.sectionTitle == "第2章 本論")
    }

    @Test("nextMatchIndex と previousMatchIndex のラップアラウンドと0件時nil")
    func navigation_nextAndPreviousMatchIndexWrapAroundAndNilWhenEmpty() {
        #expect(TextSearchEngine.nextMatchIndex(currentIndex: nil, totalCount: 0) == nil)
        #expect(TextSearchEngine.nextMatchIndex(currentIndex: 0, totalCount: 0) == nil)
        #expect(TextSearchEngine.previousMatchIndex(currentIndex: nil, totalCount: 0) == nil)
        #expect(TextSearchEngine.previousMatchIndex(currentIndex: 0, totalCount: 0) == nil)

        #expect(TextSearchEngine.nextMatchIndex(currentIndex: nil, totalCount: 3) == 0)
        #expect(TextSearchEngine.nextMatchIndex(currentIndex: 0, totalCount: 3) == 1)
        #expect(TextSearchEngine.nextMatchIndex(currentIndex: 2, totalCount: 3) == 0)

        #expect(TextSearchEngine.previousMatchIndex(currentIndex: nil, totalCount: 3) == 2)
        #expect(TextSearchEngine.previousMatchIndex(currentIndex: 0, totalCount: 3) == 2)
        #expect(TextSearchEngine.previousMatchIndex(currentIndex: 2, totalCount: 3) == 1)
    }

    @Test("テレプロンプター用トークン検索（単一・複数トークン一致）")
    func findTeleprompterMatchTokenIDs_singleAndMultiTokenMatches() throws {
        let script = "本日は ScriptTracker の 発表 を 始めます。"
        let parsed = ScriptParser.parse(script, language: .japanese)
        #expect(!parsed.tokens.isEmpty)

        let singleMatchIDs = try TextSearchEngine.findTeleprompterMatchTokenIDs(
            in: parsed.tokens,
            query: "ScriptTracker",
            options: TextSearchOptions(isCaseSensitive: false)
        )
        #expect(singleMatchIDs.count == 1)

        let multiMatchIDs = try TextSearchEngine.findTeleprompterMatchTokenIDs(
            in: parsed.tokens,
            query: "ScriptTracker の 発表",
            options: TextSearchOptions(isCaseSensitive: false)
        )
        #expect(multiMatchIDs.count >= 2)
        #expect(Set(singleMatchIDs).isSubset(of: Set(multiMatchIDs)))
    }

    // MARK: - EditorMetricsCalculator

    @Test("空文字列のメトリクス（0文字・1行・1:1）")
    func metrics_emptyStringReturnsZeroCharactersOneLineAndCaret1By1() {
        let metrics = EditorMetricsCalculator.calculate(
            in: "",
            selectedNSRange: NSRange(location: 0, length: 0),
            language: .japanese
        )
        #expect(metrics.totalCharacters == 0)
        #expect(metrics.totalLines == 1)
        #expect(metrics.caretLine == 1)
        #expect(metrics.caretColumn == 1)
        #expect(metrics.selectedSpokenCharacters == 0)
        #expect(abs(metrics.estimatedReadingSeconds) < 0.001)
    }

    @Test("CRLF と LF 混在時の行数・カーソル位置計算")
    func metrics_mixedCRLFAndLFLinesAndCaretPosition() {
        let text = "1行目\r\n2行目\n3行目テスト"
        let nsText = text as NSString
        let targetRange = nsText.range(of: "テスト")
        let caretRange = NSRange(location: targetRange.location, length: 0)

        let metrics = EditorMetricsCalculator.calculate(
            in: text,
            selectedNSRange: caretRange,
            language: .japanese
        )
        #expect(metrics.totalLines == 3)
        #expect(metrics.caretLine == 3)
        #expect(metrics.caretColumn == 4)
    }

    @Test("選択範囲の演出キューを除いた発話文字数と推定秒数")
    func metrics_selectionExcludesCueBracketsForSpokenCharactersAndReadingSeconds() {
        let text = "導入です。[ゆっくり]ここは重要な説明です。[間]最後にまとめます。"
        let nsText = text as NSString
        let selectedSubstring = "[ゆっくり]ここは重要な説明です。[間]"
        let selectedRange = nsText.range(of: selectedSubstring)

        let metrics = EditorMetricsCalculator.calculate(
            in: text,
            selectedNSRange: selectedRange,
            language: .japanese
        )
        let expectedSpokenCount = "ここは重要な説明です。".count
        #expect(metrics.selectedSpokenCharacters == expectedSpokenCount)
        #expect(metrics.estimatedReadingSeconds > 0)

        let cueOnlyRange = nsText.range(of: "[ゆっくり]")
        let cueOnlyMetrics = EditorMetricsCalculator.calculate(
            in: text,
            selectedNSRange: cueOnlyRange,
            language: .japanese
        )
        #expect(cueOnlyMetrics.selectedSpokenCharacters == 0)
    }

    @Test("computeSections のセクション別集計と NSRange")
    func computeSections_aggregatesPerSectionAndComputesExactNSRanges() throws {
        let text = """
        # セクションA
        最初の本文です。
        # セクションB
        [ゆっくり]二番目の本文です。
        """
        let sections = EditorMetricsCalculator.computeSections(in: text, language: .japanese)
        #expect(sections.count == 2)

        let first = try #require(sections.first)
        let second = try #require(sections.last)
        let nsText = text as NSString

        #expect(first.title == "セクションA")
        #expect(second.title == "セクションB")
        #expect(nsText.substring(with: first.nsRange) == "# セクションA")
        #expect(nsText.substring(with: second.nsRange) == "# セクションB")
        #expect(first.charCount == "最初の本文です。".count)
        #expect(second.charCount == "二番目の本文です。".count)
    }

    @Test("UTF-16 サロゲートペア絵文字を含む行の列位置計算")
    func metrics_utf16SurrogatePairCaretColumnCalculation() {
        let rocket = "\u{1F680}"
        let text = "開始\(rocket)終了"
        let nsText = text as NSString
        let endLocation = nsText.range(of: "終了").location

        let metrics = EditorMetricsCalculator.calculate(
            in: text,
            selectedNSRange: NSRange(location: endLocation, length: 0),
            language: .japanese
        )
        #expect(metrics.totalLines == 1)
        #expect(metrics.caretLine == 1)
        #expect(metrics.caretColumn == 4)
    }

    // MARK: - ScriptLibraryStore

    @Test("デバウンス中の flushPendingSave で即時永続化される")
    @MainActor
    func store_flushPendingSavePersistsImmediatelyDuringDebounce() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptsURL = tempDir.appendingPathComponent("scripts.json")
        let suiteName = "ScriptTrackerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ScriptLibraryStore(userDefaults: defaults, storageURL: scriptsURL)
        let targetID = try #require(store.selectedScriptID)
        let updatedBody = "デバウンス完了前に即時永続化されるべき本文"

        store.updateCurrentScript(content: updatedBody)
        #expect(store.saveStatus == .unsaved)
        store.flushPendingSave()

        #expect(FileManager.default.fileExists(atPath: scriptsURL.path))

        let reloadedStore = ScriptLibraryStore(userDefaults: defaults, storageURL: scriptsURL)
        let reloadedItem = try #require(reloadedStore.items.first(where: { $0.id == targetID }))
        #expect(reloadedItem.content == updatedBody)
    }

    @Test("破損した scripts.json 読み込み時に退避バックアップを作成しリカバリモードに入る")
    @MainActor
    func store_corruptedScriptsJSONCreatesBackupAndEnablesReadOnlyRecoveryMode() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptsURL = tempDir.appendingPathComponent("scripts.json")
        let corruptedRaw = "{ invalid json payload : [unclosed"
        try corruptedRaw.write(to: scriptsURL, atomically: true, encoding: .utf8)

        let suiteName = "ScriptTrackerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ScriptLibraryStore(userDefaults: defaults, storageURL: scriptsURL)
        #expect(store.isReadOnlyRecoveryMode)

        let files = try FileManager.default.contentsOfDirectory(atPath: tempDir.path)
        let backupFiles = files.filter {
            $0.hasPrefix("scripts.corrupted-") && $0.hasSuffix(".json")
        }
        #expect(backupFiles.count == 1)

        let backupURL = tempDir.appendingPathComponent(try #require(backupFiles.first))
        let backupContent = try String(contentsOf: backupURL, encoding: .utf8)
        #expect(backupContent == corruptedRaw)
    }

    @Test("リカバリモード中は元ファイルを上書き破壊しない")
    @MainActor
    func store_readOnlyRecoveryModeBlocksDestructiveOverwriteOfOriginalFile() throws {
        let tempDir = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let scriptsURL = tempDir.appendingPathComponent("scripts.json")
        let corruptedRaw = "CORRUPTED_USER_DATA_DO_NOT_OVERWRITE"
        try corruptedRaw.write(to: scriptsURL, atomically: true, encoding: .utf8)

        let suiteName = "ScriptTrackerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ScriptLibraryStore(userDefaults: defaults, storageURL: scriptsURL)
        #expect(store.isReadOnlyRecoveryMode)

        store.updateCurrentScript(content: "フォールバック後の誤編集")
        store.flushPendingSave()

        let afterContent = try String(contentsOf: scriptsURL, encoding: .utf8)
        #expect(afterContent == corruptedRaw)
    }

    // MARK: - Helpers

    private func makeTemporaryDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScriptTrackerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
