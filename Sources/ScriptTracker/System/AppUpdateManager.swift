import AppKit
import Combine
import CryptoKit
import Foundation

// MARK: - Models

public struct ReleaseUpdateInfo: Equatable, Sendable {
    public let tagName: String
    public let version: String
    public let buildNumber: Int?
    public let commitSHA: String?
    public let releaseNotes: String
    public let downloadURL: URL
    public let assetName: String
    public let expectedSHA256: String?
    public let htmlURL: URL
    public let publishedAt: Date?

    public init(
        tagName: String,
        version: String,
        buildNumber: Int?,
        commitSHA: String?,
        releaseNotes: String,
        downloadURL: URL,
        assetName: String,
        expectedSHA256: String?,
        htmlURL: URL,
        publishedAt: Date?
    ) {
        self.tagName = tagName
        self.version = version
        self.buildNumber = buildNumber
        self.commitSHA = commitSHA
        self.releaseNotes = releaseNotes
        self.downloadURL = downloadURL
        self.assetName = assetName
        self.expectedSHA256 = expectedSHA256
        self.htmlURL = htmlURL
        self.publishedAt = publishedAt
    }
}

public enum UpdateState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(currentVersion: String)
    case available(ReleaseUpdateInfo)
    case downloading(progress: Double)
    case verifying
    case readyToInstall(ReleaseUpdateInfo, stagingAppURL: URL)
    case installing
    case failed(String)
}

// MARK: - Version & Security Comparator

public enum AppVersionComparator {
    private static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "api.github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "codeload.github.com",
    ]

    public static func parseSemVer(_ raw: String) -> [Int] {
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("v") || normalized.hasPrefix("V") {
            normalized.removeFirst()
        }
        if let plusIndex = normalized.firstIndex(of: "+") {
            normalized = String(normalized[..<plusIndex])
        }
        if let hyphenIndex = normalized.firstIndex(of: "-") {
            normalized = String(normalized[..<hyphenIndex])
        }

        let parts = normalized
            .split(separator: ".")
            .compactMap { segment -> Int? in
                let digits = segment.prefix { $0.isASCII && $0.isNumber }
                guard !digits.isEmpty else { return nil }
                return Int(digits)
            }

        return parts.isEmpty ? [0] : parts
    }

    public static func isNewer(
        remoteVersion: String,
        remoteBuild: Int? = nil,
        remoteCommitSHA: String? = nil,
        currentVersion: String,
        currentBuild: Int? = nil,
        currentCommitSHA: String? = nil
    ) -> Bool {
        let remoteSemVer = parseSemVer(remoteVersion)
        let currentSemVer = parseSemVer(currentVersion)
        let maxCount = max(remoteSemVer.count, currentSemVer.count)

        for index in 0..<maxCount {
            let remoteComponent = index < remoteSemVer.count ? remoteSemVer[index] : 0
            let currentComponent = index < currentSemVer.count ? currentSemVer[index] : 0
            if remoteComponent != currentComponent {
                return remoteComponent > currentComponent
            }
        }

        if let rBuild = remoteBuild, let cBuild = currentBuild, rBuild != cBuild {
            return rBuild > cBuild
        }

        let trimmedRemoteSHA = remoteCommitSHA?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let trimmedCurrentSHA = currentCommitSHA?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if !trimmedRemoteSHA.isEmpty, !trimmedCurrentSHA.isEmpty {
            return String(trimmedRemoteSHA.prefix(7)) != String(trimmedCurrentSHA.prefix(7))
        }

        return false
    }

    public static func parseSHA256Sums(_ text: String, matchingAsset assetName: String) -> String? {
        let targetName = assetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetName.isEmpty else { return nil }

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }

            guard let separatorIndex = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
                continue
            }

            let hashCandidate = String(line[..<separatorIndex]).lowercased()
            guard isValidSHA256Hex(hashCandidate) else {
                continue
            }

            var fileToken = String(line[separatorIndex...]).trimmingCharacters(in: .whitespaces)
            if fileToken.hasPrefix("*") {
                fileToken.removeFirst()
            }
            if fileToken.hasPrefix("./") {
                fileToken = String(fileToken.dropFirst(2))
            }

            let fileBaseName = URL(fileURLWithPath: fileToken).lastPathComponent
            if fileToken == targetName || fileBaseName == targetName {
                return hashCandidate
            }
        }

        return nil
    }

    public static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        return allowedDownloadHosts.contains(host)
    }

    fileprivate static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9")
                || (scalar >= "a" && scalar <= "f")
                || (scalar >= "A" && scalar <= "F")
        }
    }

    fileprivate static func isLikelyCommitSHA(_ value: String) -> Bool {
        guard value.count >= 7, value.count <= 40 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            (scalar >= "0" && scalar <= "9")
                || (scalar >= "a" && scalar <= "f")
                || (scalar >= "A" && scalar <= "F")
        }
    }
}

