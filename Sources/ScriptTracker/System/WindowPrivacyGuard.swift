import AppKit
import Combine
import CoreGraphics
import SwiftUI

/// 画面共有・録画からのウィンドウ保護状態を表す検証レポート。
public struct WindowPrivacyReport: Equatable, Sendable {
    public let totalVisibleWindows: Int
    public let protectedWindowCount: Int
    public let exposedWindowTitles: [String]
    public let verifiedByWindowServer: Bool

    public init(
        totalVisibleWindows: Int,
        protectedWindowCount: Int,
        exposedWindowTitles: [String],
        verifiedByWindowServer: Bool
    ) {
        self.totalVisibleWindows = totalVisibleWindows
        self.protectedWindowCount = protectedWindowCount
        self.exposedWindowTitles = exposedWindowTitles
        self.verifiedByWindowServer = verifiedByWindowServer
    }

    public var isFullyProtected: Bool {
        exposedWindowTitles.isEmpty
            && protectedWindowCount == totalVisibleWindows
            && verifiedByWindowServer
    }

    public var summaryText: String {
        if totalVisibleWindows == 0 {
            return verifiedByWindowServer
                ? "可視ウィンドウなし（画面共有保護待機中）"
                : "WindowServer 検証に失敗しました"
        }

        if isFullyProtected {
            return "画面共有・録画から保護中（\(protectedWindowCount)/\(totalVisibleWindows) ウィンドウ検証済み）"
        }

        if !exposedWindowTitles.isEmpty {
            let titles = exposedWindowTitles.joined(separator: ", ")
            return "未保護ウィンドウを検出（\(protectedWindowCount)/\(totalVisibleWindows) 保護済み / 露出: \(titles)）"
        }

        return "WindowServer 検証未達（\(protectedWindowCount)/\(totalVisibleWindows) 設定済み）"
    }
}

/// アプリ内の全 NSWindow（メインウィンドウ・HUD・シート・設定ウィンドウ含む）に対して
/// `sharingType = .none` と `isRestorable = false` の適用・WindowServer 実測検証を一元管理するガード。
@MainActor
public final class WindowPrivacyGuard: ObservableObject {
    @Published public private(set) var isProtectionEnabled: Bool = true
    @Published public private(set) var lastReport: WindowPrivacyReport

    private let observerBag = NotificationTokenBag()

    public init(enabled: Bool = true) {
        self.isProtectionEnabled = enabled
        self.lastReport = WindowPrivacyReport(
            totalVisibleWindows: 0,
            protectedWindowCount: 0,
            exposedWindowTitles: [],
            verifiedByWindowServer: true
        )
        registerWindowLifecycleObservers()
        enforceAllAppWindows()
    }

    deinit {
        observerBag.removeAll()
    }

    public func setProtectionEnabled(_ enabled: Bool) {
        isProtectionEnabled = enabled
        enforceAllAppWindows()
    }

    public func apply(to window: NSWindow) {
        var visited = Set<ObjectIdentifier>()
        applyRecursively(to: window, visited: &visited)
    }

    public func enforceAllAppWindows() {
        let windows = NSApp?.windows ?? []
        var visited = Set<ObjectIdentifier>()
        for window in windows {
            applyRecursively(to: window, visited: &visited)
        }
        verify()
    }

    @discardableResult
    public func verify() -> WindowPrivacyReport {
        let visibleWindows = collectVisibleWindows()
        var protectedCount = 0
        var exposedTitles: [String] = []

        for window in visibleWindows {
            if window.sharingType == .none {
                protectedCount += 1
            } else {
                exposedTitles.append(Self.displayTitle(for: window))
            }
        }

        let verifiedByServer = isProtectionEnabled ? verifyWithWindowServer() : false
        let report = WindowPrivacyReport(
            totalVisibleWindows: visibleWindows.count,
            protectedWindowCount: protectedCount,
            exposedWindowTitles: exposedTitles,
            verifiedByWindowServer: verifiedByServer
        )

        if lastReport != report {
            lastReport = report
        }
        return report
    }

