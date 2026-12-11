#!/usr/bin/env swift

import Foundation

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let updaterSource = rootDir.appendingPathComponent("Sources/ScriptTracker/System/AppUpdateManager.swift").path

let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("scripttracker-updater-tests-\(UUID().uuidString)", isDirectory: true)
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

let driverURL = tmpDir.appendingPathComponent("main.swift")
let binaryURL = tmpDir.appendingPathComponent("updater_tests")

let driverCode = """
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \\(message)\\n", stderr)
        exit(1)
    }
}

func makeURL(scheme: String, host: String, path: String) -> URL {
    var c = URLComponents()
    c.scheme = scheme
    c.host = host
    c.path = path
    return c.url!
}

@MainActor
func runTests() {
    // 1. SemVer parsing
    expect(AppVersionComparator.parseSemVer("v1.2.3") == [1, 2, 3], "parseSemVer v1.2.3")
    expect(AppVersionComparator.parseSemVer("2.0") == [2, 0], "parseSemVer 2.0")
    expect(AppVersionComparator.parseSemVer("1.0.12-beta.1") == [1, 0, 12], "parseSemVer prerelease")
    expect(AppVersionComparator.parseSemVer("invalid") == [0], "parseSemVer invalid")

    // 2. SemVer comparison
    expect(AppVersionComparator.isNewer(remoteVersion: "1.0.1", currentVersion: "1.0.0"), "1.0.1 > 1.0.0")
    expect(AppVersionComparator.isNewer(remoteVersion: "1.1.0", currentVersion: "1.0.9"), "1.1.0 > 1.0.9")
    expect(AppVersionComparator.isNewer(remoteVersion: "2.0.0", currentVersion: "1.9.9"), "2.0.0 > 1.9.9")
    expect(!AppVersionComparator.isNewer(remoteVersion: "1.0.0", currentVersion: "1.0.0"), "1.0.0 == 1.0.0")
    expect(!AppVersionComparator.isNewer(remoteVersion: "0.9.9", currentVersion: "1.0.0"), "0.9.9 < 1.0.0")

    // 3. Build number tie-breaker
    expect(
        AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 42,
            remoteCommitSHA: nil,
            currentVersion: "1.0.0",
            currentBuild: 41,
            currentCommitSHA: nil
        ),
        "Higher build number must be newer"
    )
    expect(
        !AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 40,
            remoteCommitSHA: nil,
            currentVersion: "1.0.0",
            currentBuild: 41,
            currentCommitSHA: nil
        ),
        "Lower build number must not be newer"
    )

    // 4. Commit SHA tie-breaker (7-char prefix match vs mismatch)
    expect(
        AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 41,
            remoteCommitSHA: "abcdef1234567",
            currentVersion: "1.0.0",
            currentBuild: 41,
            currentCommitSHA: "9999999"
        ),
        "Different commit SHA must be treated as newer"
    )
    expect(
        !AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 41,
            remoteCommitSHA: "abcdef1234567",
            currentVersion: "1.0.0",
            currentBuild: 41,
            currentCommitSHA: "abcdef1"
        ),
        "Matching 7-char commit SHA prefix must not be newer"
    )

    // 5. SHA256SUMS.txt parsing
    let validHash = String(repeating: "a", count: 64)
    let otherHash = String(repeating: "b", count: 64)
    let sumsText = \"\"\"
    \\(otherHash)  OtherAsset.zip
    \\(validHash.uppercased())  ScriptTracker-v1.0.5-arm64.zip
    \"\"\"
    expect(
        AppVersionComparator.parseSHA256Sums(sumsText, matchingAsset: "ScriptTracker-v1.0.5-arm64.zip") == validHash,
        "parseSHA256Sums must match asset and lowercase hash"
    )
    let asteriskSums = "\\(validHash) *ScriptTracker-v1.0.5-arm64.zip"
    expect(
        AppVersionComparator.parseSHA256Sums(asteriskSums, matchingAsset: "ScriptTracker-v1.0.5-arm64.zip") == validHash,
        "parseSHA256Sums must support asterisk format"
    )
    expect(
        AppVersionComparator.parseSHA256Sums(sumsText, matchingAsset: "Missing.zip") == nil,
        "parseSHA256Sums must return nil when asset missing"
    )
    expect(
        AppVersionComparator.parseSHA256Sums("short_hash  ScriptTracker-v1.0.5-arm64.zip", matchingAsset: "ScriptTracker-v1.0.5-arm64.zip") == nil,
        "parseSHA256Sums must reject invalid hash length"
    )

    // 6. Allowed download URL allowlist
    let allowedURLs = [
        makeURL(scheme: "https", host: "github.com", path: "/HR0101/ScriptTracker/releases/download/v1.0.1/ScriptTracker-v1.0.1-arm64.zip"),
        makeURL(scheme: "https", host: "objects.githubusercontent.com", path: "/github-production-release-asset/12345"),
        makeURL(scheme: "https", host: "release-assets.githubusercontent.com", path: "/asset.zip"),
        makeURL(scheme: "https", host: "api.github.com", path: "/repos/HR0101/ScriptTracker/releases/latest")
    ]
    for url in allowedURLs {
        expect(AppVersionComparator.isAllowedDownloadURL(url), "Should allow \\(url.absoluteString)")
    }

    let rejectedURLs = [
        makeURL(scheme: "http", host: "github.com", path: "/HR0101/ScriptTracker/releases/download/v1.0.1/a.zip"),
        makeURL(scheme: "https", host: "untrusted.example.org", path: "/ScriptTracker.zip"),
        makeURL(scheme: "https", host: "github.com.example.org", path: "/ScriptTracker.zip"),
        makeURL(scheme: "ftp", host: "github.com", path: "/ScriptTracker.zip")
    ]
    for url in rejectedURLs {
        expect(!AppVersionComparator.isAllowedDownloadURL(url), "Should reject \\(url.absoluteString)")
    }

    // 7. AppUpdateManager initial state & dismissAvailableBanner
    let manager = AppUpdateManager()
    expect(manager.state == .idle, "Manager should start in .idle")
    expect(!manager.isShowingUpdateSheet, "Update sheet should start hidden")
    manager.dismissAvailableBanner()
    expect(manager.state == .idle, "dismissAvailableBanner from idle stays idle")

    print("ALL_APP_UPDATER_TESTS_PASSED (7/7 groups)")
}

MainActor.assumeIsolated {
    runTests()
}
"""

try driverCode.write(to: driverURL, atomically: true, encoding: .utf8)

let compile = Process()
compile.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
compile.arguments = [updaterSource, driverURL.path, "-o", binaryURL.path]
try compile.run()
compile.waitUntilExit()
if compile.terminationStatus != 0 {
    fputs("Failed to compile app updater tests\\n", stderr)
    exit(compile.terminationStatus)
}

let run = Process()
run.executableURL = binaryURL
try run.run()
run.waitUntilExit()
exit(run.terminationStatus)
