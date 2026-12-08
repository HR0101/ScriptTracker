import Foundation
import Security

public enum KeychainCredentialStore: Sendable {
    private static let service = "com.scripttracker.app"
    private static let account = "cohere-api-credential"

    @discardableResult
    public static func save(_ credential: String) -> Bool {
        if credential.isEmpty {
            delete()
            return true
        }

        guard let data = credential.data(using: .utf8) else {
            return false
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus == errSecSuccess {
            return true
        }

        if addStatus == errSecDuplicateItem {
            let attributesToUpdate: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
            return updateStatus == errSecSuccess
        }

        return false
    }

    public static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)

        guard status == errSecSuccess,
              let data = item as? Data,
              let credential = String(data: data, encoding: .utf8) else {
            return ""
        }

        return credential
    }

    public static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    public static func migrateFromUserDefaultsIfNeeded(
        userDefaults: UserDefaults,
        legacyKey: String
    ) -> String {
        let existing = load()
        if let legacyValue = userDefaults.string(forKey: legacyKey) {
            if !existing.isEmpty {
                userDefaults.removeObject(forKey: legacyKey)
                return existing
            }
            if legacyValue.isEmpty {
                userDefaults.removeObject(forKey: legacyKey)
                return ""
            }
            if save(legacyValue) {
                userDefaults.removeObject(forKey: legacyKey)
            }
            return legacyValue
        }
        return existing
    }
}

public enum RecordingRetentionPolicy: String, CaseIterable, Identifiable, Codable, Sendable {
    case deleteAfterTranscribe
    case keepSevenDays
    case keepManual

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .deleteAfterTranscribe: return "文字起こし後に自動削除"
        case .keepSevenDays: return "7日間保持"
        case .keepManual: return "手動管理"
        }
    }
}

public enum RecordingPrivacyManager: Sendable {
    private static let appDirectoryName = "ScriptTracker"
    private static let recordingsDirectoryName = "Recordings"
    private static let sevenDaysInterval: TimeInterval = 7 * 24 * 60 * 60

    public static func secureRecordingsDirectory() throws -> URL {
        let fileManager = FileManager.default
        let appSupportURL = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        var recordingsURL = appSupportURL
            .appending(path: appDirectoryName, directoryHint: .isDirectory)
            .appending(path: recordingsDirectoryName, directoryHint: .isDirectory)

        try fileManager.createDirectory(
            at: recordingsURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        try fileManager.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: recordingsURL.path(percentEncoded: false)
        )

        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try recordingsURL.setResourceValues(resourceValues)

        return recordingsURL
    }

    public static func writeSecureAudioFile(data: Data, filename: String) throws -> URL {
        let sanitizedFilename = URL(filePath: filename).lastPathComponent
        guard !sanitizedFilename.isEmpty,
              sanitizedFilename != ".",
              sanitizedFilename != ".." else {
            throw CocoaError(.fileWriteInvalidFileName)
        }

        let directoryURL = try secureRecordingsDirectory()
        let fileURL = directoryURL.appending(path: sanitizedFilename, directoryHint: .notDirectory)

        try data.write(to: fileURL, options: [.atomic])
        hardenFile(fileURL)
        return fileURL
    }

    public static func hardenFile(_ url: URL) {
        var mutableURL = url
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: mutableURL.path(percentEncoded: false)
        )
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(resourceValues)
    }

    public static func applyRetentionPolicy(_ policy: RecordingRetentionPolicy) {
        switch policy {
        case .deleteAfterTranscribe:
            _ = deleteAllRecordings()
        case .keepSevenDays:
            guard let directoryURL = try? secureRecordingsDirectory() else { return }
            let fileManager = FileManager.default
            let resourceKeys: Set<URLResourceKey> = [.contentModificationDateKey, .creationDateKey]
            guard let itemURLs = try? fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            ) else { return }

            let cutoffDate = Date().addingTimeInterval(-sevenDaysInterval)
            for itemURL in itemURLs {
                guard let values = try? itemURL.resourceValues(forKeys: resourceKeys) else { continue }
                let referenceDate = values.contentModificationDate ?? values.creationDate ?? .distantPast
                if referenceDate < cutoffDate {
                    try? fileManager.removeItem(at: itemURL)
                }
            }
        case .keepManual:
            break
        }
    }

    @discardableResult
    public static func deleteAllRecordings() -> Int {
        guard let directoryURL = try? secureRecordingsDirectory() else { return 0 }
        let fileManager = FileManager.default
        guard let itemURLs = try? fileManager.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        var deletedCount = 0
        for itemURL in itemURLs {
            if (try? fileManager.removeItem(at: itemURL)) != nil {
                deletedCount += 1
            }
        }
        return deletedCount
    }
}
