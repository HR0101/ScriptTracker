import AppKit
import ApplicationServices
import Combine
import Foundation
import os

@MainActor
public final class PresentationDirectorService: ObservableObject {
    @Published public private(set) var isGlobalMonitorActive: Bool = false
    @Published public private(set) var isLocalMonitorActive: Bool = false
    @Published public private(set) var isAccessibilityTrusted: Bool = false
    @Published public private(set) var lastTriggeredAction: String?

    public var onToggleListening: (() -> Void)?
    public var onNextSentence: (() -> Void)?
    public var onPreviousSentence: (() -> Void)?
    public var onJumpToNextSlideCue: (() -> Void)?
    public var onToggleQADrawer: (() -> Void)?
    public var onTogglePanicHideHUD: (() -> Void)?
    public var onManualStepForward: (() -> Void)?
    public var onManualStepBackward: (() -> Void)?
    public var onManualSpaceAction: (() -> Void)?
    public var onManualUndoAction: (() -> Void)?
    public var isManualFallbackEnabled: (() -> Bool)?

    private struct MonitorTokenBox: @unchecked Sendable {
        let token: Any
    }

    private enum HotkeyCode {
        static let keyH: UInt16 = 4
        static let keyQ: UInt16 = 12
        static let space: UInt16 = 49
        static let backspace: UInt16 = 51
        static let leftArrow: UInt16 = 123
        static let rightArrow: UInt16 = 124
        static let downArrow: UInt16 = 125
        static let upArrow: UInt16 = 126
    }

    private enum PresentationApp: String, Sendable {
        case keynote = "Keynote"
        case powerPoint = "Microsoft PowerPoint"

        var bundleIdentifier: String {
            switch self {
            case .keynote: return "com.apple.iWork.Keynote"
            case .powerPoint: return "com.microsoft.Powerpoint"
            }
        }

        var advanceScript: String {
            switch self {
            case .keynote:
                return #"tell application "Keynote" to show next"#
            case .powerPoint:
                return """
                tell application "Microsoft PowerPoint"
                    go to next slide slide show view of slide show window 1
                end tell
                """
            }
        }
    }

