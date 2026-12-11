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

    private static let releaseSignatureRequirement = """
    identifier "com.rhara.ScriptTracker" and anchor apple generic and \
    certificate 1[field.1.2.840.113635.100.6.2.6] exists and \
    certificate leaf[field.1.2.840.113635.100.6.1.13] exists and \
    certificate leaf[subject.OU] = "FDKP7YY7G8"
    """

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
        case .checking, .downloading, .verifying, .readyToInstall, .installing:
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
            let assetName = "ScriptTracker-\(release.tagName)-arm64.zip"
            guard let zipAsset = release.assets.first(where: { $0.name == assetName }),
                  let downloadURL = releaseAssetURL(zipAsset, tag: release.tagName),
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

            let manifest = await fetchManifestIfAvailable(from: release, matchingAsset: assetName)

            let resolvedVersion = resolveVersion(manifest: manifest, tagName: release.tagName)
            let resolvedBuild = manifest?.resolvedBuildNumber
            let resolvedCommitSHA = resolveCommitSHA(manifest: manifest, targetCommitish: release.targetCommitish)
            var resolvedSHA256 = zipAsset.sha256 ?? manifest?.sha256?.lowercased()
            if resolvedSHA256.map(AppVersionComparator.isValidSHA256Hex) != true {
                resolvedSHA256 = await fetchSHA256FromSumsIfAvailable(from: release, matchingAsset: assetName)
            }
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

            guard info.expectedSHA256 != nil else {
                state = .failed("最新リリースのSHA-256を取得できませんでした。しばらくしてから再確認してください。")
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
        switch state {
        case .available:
            state = .idle
        case .readyToInstall(_, let appURL):
            try? FileManager.default.removeItem(at: Self.stagingRoot(for: appURL))
            state = .idle
        default:
            break
        }
    }

    // MARK: - Download & Verify

    public func downloadAndVerifyUpdate(_ info: ReleaseUpdateInfo) async {
        switch state {
        case .available, .failed:
            break
        default:
            return
        }

        guard info.downloadURL == releaseAssetURL(named: info.assetName, tag: info.tagName) else {
            state = .failed("許可されていないダウンロードURLが検出されたため、更新を中止しました。")
            return
        }
        guard let expectedSHA256 = info.expectedSHA256?.lowercased(),
              AppVersionComparator.isValidSHA256Hex(expectedSHA256) else {
            state = .failed("SHA-256を確認できないため、更新を中止しました。")
            return
        }

        let fileManager = FileManager.default
        let stagingRoot = fileManager.temporaryDirectory
            .appendingPathComponent("ScriptTrackerUpdate-\(UUID().uuidString)", isDirectory: true)
        let zipURL = stagingRoot.appendingPathComponent("update.zip")
        let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)

        var keepStaging = false
        defer {
            if !keepStaging {
                try? fileManager.removeItem(at: stagingRoot)
            }
        }

        do {
            try fileManager.createDirectory(
                at: stagingRoot, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
            try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: false)

            state = .downloading(progress: 0.0)

            var request = URLRequest(url: info.downloadURL)
            request.httpMethod = "GET"
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 300
            request.setValue("ScriptTracker/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (asyncBytes, response) = try await session.bytes(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                state = .failed("ダウンロード時に無効なサーバー応答を受信しました。")
                return
            }

            guard (200..<300).contains(httpResponse.statusCode) else {
                state = .failed("アップデートファイルのダウンロードに失敗しました（HTTP \(httpResponse.statusCode)）。")
                return
            }

            if let finalURL = httpResponse.url, !AppVersionComparator.isAllowedDownloadURL(finalURL) {
                state = .failed("リダイレクト先URLが許可ドメイン外のため、ダウンロードを中止しました。")
                return
            }

            guard fileManager.createFile(atPath: zipURL.path, contents: nil) else {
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

            guard computedSHA256 == expectedSHA256 else {
                state = .failed("ダウンロードファイルのSHA-256ハッシュが一致しません。")
                return
            }

            let dittoResult = try await Self.runProcess(
                executablePath: "/usr/bin/ditto",
                arguments: ["-x", "-k", zipURL.path, extractDir.path]
            )
            guard dittoResult.terminationStatus == 0 else {
                let detail = dittoResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                state = .failed("アップデートアーカイブの展開に失敗しました\(detail.isEmpty ? "" : ": \(detail)")。")
                return
            }

            let appURL = extractDir.appendingPathComponent("ScriptTracker.app", isDirectory: true)
            guard let updatedBundle = Bundle(url: appURL),
                  let identifier = bundle.bundleIdentifier,
                  updatedBundle.bundleIdentifier == identifier,
                  updatedBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == info.version,
                  info.buildNumber == nil || (updatedBundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String).flatMap(Int.init) == info.buildNumber
            else {
                state = .failed("展開されたアプリの識別子またはバージョンがリリース情報と一致しません。")
                return
            }

            let codesignResult = try await Self.runProcess(
                executablePath: "/usr/bin/codesign",
                arguments: ["--verify", "--deep", "--strict", "-R=\(Self.releaseSignatureRequirement)", appURL.path]
            )
            guard codesignResult.terminationStatus == 0 else {
                let detail = codesignResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                state = .failed("アプリケーションのコード署名検証に失敗しました\(detail.isEmpty ? "" : ": \(detail)")。")
                return
            }

            try? fileManager.removeItem(at: zipURL)
            keepStaging = true
            state = .readyToInstall(info, stagingAppURL: appURL)
        } catch is CancellationError {
            state = .idle
        } catch {
            state = .failed("アップデートのダウンロードまたは検証に失敗しました: \(error.localizedDescription)")
        }
    }

    // MARK: - Install & Relaunch

    public func installAndRelaunch() {
        if scheduleInstallation(relaunch: true) {
            NSApp.terminate(nil)
        }
    }

    func prepareForQuit(installUpdate: Bool) {
        guard case .readyToInstall(_, let stagingAppURL) = state else { return }
        if installUpdate, scheduleInstallation(relaunch: false) {
            return
        }
        try? FileManager.default.removeItem(at: Self.stagingRoot(for: stagingAppURL))
    }

    private func scheduleInstallation(relaunch: Bool) -> Bool {
        guard case .readyToInstall(_, let stagingAppURL) = state else { return false }
        let currentAppURL = bundle.bundleURL
        guard currentAppURL.pathExtension.lowercased() == "app" else {
            state = .failed(".appバンドルとして起動していないため自動置換できません。GitHub Releasesから手動更新してください。")
            return false
        }

        let stagingRootURL = Self.stagingRoot(for: stagingAppURL)
        let fileManager = FileManager.default
        let parentDirectoryURL = currentAppURL.deletingLastPathComponent()
        guard fileManager.isWritableFile(atPath: parentDirectoryURL.path),
              fileManager.isWritableFile(atPath: currentAppURL.path) else {
            try? fileManager.removeItem(at: stagingRootURL)
            state = .failed("アプリのインストール先に書き込めません。書き込み可能なフォルダへアプリを移動するか、GitHub Releasesから手動更新してください。")
            return false
        }

        let scriptURL = stagingRootURL.appendingPathComponent("install.sh")
        do {
            try Self.installScript.write(to: scriptURL, atomically: true, encoding: .utf8)

            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = [
                scriptURL.path,
                String(ProcessInfo.processInfo.processIdentifier),
                currentAppURL.path,
                stagingAppURL.path,
                stagingRootURL.path,
                relaunch ? "1" : "0",
                Self.releaseSignatureRequirement,
            ]
            launcher.standardOutput = FileHandle.nullDevice
            launcher.standardError = FileHandle.nullDevice
            try launcher.run()
            state = .installing
            return true
        } catch {
            try? fileManager.removeItem(at: stagingRootURL)
            state = .failed("アップデート適用スクリプトの起動に失敗しました: \(error.localizedDescription)")
            return false
        }
    }

    private static let installScript = """
    set -eu
    pid=$1
    target=$2
    staged=$3
    staging_root=$4
    relaunch=$5
    requirement=$6
    transaction=
    trap '
        if [ -n "$transaction" ] && [ ! -e "$transaction/previous.app" ]; then
            /bin/rm -rf "$transaction"
        fi
        /bin/rm -rf "$staging_root"
    ' EXIT

    attempts=0
    while kill -0 "$pid" 2>/dev/null; do
        [ "$attempts" -lt 120 ] || exit 1
        sleep 0.5
        attempts=$((attempts + 1))
    done

    # Copy to the destination volume before touching the installed app.
    transaction=$(/usr/bin/mktemp -d "${target%/*}/.ScriptTrackerUpdate.XXXXXXXX")
    incoming="$transaction/incoming.app"
    previous="$transaction/previous.app"
    if /usr/bin/ditto "$staged" "$incoming" &&
        /usr/bin/codesign --verify --deep --strict "-R=$requirement" "$incoming" &&
        /bin/mv "$target" "$previous"; then
        if /bin/mv "$incoming" "$target"; then
            if [ "$relaunch" = 0 ] || /usr/bin/open -n "$target"; then
                /bin/rm -rf "$previous"
                exit 0
            fi
            /bin/mv "$target" "$incoming" || exit 1
        fi
        /bin/mv "$previous" "$target" || exit 1
    fi
    if [ "$relaunch" = 1 ]; then
        /usr/bin/open -n "$target"
    fi
    exit 1
    """

    private static func stagingRoot(for appURL: URL) -> URL {
        appURL.deletingLastPathComponent().deletingLastPathComponent()
    }

    public func openReleasePage(_ info: ReleaseUpdateInfo) {
        NSWorkspace.shared.open(info.htmlURL)
    }

    // MARK: - Private Helpers

    private func releaseAssetURL(named assetName: String, tag: String) -> URL? {
        let path = "/\(repoOwner)/\(repoName)/releases/download/\(tag)/\(assetName)"
        return URL(string: "https://github.com\(path)")
    }

    private func releaseAssetURL(_ asset: GitHubAssetDTO, tag: String) -> URL? {
        guard let url = URL(string: asset.browserDownloadURL),
              url == releaseAssetURL(named: asset.name, tag: tag) else { return nil }
        return url
    }

    private func fetchManifestIfAvailable(
        from release: GitHubReleaseDTO,
        matchingAsset assetName: String
    ) async -> UpdateManifestDTO? {
        guard let data = await fetchReleaseAsset(named: "update-manifest.json", from: release),
              let manifest = try? JSONDecoder().decode(UpdateManifestDTO.self, from: data),
              manifest.tag == nil || manifest.tag == release.tagName,
              manifest.assetName == nil || manifest.assetName == assetName else {
            return nil
        }
        return manifest
    }

    private func fetchSHA256FromSumsIfAvailable(
        from release: GitHubReleaseDTO,
        matchingAsset assetName: String
    ) async -> String? {
        guard let data = await fetchReleaseAsset(named: "SHA256SUMS.txt", from: release),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return AppVersionComparator.parseSHA256Sums(text, matchingAsset: assetName)
    }

    private func fetchReleaseAsset(named name: String, from release: GitHubReleaseDTO) async -> Data? {
        guard let asset = release.assets.first(where: { $0.name == name }),
              let url = releaseAssetURL(asset, tag: release.tagName)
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
              let finalURL = httpResponse.url,
              AppVersionComparator.isAllowedDownloadURL(finalURL)
        else {
            return nil
        }

        return data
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

    private struct ProcessOutput: Sendable {
        let terminationStatus: Int32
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

            let stderrPipe = Pipe()
            process.standardOutput = FileHandle.nullDevice
            process.standardError = stderrPipe

            try process.run()
            let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()

            return ProcessOutput(
                terminationStatus: process.terminationStatus,
                stderr: String(data: stderrData, encoding: .utf8) ?? ""
            )
        }.value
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
    let digest: String?

    var sha256: String? {
        guard let digest = digest?.lowercased(), digest.hasPrefix("sha256:") else { return nil }
        let hash = String(digest.dropFirst("sha256:".count))
        return AppVersionComparator.isValidSHA256Hex(hash) ? hash : nil
    }

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case digest
    }
}

private struct UpdateManifestDTO: Decodable {
    let tag: String?
    let version: String?
    let buildNumberInt: Int?
    let buildNumberString: String?
    let commitSHA: String?
    let sha256: String?
    let assetName: String?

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
        case assetName = "asset_name"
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
        self.assetName = try container.decodeIfPresent(String.self, forKey: .assetName)
    }
}
