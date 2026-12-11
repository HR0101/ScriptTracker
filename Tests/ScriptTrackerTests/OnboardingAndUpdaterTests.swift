import CoreGraphics
import Foundation
import Testing
@testable import ScriptTracker

@Suite("Onboarding Tutorial & Auto-Updater Tests")
struct OnboardingAndUpdaterTests {

    @MainActor
    @Test("TutorialStep.defaultSteps covers all 8 TutorialAnchorID cases 1-to-1")
    func tutorialStepsCoverAllAnchors() {
        let allAnchors = TutorialAnchorID.allCases
        let steps = TutorialStep.defaultSteps
        #expect(allAnchors.count == 8)
        #expect(steps.count == 8)
        #expect(Set(steps.map(\.id)) == Set(allAnchors))
        for (idx, step) in steps.enumerated() {
            #expect(step.stepNumber == idx + 1)
            #expect(!step.title.isEmpty)
            #expect(!step.description.isEmpty)
        }
    }

    @MainActor
    @Test("OnboardingTutorialController transitions, completion, and replay")
    func tutorialControllerLifecycle() {
        let controller = OnboardingTutorialController()
        #expect(!controller.isPresented)
        #expect(controller.currentStepIndex == 0)

        controller.startIfNeeded(hasCompleted: true)
        #expect(!controller.isPresented)

        controller.startIfNeeded(hasCompleted: false)
        #expect(controller.isPresented)
        #expect(controller.isFirstStep)

        var finishCount = 0
        controller.onCompleteOrSkip = { finishCount += 1 }

        controller.previous()
        #expect(controller.currentStepIndex == 0)

        for expected in 1..<8 {
            controller.next()
            #expect(controller.currentStepIndex == expected)
        }
        #expect(controller.isLastStep)
        controller.next()
        #expect(!controller.isPresented)
        #expect(finishCount == 1)

        controller.startTour()
        #expect(controller.isPresented)
        #expect(controller.currentStepIndex == 0)
        controller.skip()
        #expect(!controller.isPresented)
        #expect(finishCount == 2)
    }

    @Test("TutorialPopoverLayout keeps card inside container bounds")
    func tutorialPopoverLayoutClamping() {
        let container = CGRect(x: 0, y: 0, width: 1000, height: 640)
        let sidebarTarget = CGRect(x: 12, y: 560, width: 240, height: 34)
        let placement = TutorialPopoverLayout.computePlacement(
            targetRect: sidebarTarget,
            containerSize: container.size,
            preferredEdge: .trailing,
            cardSize: CGSize(width: TutorialPopoverLayout.cardWidth, height: 200)
        )
        #expect(placement.cardFrame.minX >= TutorialPopoverLayout.safeEdgeInset - 1)
        #expect(placement.cardFrame.minY >= TutorialPopoverLayout.safeEdgeInset - 1)
        #expect(placement.cardFrame.maxX <= container.width - TutorialPopoverLayout.safeEdgeInset + 1)
        #expect(placement.cardFrame.maxY <= container.height - TutorialPopoverLayout.safeEdgeInset + 1)
    }

