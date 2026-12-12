import Foundation
import Combine
import CryptoKit

public struct SavedScriptItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var title: String
    public var content: String
    public var language: ScriptLanguage
    public var targetMinutes: Double
    public var updatedAt: Date
    public var isPinned: Bool
    public var linkedFilePath: String?
    var linkedFileDigest: String?

    public init(
        id: UUID = UUID(),
        title: String,
        content: String,
        language: ScriptLanguage,
        targetMinutes: Double = 5.0,
        updatedAt: Date = Date(),
        isPinned: Bool = false,
        linkedFilePath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.language = language
        self.targetMinutes = targetMinutes
        self.updatedAt = updatedAt
        self.isPinned = isPinned
        self.linkedFilePath = linkedFilePath
    }
}

public enum SaveStatus: Equatable, Sendable {
    case saved(Date)
    case saving
    case unsaved
    case error(String)

    public var displayLabel: String {
        switch self {
        case .saved(let date):
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return "自動保存済み (\(formatter.string(from: date)))"
        case .saving:
            return "保存中..."
        case .unsaved:
            return "未保存の変更あり"
        case .error(let msg):
            return "保存エラー: \(msg)"
        }
    }
}

@MainActor
public final class ScriptLibraryStore: ObservableObject {
    public struct ExternalFileConflict: Equatable {
        let scriptID: UUID
        let url: URL
        let digest: String
    }

    public enum SaveResult: Equatable {
        case saved
        case failed
        case externalFileChanged(ExternalFileConflict)
    }

    @Published public private(set) var items: [SavedScriptItem] = []
    @Published public var selectedScriptID: UUID? {
        didSet {
            guard !isBootstrapping else { return }
            persistSelectedScriptID()
        }
    }
    @Published public var saveStatus: SaveStatus = .saved(Date())
    @Published public private(set) var isReadOnlyRecoveryMode: Bool = false
    @Published public private(set) var lastCorruptedBackupURL: URL?

    private var recoveryModeErrorMessage: String {
        lastCorruptedBackupURL == nil
            ? "元の原稿データを退避できません。保存先を確認してから再試行してください。"
            : "読み込み失敗（元データを退避しました）"
    }

    private let fileManager: FileManager
    private let userDefaults: UserDefaults
    private let storageURL: URL
    private let selectedScriptIDKey = "ScriptTracker.selectedScriptID"

    private let autoSaveSubject = PassthroughSubject<Void, Never>()
    private var cancellables = Set<AnyCancellable>()
    private var isBootstrapping = true
    private var hasPendingChanges = false

    private lazy var encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private lazy var decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public var sortedItems: [SavedScriptItem] {
        items.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    public var selectedScript: SavedScriptItem? {
        guard let selectedScriptID else { return nil }
        return items.first { $0.id == selectedScriptID }
    }

    public init(
        fileManager: FileManager = .default,
        userDefaults: UserDefaults = .standard,
        storageURL: URL? = nil
    ) {
        self.fileManager = fileManager
        self.userDefaults = userDefaults
        self.storageURL = storageURL ?? Self.defaultStorageURL(fileManager: fileManager)

        configureAutoSavePipeline()
        loadInitialData()
        isBootstrapping = false
    }

    private static func defaultStorageURL(fileManager: FileManager) -> URL {
        let appSupportURL = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support", isDirectory: true)

        return appSupportURL
            .appendingPathComponent("ScriptTracker", isDirectory: true)
            .appendingPathComponent("scripts.json", isDirectory: false)
    }

    private func configureAutoSavePipeline() {
        autoSaveSubject
            .debounce(for: .milliseconds(600), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                guard case .unsaved = self.saveStatus else { return }
                self.persistLibrary()
            }
            .store(in: &cancellables)
    }

    private func loadInitialData() {
        if fileManager.fileExists(atPath: storageURL.path) {
            do {
                let data = try Data(contentsOf: storageURL)
                let decoded = try decoder.decode([SavedScriptItem].self, from: data)
                self.isReadOnlyRecoveryMode = false
                self.lastCorruptedBackupURL = nil
                self.items = decoded.isEmpty ? makeSampleItems() : decoded
                self.saveStatus = .saved(Date())
            } catch {
                self.lastCorruptedBackupURL = backupCorruptedLibraryFile(from: storageURL)
                self.isReadOnlyRecoveryMode = true
                self.items = makeSampleItems()
                self.saveStatus = .error(recoveryModeErrorMessage)
            }
        } else {
            self.isReadOnlyRecoveryMode = false
            self.lastCorruptedBackupURL = nil
            self.items = makeSampleItems()
            persistLibrary()
        }

        restoreSelectedScriptID()
    }

    private func backupCorruptedLibraryFile(from sourceURL: URL) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let timestamp = formatter.string(from: Date())

        let directoryURL = sourceURL.deletingLastPathComponent()
        var destinationURL = directoryURL.appendingPathComponent("scripts.corrupted-\(timestamp).json")
        if fileManager.fileExists(atPath: destinationURL.path) {
            let suffix = UUID().uuidString.prefix(8)
            destinationURL = directoryURL.appendingPathComponent("scripts.corrupted-\(timestamp)-\(suffix).json")
        }

        do {
            try fileManager.copyItem(at: sourceURL, to: destinationURL)
            return destinationURL
        } catch {
            return nil
        }
    }