// MARK: - AppUpdateManager

@MainActor
public final class AppUpdateManager: ObservableObject {
    public nonisolated static let defaultRepoOwner = "HR0101"
    public nonisolated static let defaultRepoName = "ScriptTracker"

    @Published public private(set) var state: UpdateState = .idle
    @Published public private(set) var lastCheckedAt: Date?
    @Published public var isShowingUpdateSheet: Bool = false

    public var currentVersion: String
    public var currentBuildNumber: Int?
    public var currentCommitSHA: String?

    private let repoOwner: String
    private let repoName: String
    private let session: URLSession
    private let bundle: Bundle

    public init(
        repoOwner: String = AppUpdateManager.defaultRepoOwner,
        repoName: String = AppUpdateManager.defaultRepoName,
        session: URLSession = .shared,
        bundle: Bundle = .main
    ) {
        self.repoOwner = repoOwner
        self.repoName = repoName
        self.session = session
        self.bundle = bundle

        let versionString = (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentVersion = (versionString?.isEmpty == false) ? versionString! : "1.0.0"

        if let buildString = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
            self.currentBuildNumber = Int(buildString.trimmingCharacters(in: .whitespacesAndNewlines))
        } else if let buildNumber = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? NSNumber {
            self.currentBuildNumber = buildNumber.intValue
        } else {
            self.currentBuildNumber = nil
        }

        let commit = (bundle.object(forInfoDictionaryKey: "ScriptTrackerCommitSHA") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentCommitSHA = (commit?.isEmpty == false) ? commit : nil
    }

    // MARK: - Check For Updates

    public func checkForUpdates(userInitiated: Bool, skippedTag: String = "") async {
        switch state {
        case .checking, .downloading, .verifying, .installing:
            return
        default:
            break
        }

        state = .checking

        guard let apiURL = URL(string: "https://api.github.com/repos/\(repoOwner)/\(repoName)/releases/latest") else {
            state = .failed("アップデート確認先URLの生成に失敗しました。")
            return
        }

        var request = URLRequest(url: apiURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("ScriptTracker/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                state = .failed("GitHub APIから無効なレスポンスを受信しました。")
                return
            }

            if httpResponse.statusCode == 404 {
                lastCheckedAt = Date()
                if userInitiated {
                    state = .failed("公開されているリリースがまだありません。GitHub Releases に初回リリースが公開されるまでお待ちください。")
                } else {
                    state = .idle
                }
                return
            }

            if httpResponse.statusCode == 403 || httpResponse.statusCode == 429 {
                state = .failed("GitHub APIのリクエスト制限に達しました。しばらく時間をおいてから再試行してください。")
                return
            }

            guard (200..<300).contains(httpResponse.statusCode) else {
                state = .failed("アップデートの確認に失敗しました（HTTP \(httpResponse.statusCode)）。")
                return
            }

            let release = try JSONDecoder().decode(GitHubReleaseDTO.self, from: data)
            guard let zipAsset = selectZipAsset(from: release.assets),
                  let downloadURL = URL(string: zipAsset.browserDownloadURL),
                  let htmlURL = URL(string: release.htmlURL)
            else {
                lastCheckedAt = Date()
                if userInitiated {
                    state = .failed("最新リリースにインストール可能な .zip アセットが見つかりませんでした。")
                } else {
                    state = .idle
                }
                return
            }

            let manifest = await fetchManifestIfAvailable(from: release.assets)
            let sha256FromSums = await fetchSHA256FromSumsIfAvailable(
                from: release.assets,
                matchingAsset: zipAsset.name
            )

            let resolvedVersion = resolveVersion(manifest: manifest, tagName: release.tagName)
            let resolvedBuild = manifest?.resolvedBuildNumber
            let resolvedCommitSHA = resolveCommitSHA(manifest: manifest, targetCommitish: release.targetCommitish)
            let resolvedSHA256 = resolveExpectedSHA256(manifestSHA: manifest?.sha256, sumsSHA: sha256FromSums)
            let publishedDate = parseISO8601Date(release.publishedAt)

            let info = ReleaseUpdateInfo(
                tagName: release.tagName,
                version: resolvedVersion,
                buildNumber: resolvedBuild,
                commitSHA: resolvedCommitSHA,
                releaseNotes: release.body ?? "",
                downloadURL: downloadURL,
                assetName: zipAsset.name,
                expectedSHA256: resolvedSHA256,
                htmlURL: htmlURL,
                publishedAt: publishedDate
            )

            lastCheckedAt = Date()

            let hasUpdate = AppVersionComparator.isNewer(
                remoteVersion: info.version,
                remoteBuild: info.buildNumber,
                remoteCommitSHA: info.commitSHA,
                currentVersion: currentVersion,
                currentBuild: currentBuildNumber,
                currentCommitSHA: currentCommitSHA
            )

            guard hasUpdate else {
                state = userInitiated ? .upToDate(currentVersion: currentVersion) : .idle
                return
            }

            if !userInitiated, !skippedTag.isEmpty, info.tagName == skippedTag {
                state = .idle
                return
            }

            state = .available(info)
        } catch is CancellationError {
            state = .idle
        } catch {
            if userInitiated {
                state = .failed("アップデートの確認中にエラーが発生しました: \(error.localizedDescription)")
            } else {
                state = .idle
            }
        }
    }

    public func dismissAvailableBanner() {
        if case .available = state {
            state = .idle
        }
    }

    // MARK: - Download & Verify

    public func downloadAndVerifyUpdate(_ info: ReleaseUpdateInfo) async {
        guard AppVersionComparator.isAllowedDownloadURL(info.downloadURL) else {
            state = .failed("許可されていないダウンロードURLが検出されたため、更新を中止しました。")
            return
        }

        let fileManager = FileManager.default
        let stagingRoot = fileManager.temporaryDirectory
            .appendingPathComponent("ScriptTrackerUpdate-\(UUID().uuidString)", isDirectory: true)
        let zipURL = stagingRoot.appendingPathComponent(info.assetName)
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)

        func cleanupStaging() {
            try? fileManager.removeItem(at: stagingRoot)
        }

        do {
            try fileManager.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)

            state = .downloading(progress: 0.0)

            var request = URLRequest(url: info.downloadURL)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 300
            request.setValue("ScriptTracker/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (asyncBytes, response) = try await session.bytes(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                cleanupStaging()
                state = .failed("ダウンロード時に無効なサーバー応答を受信しました。")
                return
            }

            guard (200..<300).contains(httpResponse.statusCode) else {
                cleanupStaging()
                state = .failed("アップデートファイルのダウンロードに失敗しました（HTTP \(httpResponse.statusCode)）。")
                return
            }

            if let finalURL = httpResponse.url, !AppVersionComparator.isAllowedDownloadURL(finalURL) {
                cleanupStaging()
                state = .failed("リダイレクト先URLが許可ドメイン外のため、ダウンロードを中止しました。")
                return
            }

            guard fileManager.createFile(atPath: zipURL.path, contents: nil) else {
                cleanupStaging()
                state = .failed("一時ファイルの作成に失敗しました。")
                return
            }

            let fileHandle = try FileHandle(forWritingTo: zipURL)
            let expectedLength = httpResponse.expectedContentLength
            var receivedBytes: Int64 = 0
            var lastReportedProgress: Double = 0.0
            var hasher = SHA256()

            let chunkSize = 65_536
            var buffer: [UInt8] = []
            buffer.reserveCapacity(chunkSize)

            do {
                for try await byte in asyncBytes {
                    buffer.append(byte)
                    if buffer.count >= chunkSize {
                        try Task.checkCancellation()
                        let chunk = Data(buffer)
                        try fileHandle.write(contentsOf: chunk)
                        hasher.update(data: chunk)
                        receivedBytes += Int64(buffer.count)
                        buffer.removeAll(keepingCapacity: true)

                        if expectedLength > 0 {
                            let progress = min(1.0, max(0.0, Double(receivedBytes) / Double(expectedLength)))
                            if progress - lastReportedProgress >= 0.01 {
                                lastReportedProgress = progress
                                state = .downloading(progress: progress)
                            }
                        }
                    }
                }

                if !buffer.isEmpty {
                    let chunk = Data(buffer)
                    try fileHandle.write(contentsOf: chunk)
                    hasher.update(data: chunk)
                    receivedBytes += Int64(buffer.count)
                    buffer.removeAll(keepingCapacity: false)
                }

                try fileHandle.close()
            } catch {
                try? fileHandle.close()
                throw error
            }

            state = .downloading(progress: 1.0)
            state = .verifying

            let digest = hasher.finalize()
            let computedSHA256 = digest.map { String(format: "%02x", $0) }.joined()

            if let expected = info.expectedSHA256?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased(),
               !expected.isEmpty
            {
                guard computedSHA256 == expected else {
                    cleanupStaging()
                    state = .failed("ダウンロードファイルのSHA-256ハッシュが一致しません。安全のため更新を中止しました。")
                    return
                }
            }

            let dittoResult = try await Self.runProcess(
                executablePath: "/usr/bin/ditto",
                arguments: ["-x", "-k", zipURL.path, extractDir.path]
            )
            guard dittoResult.terminationStatus == 0 else {
                cleanupStaging()
                let detail = dittoResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                state = .failed("アップデートアーカイブの展開に失敗しました\(detail.isEmpty ? "" : ": \(detail)")。")
                return
            }

            guard let appURL = findAppBundle(in: extractDir) else {
                cleanupStaging()
                state = .failed("展開されたアーカイブ内に .app バンドルが見つかりませんでした。")
                return
            }

            let codesignResult = try await Self.runProcess(
                executablePath: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", appURL.path]
            )
            guard codesignResult.terminationStatus == 0 else {
                cleanupStaging()
                let detail = codesignResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                state = .failed("アプリケーションのコード署名検証に失敗しました\(detail.isEmpty ? "" : ": \(detail)")。")
                return
            }

            try? fileManager.removeItem(at: zipURL)
            state = .readyToInstall(info, stagingAppURL: appURL)
        } catch is CancellationError {
            cleanupStaging()
            state = .idle
        } catch {
            cleanupStaging()
            state = .failed("アップデートのダウンロードまたは検証に失敗しました: \(error.localizedDescription)")
        }
    }

    // MARK: - Install & Relaunch

    public func installAndRelaunch(stagingAppURL: URL) {
        let currentAppURL = bundle.bundleURL
        guard currentAppURL.pathExtension.lowercased() == "app" else {
            state = .failed(".appバンドルとして起動していないため自動置換できません。GitHub Releasesから手動更新してください。")
            return
        }

        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: stagingAppURL.path) else {
            state = .failed("インストール対象のアプリファイルが見つかりませんでした。再度アップデートをダウンロードしてください。")
            return
        }

        let parentDirectoryURL = currentAppURL.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: parentDirectoryURL.path) else {
            state = .failed(
                "インストール先フォルダ（\(parentDirectoryURL.path)）への書き込み権限がありません。書き込み可能なフォルダへアプリを移動するか、GitHub Releasesから手動更新してください。"
            )
            return
        }

        state = .installing

        let scriptID = UUID().uuidString
        let scriptURL = URL(fileURLWithPath: "/tmp/scripttracker-updater-\(scriptID).sh")
        let backupAppURL = parentDirectoryURL
            .appendingPathComponent("\(currentAppURL.lastPathComponent).backup-\(scriptID)")
        let stagingRootURL = stagingAppURL.deletingLastPathComponent().deletingLastPathComponent()
        let currentPID = ProcessInfo.processInfo.processIdentifier

        let scriptContent = """
        #!/bin/sh
        set -u

        PID=\(currentPID)
        TARGET_APP=\(Self.shellQuote(currentAppURL.path))
        STAGING_APP=\(Self.shellQuote(stagingAppURL.path))
        BACKUP_APP=\(Self.shellQuote(backupAppURL.path))
        STAGING_ROOT=\(Self.shellQuote(stagingRootURL.path))
        SCRIPT_SELF=\(Self.shellQuote(scriptURL.path))

        # 1. Wait for current process to exit (up to 15 seconds)
        WAITED=0
        while kill -0 "$PID" 2>/dev/null; do
            if [ "$WAITED" -ge 30 ]; then
                break
            fi
            sleep 0.5
            WAITED=$((WAITED + 1))
        done

        # 2. Backup existing .app
        if [ -d "$TARGET_APP" ]; then
            if ! mv "$TARGET_APP" "$BACKUP_APP"; then
                rm -f "$SCRIPT_SELF"
                exit 1
            fi
        fi

        # 3. Move new .app into place (restore backup on failure)
        if ! mv "$STAGING_APP" "$TARGET_APP"; then
            if [ -d "$BACKUP_APP" ]; then
                mv "$BACKUP_APP" "$TARGET_APP" 2>/dev/null || true
            fi
            rm -rf "$STAGING_ROOT" "$SCRIPT_SELF"
            exit 1
        fi

        # 4. Clear quarantine and launch updated app
        xattr -cr "$TARGET_APP" 2>/dev/null || true
        open -n "$TARGET_APP" 2>/dev/null || true

        # 5. Cleanup backup & temporary files
        rm -rf "$BACKUP_APP" "$STAGING_ROOT" "$SCRIPT_SELF"
        exit 0
        """

        do {
            try scriptContent.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = [scriptURL.path]
            launcher.standardOutput = FileHandle.nullDevice
            launcher.standardError = FileHandle.nullDevice
            try launcher.run()

            NSApp.terminate(nil)
        } catch {
            try? fileManager.removeItem(at: scriptURL)
            state = .failed("アップデート適用スクリプトの起動に失敗しました: \(error.localizedDescription)")
        }
    }

    public func openReleasePage(_ info: ReleaseUpdateInfo) {
        NSWorkspace.shared.open(info.htmlURL)
    }

    // MARK: - Private Helpers

    private func selectZipAsset(from assets: [GitHubAssetDTO]) -> GitHubAssetDTO? {
        let zipAssets = assets.filter { $0.name.lowercased().hasSuffix(".zip") }
        guard !zipAssets.isEmpty else { return nil }

        let scored = zipAssets.sorted { lhs, rhs in
            assetPriorityScore(lhs.name) > assetPriorityScore(rhs.name)
        }
        return scored.first
    }

    private func assetPriorityScore(_ name: String) -> Int {
        let lower = name.lowercased()
        var score = 0
        if lower.contains("scripttracker") { score += 4 }
        if lower.contains("arm64") { score += 3 }
        if lower.contains("macos") { score += 2 }
        if lower.contains("latest") { score += 1 }
        return score
    }

    private func fetchManifestIfAvailable(from assets: [GitHubAssetDTO]) async -> UpdateManifestDTO? {
        guard let asset = assets.first(where: { $0.name.lowercased() == "update-manifest.json" }),
              let url = URL(string: asset.browserDownloadURL),
              AppVersionComparator.isAllowedDownloadURL(url)
        else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("ScriptTracker/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await session.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode)
        else {
            return nil
        }

        return try? JSONDecoder().decode(UpdateManifestDTO.self, from: data)
    }

    private func fetchSHA256FromSumsIfAvailable(
        from assets: [GitHubAssetDTO],
        matchingAsset assetName: String
    ) async -> String? {
        guard let asset = assets.first(where: { $0.name.lowercased() == "sha256sums.txt" }),
              let url = URL(string: asset.browserDownloadURL),
              AppVersionComparator.isAllowedDownloadURL(url)
        else {
            return nil
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("ScriptTracker/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await session.data(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              let text = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return AppVersionComparator.parseSHA256Sums(text, matchingAsset: assetName)
    }

    private func resolveVersion(manifest: UpdateManifestDTO?, tagName: String) -> String {
        if let manifestVersion = manifest?.version?.trimmingCharacters(in: .whitespacesAndNewlines),
           !manifestVersion.isEmpty {
            return manifestVersion
        }
        var cleanTag = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTag.hasPrefix("v") || cleanTag.hasPrefix("V") {
            cleanTag.removeFirst()
        }
        return cleanTag.isEmpty ? tagName : cleanTag
    }

    private func resolveCommitSHA(manifest: UpdateManifestDTO?, targetCommitish: String?) -> String? {
        if let manifestSHA = manifest?.commitSHA?.trimmingCharacters(in: .whitespacesAndNewlines),
           AppVersionComparator.isLikelyCommitSHA(manifestSHA) {
            return manifestSHA
        }
        if let target = targetCommitish?.trimmingCharacters(in: .whitespacesAndNewlines),
           AppVersionComparator.isLikelyCommitSHA(target) {
            return target
        }
        return nil
    }

    private func resolveExpectedSHA256(manifestSHA: String?, sumsSHA: String?) -> String? {
        if let sumsSHA, AppVersionComparator.isValidSHA256Hex(sumsSHA) {
            return sumsSHA.lowercased()
        }
        if let manifestSHA = manifestSHA?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           AppVersionComparator.isValidSHA256Hex(manifestSHA) {
            return manifestSHA
        }
        return nil
    }

    private func parseISO8601Date(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }

    private func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        if let direct = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return direct
        }

        for item in items {
            if let nested = try? fm.contentsOfDirectory(
                at: item,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ),
               let found = nested.first(where: { $0.pathExtension.lowercased() == "app" })
            {
                return found
            }
        }

        return nil
    }

    private struct ProcessOutput: Sendable {
        let terminationStatus: Int32
        let stdout: String
        let stderr: String
    }

    private nonisolated static func runProcess(
        executablePath: String,
        arguments: [String]
    ) async throws -> ProcessOutput {
        try await Task.detached(priority: .userInitiated) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executablePath)
            process.arguments = arguments

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            try process.run()
            let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            return ProcessOutput(
                terminationStatus: process.terminationStatus,
                stdout: String(data: stdoutData, encoding: .utf8) ?? "",
                stderr: String(data: stderrData, encoding: .utf8) ?? ""
            )
        }.value
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - DTOs