    @Test("AppVersionComparator SemVer, build number, and commit SHA comparison")
    func versionComparison() {
        #expect(AppVersionComparator.isNewer(remoteVersion: "1.0.1", currentVersion: "1.0.0"))
        #expect(AppVersionComparator.isNewer(remoteVersion: "1.2.0", currentVersion: "1.1.9"))
        #expect(!AppVersionComparator.isNewer(remoteVersion: "1.0.0", currentVersion: "1.0.0"))
        #expect(!AppVersionComparator.isNewer(remoteVersion: "0.9.9", currentVersion: "1.0.0"))

        #expect(AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 12,
            remoteCommitSHA: nil,
            currentVersion: "1.0.0",
            currentBuild: 11,
            currentCommitSHA: nil
        ))
        #expect(AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 12,
            remoteCommitSHA: "abcdef1234567",
            currentVersion: "1.0.0",
            currentBuild: 12,
            currentCommitSHA: "1234567"
        ))
        #expect(!AppVersionComparator.isNewer(
            remoteVersion: "1.0.0",
            remoteBuild: 12,
            remoteCommitSHA: "abcdef1234567",
            currentVersion: "1.0.0",
            currentBuild: 12,
            currentCommitSHA: "abcdef1"
        ))
    }

    @Test("AppVersionComparator parses SHA256SUMS and enforces HTTPS GitHub allowlist")
    func checksumAndURLValidation() {
        let hash = String(repeating: "f", count: 64)
        let sums = "\(hash.uppercased())  ScriptTracker-v1.0.2-arm64.zip\n"
        #expect(AppVersionComparator.parseSHA256Sums(sums, matchingAsset: "ScriptTracker-v1.0.2-arm64.zip") == hash)
        #expect(AppVersionComparator.parseSHA256Sums(sums, matchingAsset: "Other.zip") == nil)

        var ok = URLComponents()
        ok.scheme = "https"
        ok.host = "github.com"
        ok.path = "/HR0101/ScriptTracker/releases/download/v1.0.2/ScriptTracker-v1.0.2-arm64.zip"
        #expect(AppVersionComparator.isAllowedDownloadURL(ok.url!))

        var badScheme = ok
        badScheme.scheme = "http"
        #expect(!AppVersionComparator.isAllowedDownloadURL(badScheme.url!))

        var badHost = ok
        badHost.host = "example.org"
        #expect(!AppVersionComparator.isAllowedDownloadURL(badHost.url!))
    }

    @MainActor
    @Test("Update check requires a digest or a published checksum for the matching archive", arguments: [true, false])
    func updateRequiresChecksum(publishedDigest: Bool) async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let repo = publishedDigest ? "ReleaseWithDigest" : "ReleaseWithoutDigest"
        let manager = AppUpdateManager(repoName: repo, session: session)
        manager.currentVersion = "1.0.0"

        await manager.checkForUpdates(userInitiated: true)

        switch manager.state {
        case .available(let info):
            #expect(publishedDigest)
            #expect(info.expectedSHA256 == String(repeating: "a", count: 64))
            #expect(info.assetName == "ScriptTracker-v1.1.0-arm64.zip")
        case .failed(let message):
            #expect(!publishedDigest)
            #expect(message.contains("SHA-256"))
        default:
            Issue.record("Unexpected update state: \(manager.state)")
        }
    }

    @MainActor
    @Test("AppSettings persists tutorial and updater preferences without resetting tutorial completion")
    func appSettingsPersistence() {
        let suiteName = "com.rhara.ScriptTracker.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(userDefaults: defaults, loadCredential: { _, _ in "" })
        #expect(!settings.hasCompletedOnboardingTutorial)
        #expect(settings.autoCheckForUpdates)
        #expect(!settings.installUpdatesOnQuit)
        #expect(settings.skippedUpdateTag.isEmpty)

        settings.hasCompletedOnboardingTutorial = true
        settings.autoCheckForUpdates = false
        settings.installUpdatesOnQuit = true
        settings.skippedUpdateTag = "v1.0.9"

        let reloaded = AppSettings(userDefaults: defaults, loadCredential: { _, _ in "" })
        #expect(reloaded.hasCompletedOnboardingTutorial)
        #expect(!reloaded.autoCheckForUpdates)
        #expect(reloaded.installUpdatesOnQuit)
        #expect(reloaded.skippedUpdateTag == "v1.0.9")

        reloaded.resetToDefaults()
        #expect(reloaded.hasCompletedOnboardingTutorial)
        #expect(reloaded.autoCheckForUpdates)
        #expect(!reloaded.installUpdatesOnQuit)
        #expect(reloaded.skippedUpdateTag.isEmpty)
    }
}

private final class ReleaseFixtureProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let requestURL = request.url else { return }
        let repo = requestURL.pathComponents[3]
        let releaseURL = "https://github.com/HR0101/\(repo)/releases"
        let archive = "ScriptTracker-v1.1.0-arm64.zip"
        var asset = [
            "name": archive,
            "browser_download_url": "\(releaseURL)/download/v1.1.0/\(archive)",
        ]
        if repo == "ReleaseWithDigest" {
            asset["digest"] = "sha256:" + String(repeating: "a", count: 64)
        }
        let payload: [String: Any] = [
            "tag_name": "v1.1.0",
            "html_url": "\(releaseURL)/tag/v1.1.0",
            "assets": [asset],
        ]
        let response = HTTPURLResponse(url: requestURL, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: payload))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