    public func exitRecoveryModeAndResetLibrary() {
        guard isReadOnlyRecoveryMode else { return }
        if lastCorruptedBackupURL == nil {
            lastCorruptedBackupURL = backupCorruptedLibraryFile(from: storageURL)
        }
        guard lastCorruptedBackupURL != nil else {
            saveStatus = .error(recoveryModeErrorMessage)
            return
        }
        isReadOnlyRecoveryMode = false
        if items.isEmpty {
            items = makeSampleItems()
            selectedScriptID = sortedItems.first?.id
        }
        if !persistLibrary() { isReadOnlyRecoveryMode = true }
    }

    public func flushPendingSave() {
        guard !isReadOnlyRecoveryMode else {
            saveStatus = .error(recoveryModeErrorMessage)
            return
        }
        if hasPendingChanges {
            persistLibrary()
        }
    }

    private func makeSampleItems() -> [SavedScriptItem] {
        let now = Date()
        return SampleScripts.all.enumerated().map { index, sample in
            SavedScriptItem(
                title: sample.title,
                content: sample.content,
                language: sample.language,
                targetMinutes: sample.targetMinutes,
                updatedAt: now.addingTimeInterval(TimeInterval(-index)),
                isPinned: false,
                linkedFilePath: nil
            )
        }
    }

    private func restoreSelectedScriptID() {
        if let rawID = userDefaults.string(forKey: selectedScriptIDKey),
           let restoredID = UUID(uuidString: rawID),
           items.contains(where: { $0.id == restoredID }) {
            selectedScriptID = restoredID
        } else {
            selectedScriptID = sortedItems.first?.id
            persistSelectedScriptID()
        }
    }

    private func persistSelectedScriptID() {
        if let selectedScriptID {
            userDefaults.set(selectedScriptID.uuidString, forKey: selectedScriptIDKey)
        } else {
            userDefaults.removeObject(forKey: selectedScriptIDKey)
        }
    }

    @discardableResult
    public func createNewScript(
        title: String = "新しい発表原稿",
        content: String = "",
        language: ScriptLanguage = .japanese,
        targetMinutes: Double = 5.0
    ) -> SavedScriptItem {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let newItem = SavedScriptItem(
            title: trimmedTitle.isEmpty ? "新しい発表原稿" : trimmedTitle,
            content: content,
            language: language,
            targetMinutes: max(1.0, targetMinutes),
            updatedAt: Date(),
            isPinned: false,
            linkedFilePath: nil
        )
        items.append(newItem)
        selectedScriptID = newItem.id
        persistLibrary()
        return newItem
    }

    public func updateCurrentScript(
        content: String? = nil,
        title: String? = nil,
        language: ScriptLanguage? = nil,
        targetMinutes: Double? = nil,
        linkedFilePath: String? = nil
    ) {
        guard let selectedScriptID,
              let index = items.firstIndex(where: { $0.id == selectedScriptID }) else {
            return
        }

        var updated = items[index]
        var hasChanges = false

        if let content, updated.content != content {
            updated.content = content
            hasChanges = true
        }
        if let title, updated.title != title {
            updated.title = title
            hasChanges = true
        }
        if let language, updated.language != language {
            updated.language = language
            hasChanges = true
        }
        if let targetMinutes {
            let clamped = max(1.0, targetMinutes)
            if updated.targetMinutes != clamped {
                updated.targetMinutes = clamped
                hasChanges = true
            }
        }
        if let linkedFilePath, updated.linkedFilePath != linkedFilePath {
            updated.linkedFilePath = linkedFilePath
            updated.linkedFileDigest = nil
            hasChanges = true
        }

        guard hasChanges else { return }

        updated.updatedAt = Date()
        items[index] = updated
        hasPendingChanges = true
        saveStatus = .unsaved
        autoSaveSubject.send(())
    }

