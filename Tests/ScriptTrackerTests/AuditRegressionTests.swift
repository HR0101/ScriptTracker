import Foundation
import Testing
@testable import ScriptTracker

@Suite("v1.0.6 audit regressions")
@MainActor
struct AuditRegressionTests {
    @Test func strictOnDeviceDoesNotSelectCloud() async {
        let suiteName = "com.rhara.ScriptTracker.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(userDefaults: defaults, loadCredential: { _, _ in "synthetic-token" })
        let coordinator = ASREngineCoordinator()
        settings.speechEngine = .cohereAPI
        settings.strictOnDeviceMode = false

        #expect(await coordinator.resolveForSession(settings: settings, waitForLocalStartup: false).consoleTag.contains("API"))

        settings.strictOnDeviceMode = true
        let resolved = await coordinator.resolveForSession(settings: settings, waitForLocalStartup: false)
        guard case .appleSpeech = resolved else {
            Issue.record("Strict mode selected an engine other than Apple Speech")
            return
        }
    }

    @Test func transcriptDurationAccumulatesAndUnknownDurationDoesNotShowAPace() {
        let transcription = FullAudioTranscriptionService()
        transcription.appendTranscription(String(repeating: "あ", count: 60), duration: 30)
        transcription.appendTranscription(String(repeating: "い", count: 60), duration: 30)
        #expect(transcription.transcriptDuration == 60)

        let known = SpeechDiffAnalyzer.analyze(
            script: .empty, transcript: transcription.transcribedText, durationSeconds: transcription.transcriptDuration ?? 0
        )
        #expect(known.charsPerMinute == 120)

        transcription.appendTranscription("う", duration: nil)
        #expect(transcription.transcriptDuration == nil)
        let unknown = SpeechDiffAnalyzer.analyze(
            script: .empty, transcript: transcription.transcribedText, durationSeconds: transcription.transcriptDuration ?? 0
        )
        #expect(unknown.paceDisplayValue == "未計測")
        #expect(unknown.toMarkdown().contains("**所要時間**: 未計測"))

        transcription.transcribedText = ""
        transcription.appendTranscription("え", duration: 12)
        #expect(transcription.transcriptDuration == 12)
    }

    @Test func externalOverwriteRequiresConfirmationForTheCurrentDiskVersion() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let storageURL = root.appendingPathComponent("scripts.json")
        let external = root.appendingPathComponent("script.md")
        try "Original".write(to: external, atomically: true, encoding: .utf8)

        let suiteName = "com.rhara.ScriptTracker.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let initial = ScriptLibraryStore(userDefaults: defaults, storageURL: storageURL)
        let item = initial.importExternalFile(title: "Fixture", content: "Original", filePath: external.path, language: .english)
        initial.updateCurrentScript(content: "Edit in ScriptTracker")
        initial.flushPendingSave()

        let library = ScriptLibraryStore(userDefaults: defaults, storageURL: storageURL)
        library.selectedScriptID = item.id
        try "Edit outside the app".write(to: external, atomically: true, encoding: .utf8)
        guard case .externalFileChanged(let conflict) = library.saveNow() else {
            Issue.record("Expected the external change to prevent the write")
            return
        }
        #expect(try String(contentsOf: external, encoding: .utf8) == "Edit outside the app")
        #expect(library.selectedScript?.content == "Edit in ScriptTracker")

        try "Another external edit".write(to: external, atomically: true, encoding: .utf8)
        guard case .externalFileChanged(let latestConflict) = library.saveNow(overwriting: conflict) else {
            Issue.record("The previous confirmation should not allow a newer revision to be overwritten")
            return
        }
        #expect(library.saveNow(overwriting: latestConflict) == .saved)
        #expect(try String(contentsOf: external, encoding: .utf8) == "Edit in ScriptTracker")

        library.updateCurrentScript(content: "Next local edit")
        #expect(library.saveNow() == .saved)
        #expect(try String(contentsOf: external, encoding: .utf8) == "Next local edit")
    }

    @Test func failedHistorySaveKeepsTheRecordForRetryAndRestoresDeletedRecords() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let parent = root.appendingPathComponent("blocked")
        try Data().write(to: parent)
        let file = parent.appendingPathComponent("history.json")
        let store = RehearsalHistoryStore(storageURL: file)
        let record = RehearsalRecord(scriptTitle: "Fixture", actualDuration: 30, targetDuration: 60, completionRate: 0.5, averageCharsPerMinute: 120)
        #expect(!store.addRecord(record))
        #expect(store.records.map(\.id) == [record.id])
        #expect(store.hasUnsavedRecords && store.storageError != nil)

        try FileManager.default.removeItem(at: parent)
        #expect(store.retrySave())
        store.deleteRecord(id: record.id)
        #expect(store.records.isEmpty && store.canUndoDeletion)
        store.undoDeletion()
        #expect(RehearsalHistoryStore(storageURL: file).records.map(\.id) == [record.id])
    }

    @Test func saveFailureDoesNotShowASuccessToast() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let suiteName = "com.rhara.ScriptTracker.tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let parent = root.appendingPathComponent("blocked")
        try Data().write(to: parent)
        let library = ScriptLibraryStore(userDefaults: defaults, storageURL: parent.appendingPathComponent("scripts.json"))
        let viewModel = ScriptTrackerViewModel(
            settings: AppSettings(userDefaults: defaults, loadCredential: { _, _ in "" }),
            library: library,
            rehearsalHistory: RehearsalHistoryStore(storageURL: root.appendingPathComponent("history.json")),
            qaStore: QACardStore(fileURL: root.appendingPathComponent("qa.json")),
            pronunciationStore: PronunciationDictionaryStore(fileURL: root.appendingPathComponent("pronunciation.json"))
        )
        viewModel.rawScript = "Unsaved text"
        viewModel.saveCurrentScript()
        #expect(viewModel.errorMessage != nil && viewModel.toastEvent == nil)
        #expect(library.selectedScript?.content == "Unsaved text")
    }

    @Test func qaSaveFailureKeepsDraftAndSuccessfulDeletionCanBeUndone() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let parent = root.appendingPathComponent("blocked")
        let file = parent.appendingPathComponent("qa.json")
        let store = QACardStore(fileURL: file)
        try Data().write(to: parent)
        store.draftQuestion = "Fixture question"
        #expect(!store.add(question: store.draftQuestion, answer: "Answer"))
        #expect(store.draftQuestion == "Fixture question" && store.storageError != nil)
        #expect(store.search(query: "Fixture question").isEmpty)

        try FileManager.default.removeItem(at: parent)
        #expect(store.add(question: store.draftQuestion, answer: "Answer"))
        let card = try #require(store.search(query: "Fixture question").first)
        store.delete(id: card.id)
        #expect(store.canUndoDeletion)
        store.undoDeletion()
        #expect(QACardStore(fileURL: file).items.contains { $0.id == card.id })
    }

    private func makeTemporaryDirectory() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