private struct GitHubReleaseDTO: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let targetCommitish: String?
    let publishedAt: String?
    let assets: [GitHubAssetDTO]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case targetCommitish = "target_commitish"
        case publishedAt = "published_at"
        case assets
    }
}

private struct GitHubAssetDTO: Decodable {
    let name: String
    let browserDownloadURL: String

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}

private struct UpdateManifestDTO: Decodable {
    let tag: String?
    let version: String?
    let buildNumberInt: Int?
    let buildNumberString: String?
    let commitSHA: String?
    let sha256: String?

    var resolvedBuildNumber: Int? {
        if let buildNumberInt { return buildNumberInt }
        if let buildNumberString { return Int(buildNumberString.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    enum CodingKeys: String, CodingKey {
        case tag
        case version
        case buildNumber
        case buildNumberSnake = "build_number"
        case commitSHA
        case commitSHASnake = "commit_sha"
        case sha256
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.tag = try container.decodeIfPresent(String.self, forKey: .tag)
        self.version = try container.decodeIfPresent(String.self, forKey: .version)
        if let intVal = (try? container.decodeIfPresent(Int.self, forKey: .buildNumberSnake))
            ?? (try? container.decodeIfPresent(Int.self, forKey: .buildNumber)) {
            self.buildNumberInt = intVal
            self.buildNumberString = nil
        } else {
            self.buildNumberInt = nil
            self.buildNumberString = (try? container.decodeIfPresent(String.self, forKey: .buildNumberSnake))
                ?? (try? container.decodeIfPresent(String.self, forKey: .buildNumber))
        }
        self.commitSHA = (try? container.decodeIfPresent(String.self, forKey: .commitSHASnake))
            ?? (try? container.decodeIfPresent(String.self, forKey: .commitSHA))
        self.sha256 = try container.decodeIfPresent(String.self, forKey: .sha256)
    }
}