    @discardableResult
    public func saveNow(overwriting confirmedConflict: ExternalFileConflict? = nil) -> SaveResult {
        guard persistLibrary() else { return .failed }
        guard let current = selectedScript,
              let rawPath = current.linkedFilePath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else { return .saved }

        let url = URL(fileURLWithPath: (rawPath as NSString).expandingTildeInPath)
        do {
            let diskContent = try ScriptDocumentIO.readScriptFile(at: url)
            let diskDigest = Self.digest(of: diskContent)
            let editorDigest = Self.digest(of: current.content)
            if diskDigest != editorDigest {
                let conflict = ExternalFileConflict(scriptID: current.id, url: url, digest: diskDigest)
                guard diskDigest == current.linkedFileDigest || confirmedConflict == conflict else {
                    saveStatus = .error("連携先の原稿が変更されています。再読み込み、別名保存、または上書きを選んでください。")
                    return .externalFileChanged(conflict)
                }
                try current.content.write(to: url, atomically: true, encoding: .utf8)
            }
            if current.linkedFileDigest != editorDigest {
                return storeLink(path: rawPath, content: current.content, id: current.id) ? .saved : .failed
            }
            return .saved
        } catch {
            saveStatus = .error("連携先の原稿を保存できません。ファイルを確認するか、別名で保存してください。\n\(error.localizedDescription)")
            return .failed
        }
    }

    @discardableResult
    func linkSelectedScript(to path: String, savedContent: String) -> Bool {
        guard let id = selectedScriptID else { return false }
        return storeLink(path: path, content: savedContent, id: id)
    }

    func reloadExternalFile(_ conflict: ExternalFileConflict) throws -> SavedScriptItem? {
        guard selectedScriptID == conflict.scriptID else { return nil }
        let content = try ScriptDocumentIO.readScriptFile(at: conflict.url)
        updateCurrentScript(content: content)
        _ = storeLink(path: conflict.url.path, content: content, id: conflict.scriptID)
        return selectedScript
    }

    private func storeLink(path: String, content: String, id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return false }
        items[index].linkedFilePath = path
        items[index].linkedFileDigest = Self.digest(of: content)
        return persistLibrary()
    }

    private static func digest(of content: String) -> String {
        Data(SHA256.hash(data: Data(content.utf8))).base64EncodedString()
    }

    @discardableResult
    public func duplicate(id: UUID) -> SavedScriptItem? {
        guard let original = items.first(where: { $0.id == id }) else { return nil }
        let copy = SavedScriptItem(
            id: UUID(),
            title: "\(original.title) のコピー",
            content: original.content,
            language: original.language,
            targetMinutes: original.targetMinutes,
            updatedAt: Date(),
            isPinned: false,
            linkedFilePath: nil
        )
        items.append(copy)
        selectedScriptID = copy.id
        persistLibrary()
        return copy
    }

    public func delete(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: index)
        if selectedScriptID == id {
            selectedScriptID = sortedItems.first?.id
        }
        persistLibrary()
    }

    public func togglePin(id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        persistLibrary()
    }

    @discardableResult
    public func importExternalFile(
        title: String,
        content: String,
        filePath: String?,
        language: ScriptLanguage
    ) -> SavedScriptItem {
        let normalizedPath = filePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPath = (normalizedPath?.isEmpty == false) ? normalizedPath : nil
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = trimmedTitle.isEmpty ? "インポートされた原稿" : trimmedTitle

        var imported = SavedScriptItem(
            title: resolvedTitle,
            content: content,
            language: language,
            targetMinutes: 5.0,
            updatedAt: Date(),
            isPinned: false,
            linkedFilePath: resolvedPath
        )
        if resolvedPath != nil { imported.linkedFileDigest = Self.digest(of: content) }

        items.append(imported)
        selectedScriptID = imported.id
        persistLibrary()
        return imported
    }

    @discardableResult
    private func persistLibrary() -> Bool {
        hasPendingChanges = true
        guard !isReadOnlyRecoveryMode else {
            saveStatus = .error(recoveryModeErrorMessage)
            return false
        }

        saveStatus = .saving

        do {
            let directoryURL = storageURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directoryURL.path) {
                try fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            }

            let data = try encoder.encode(items)
            try data.write(to: storageURL, options: [.atomic])

            hasPendingChanges = false
            saveStatus = .saved(Date())
            return true
        } catch {
            saveStatus = .error(error.localizedDescription)
            return false
        }
    }
}