    private func applyRecursively(to window: NSWindow, visited: inout Set<ObjectIdentifier>) {
        let identifier = ObjectIdentifier(window)
        guard visited.insert(identifier).inserted else { return }

        let targetSharingType: NSWindow.SharingType = isProtectionEnabled ? .none : .readOnly
        if window.sharingType != targetSharingType {
            window.sharingType = targetSharingType
        }
        if window.isRestorable {
            window.isRestorable = false
        }

        if let children = window.childWindows {
            for child in children {
                applyRecursively(to: child, visited: &visited)
            }
        }
    }

    private func collectVisibleWindows() -> [NSWindow] {
        let rootWindows = NSApp?.windows ?? []
        var visited = Set<ObjectIdentifier>()
        var result: [NSWindow] = []

        func visit(_ window: NSWindow) {
            let identifier = ObjectIdentifier(window)
            guard visited.insert(identifier).inserted else { return }
            if window.isVisible && window.windowNumber > 0 {
                result.append(window)
            }
            if let children = window.childWindows {
                for child in children { visit(child) }
            }
        }

        for window in rootWindows { visit(window) }
        return result
    }

    private func verifyWithWindowServer() -> Bool {
        guard let rawList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            return false
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let expectedNoneState = Int(CGWindowSharingType.none.rawValue)

        for info in rawList {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == currentPID else { continue }

            let isOnscreen = (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? true
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            guard isOnscreen && alpha > 0.0 else { continue }

            guard let sharingState = (info[kCGWindowSharingState as String] as? NSNumber)?.intValue else {
                return false
            }
            if sharingState != expectedNoneState {
                return false
            }
        }
        return true
    }

    private func registerWindowLifecycleObservers() {
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didChangeOcclusionStateNotification
        ]

        for name in names {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let window = notification.object as? NSWindow {
                        self.apply(to: window)
                    }
                    self.verify()
                }
            }
            observerBag.add(token)
        }
    }

    private static func displayTitle(for window: NSWindow) -> String {
        let trimmed = window.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? String(describing: type(of: window)) : trimmed
    }
}

private final class NotificationTokenBag: @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    func add(_ token: NSObjectProtocol) {
        lock.lock()
        tokens.append(token)
        lock.unlock()
    }

    func removeAll() {
        lock.lock()
        let current = tokens
        tokens.removeAll()
        lock.unlock()
        for token in current {
            NotificationCenter.default.removeObserver(token)
        }
    }

    deinit {
        removeAll()
    }
}

public struct WindowPrivacyModifier: ViewModifier {
    @ObservedObject private var privacyGuard: WindowPrivacyGuard

    public init(privacyGuard: WindowPrivacyGuard) {
        self._privacyGuard = ObservedObject(wrappedValue: privacyGuard)
    }

    public func body(content: Content) -> some View {
        content.background(
            WindowPrivacyAnchorView(
                privacyGuard: privacyGuard,
                isProtectionEnabled: privacyGuard.isProtectionEnabled
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
    }
}

public extension View {
    func enforceWindowPrivacy(guard privacyGuard: WindowPrivacyGuard) -> some View {
        modifier(WindowPrivacyModifier(privacyGuard: privacyGuard))
    }
}

private struct WindowPrivacyAnchorView: NSViewRepresentable {
    let privacyGuard: WindowPrivacyGuard
    let isProtectionEnabled: Bool

    func makeNSView(context: Context) -> WindowPrivacyObserverNSView {
        let view = WindowPrivacyObserverNSView()
        view.onWindowAttach = { [weak privacyGuard] window in
            guard let privacyGuard else { return }
            privacyGuard.apply(to: window)
            privacyGuard.verify()
        }
        return view
    }

    func updateNSView(_ nsView: WindowPrivacyObserverNSView, context: Context) {
        _ = isProtectionEnabled
        nsView.onWindowAttach = { [weak privacyGuard] window in
            guard let privacyGuard else { return }
            privacyGuard.apply(to: window)
            privacyGuard.verify()
        }
        if let window = nsView.window {
            privacyGuard.apply(to: window)
            privacyGuard.verify()
        }
    }
}

private final class WindowPrivacyObserverNSView: NSView {
    var onWindowAttach: ((NSWindow) -> Void)?
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        onWindowAttach?(window)
    }
}