    private actor SlideScriptExecutor {
        func executeAdvance(for app: PresentationApp) -> String? {
            guard let script = NSAppleScript(source: app.advanceScript) else {
                return "AppleScript initialization failed"
            }
            var errorInfo: NSDictionary?
            script.executeAndReturnError(&errorInfo)
            if let errorInfo {
                return (errorInfo[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
            }
            return nil
        }
    }

    private static let accessibilitySettingsURLString =
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    private static let slideCooldownDuration: Duration = .milliseconds(1500)
    private static let slideDebounceGraceDuration: Duration = .milliseconds(400)
    private static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    private nonisolated let monitorStorage = OSAllocatedUnfairLock<MonitorTokenBox?>(initialState: nil)
    private nonisolated let localMonitorStorage = OSAllocatedUnfairLock<MonitorTokenBox?>(initialState: nil)
    private nonisolated let pendingSlideTaskStorage = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    private let scriptExecutor = SlideScriptExecutor()
    private let clock = ContinuousClock()

    private var triggeredSentenceIDs: Set<Int> = []
    private var pendingSentenceID: Int?
    private var lastSlideAdvanceInstant: ContinuousClock.Instant?

    public init() {
        self.isAccessibilityTrusted = AXIsProcessTrusted()
    }

    deinit {
        let monitorBox = monitorStorage.withLock { current -> MonitorTokenBox? in
            let existing = current; current = nil; return existing
        }
        let localBox = localMonitorStorage.withLock { current -> MonitorTokenBox? in
            let existing = current; current = nil; return existing
        }
        let pendingTask = pendingSlideTaskStorage.withLock { current -> Task<Void, Never>? in
            let existing = current; current = nil; return existing
        }
        pendingTask?.cancel()

        let removeMonitors = {
            if let monitorBox { NSEvent.removeMonitor(monitorBox.token) }
            if let localBox { NSEvent.removeMonitor(localBox.token) }
        }
        if Thread.isMainThread {
            removeMonitors()
        } else {
            DispatchQueue.main.async { removeMonitors() }
        }
    }

    @discardableResult
    public func refreshAccessibilityTrust() -> Bool {
        let trusted = AXIsProcessTrusted()
        isAccessibilityTrusted = trusted
        return trusted
    }

    public func openAccessibilitySettings() {
        guard let url = URL(string: Self.accessibilitySettingsURLString) else { return }
        NSWorkspace.shared.open(url)
    }

    public func startGlobalMonitoring() {
        let alreadyActive = monitorStorage.withLock { $0 != nil }
        if alreadyActive {
            isGlobalMonitorActive = true
            return
        }

        guard refreshAccessibilityTrust() else {
            isGlobalMonitorActive = false
            return
        }

        let token = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifierRawValue = event.modifierFlags.rawValue
            Task { @MainActor [weak self] in
                self?.handleGlobalKeyDown(
                    keyCode: keyCode,
                    modifierFlags: NSEvent.ModifierFlags(rawValue: modifierRawValue)
                )
            }
        }

        guard let token else {
            isGlobalMonitorActive = false
            return
        }

        monitorStorage.withLock { $0 = MonitorTokenBox(token: token) }
        isGlobalMonitorActive = true
    }

    public func stopGlobalMonitoring() {
        let monitorBox = monitorStorage.withLock { current -> MonitorTokenBox? in
            let existing = current
            current = nil
            return existing
        }
        if let monitorBox {
            NSEvent.removeMonitor(monitorBox.token)
        }
        isGlobalMonitorActive = false
    }

    public func startLocalMonitoring() {
        let alreadyActive = localMonitorStorage.withLock { $0 != nil }
        if alreadyActive {
            isLocalMonitorActive = true
            return
        }
        guard let token = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                return self.handleLocalKeyDown(event)
            }
        }) else {
            isLocalMonitorActive = false
            return
        }
        localMonitorStorage.withLock { $0 = MonitorTokenBox(token: token) }
        isLocalMonitorActive = true
    }

    public func stopLocalMonitoring() {
        let localBox = localMonitorStorage.withLock { current -> MonitorTokenBox? in
            let existing = current
            current = nil
            return existing
        }
        if let localBox {
            NSEvent.removeMonitor(localBox.token)
        }
        isLocalMonitorActive = false
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .intersection(Self.relevantModifiers)

        if mods == [.option, .command], event.keyCode == HotkeyCode.keyH {
            guard let onTogglePanicHideHUD else { return event }
            lastTriggeredAction = "HUD パニック非表示/復帰 (⌥⌘H)"
            onTogglePanicHideHUD()
            return nil
        }

        guard mods.isEmpty else { return event }
        if let isManualFallbackEnabled, !isManualFallbackEnabled() {
            return event
        }
        guard !isEditingTextInput() else { return event }

        switch event.keyCode {
        case HotkeyCode.downArrow, HotkeyCode.rightArrow:
            guard let onManualStepForward else { return event }
            lastTriggeredAction = "手動送り (↓/→)"
            onManualStepForward()
            return nil
        case HotkeyCode.upArrow, HotkeyCode.leftArrow:
            guard let onManualStepBackward else { return event }
            lastTriggeredAction = "手動戻し (↑/←)"
            onManualStepBackward()
            return nil
        case HotkeyCode.space:
            guard let onManualSpaceAction else { return event }
            lastTriggeredAction = "手動チェック/トグル (Space)"
            onManualSpaceAction()
            return nil
        case HotkeyCode.backspace:
            guard let onManualUndoAction else { return event }
            lastTriggeredAction = "手動Undo (⌫)"
            onManualUndoAction()
            return nil
        default:
            return event
        }
    }

    private func isEditingTextInput() -> Bool {
        guard let responder = NSApp.keyWindow?.firstResponder else { return false }
        if let textView = responder as? NSTextView {
            return textView.isEditable || textView.hasMarkedText()
        }
        return responder is NSText
    }

    private func handleGlobalKeyDown(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) {
        let pressedModifiers = modifierFlags
            .intersection(.deviceIndependentFlagsMask)
            .intersection(Self.relevantModifiers)

        guard pressedModifiers == [.option, .command] else { return }

        switch keyCode {
        case HotkeyCode.space:
            lastTriggeredAction = "音声追従トグル (⌥⌘Space)"
            onToggleListening?()
        case HotkeyCode.downArrow:
            lastTriggeredAction = "次のスライドキューへ (⌥⌘↓)"
            onJumpToNextSlideCue?()
        case HotkeyCode.rightArrow:
            lastTriggeredAction = "次の文へ (⌥⌘→)"
            onNextSentence?()
        case HotkeyCode.leftArrow:
            lastTriggeredAction = "前の文へ (⌥⌘←)"
            onPreviousSentence?()
        case HotkeyCode.keyQ:
            lastTriggeredAction = "Q&Aドロワー切替 (⌥⌘Q)"
            onToggleQADrawer?()
        case HotkeyCode.keyH:
            lastTriggeredAction = "HUD パニック非表示/復帰 (⌥⌘H)"
            onTogglePanicHideHUD?()
        default:
            break
        }
    }

    public func triggerSlideAdvanceIfNeeded(
        sentenceID: Int,
        hasSlideCue: Bool,
        autoAdvanceEnabled: Bool
    ) {
        guard autoAdvanceEnabled, hasSlideCue else { return }
        guard !triggeredSentenceIDs.contains(sentenceID) else { return }
        guard pendingSentenceID != sentenceID else { return }
        guard !isInSlideCooldown() else { return }

        cancelPendingSlideAdvance()
        pendingSentenceID = sentenceID

        let task = Task { [weak self] in
            do {
                try await Task.sleep(for: Self.slideDebounceGraceDuration)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            await self.commitSlideAdvance(for: sentenceID)
        }

        pendingSlideTaskStorage.withLock { $0 = task }
    }

    public func resetSlideHistory() {
        cancelPendingSlideAdvance()
        triggeredSentenceIDs.removeAll()
        lastSlideAdvanceInstant = nil
    }

    private func cancelPendingSlideAdvance() {
        let existingTask = pendingSlideTaskStorage.withLock { current -> Task<Void, Never>? in
            let task = current
            current = nil
            return task
        }
        existingTask?.cancel()
        pendingSentenceID = nil
    }

    private func isInSlideCooldown() -> Bool {
        guard let lastInstant = lastSlideAdvanceInstant else { return false }
        return (clock.now - lastInstant) < Self.slideCooldownDuration
    }

    private func commitSlideAdvance(for sentenceID: Int) async {
        defer {
            if pendingSentenceID == sentenceID {
                pendingSentenceID = nil
                pendingSlideTaskStorage.withLock { $0 = nil }
            }
        }

        guard !triggeredSentenceIDs.contains(sentenceID) else { return }
        guard !isInSlideCooldown() else { return }
        guard let targetApp = resolveRunningPresentationApp() else { return }

        triggeredSentenceIDs.insert(sentenceID)
        lastSlideAdvanceInstant = clock.now

        let errorMessage = await scriptExecutor.executeAdvance(for: targetApp)
        if errorMessage == nil {
            lastTriggeredAction = "スライド自動送り (\(targetApp.rawValue))"
        }
    }

    private func resolveRunningPresentationApp() -> PresentationApp? {
        let runningApps = NSWorkspace.shared.runningApplications
        let keynoteApp = runningApps.first {
            $0.bundleIdentifier == PresentationApp.keynote.bundleIdentifier && !$0.isTerminated
        }
        let powerPointApp = runningApps.first {
            $0.bundleIdentifier == PresentationApp.powerPoint.bundleIdentifier && !$0.isTerminated
        }
        if let keynoteApp, keynoteApp.isActive { return .keynote }
        if let powerPointApp, powerPointApp.isActive { return .powerPoint }
        if keynoteApp != nil { return .keynote }
        if powerPointApp != nil { return .powerPoint }
        return nil
    }
}
