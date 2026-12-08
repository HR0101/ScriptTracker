import AppKit
import Combine
import CoreGraphics
import Foundation

public enum HUDPlacementPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case standard = "標準 (780×248)"
    case cameraNotchLock = "ノッチ直下・視線ロック (460×172)"
    case interviewNotchMinimal = "要点キュー・カメラ直下 (360×188)"
    case compact = "コンパクト (600×208)"

    public var id: String { rawValue }

    public var size: NSSize {
        switch self {
        case .standard: return NSSize(width: 780, height: 248)
        case .cameraNotchLock: return NSSize(width: 460, height: 172)
        case .interviewNotchMinimal: return NSSize(width: 360, height: 188)
        case .compact: return NSSize(width: 600, height: 208)
        }
    }

    public var recommendedMaxCharsPerLine: Int {
        switch self {
        case .cameraNotchLock, .interviewNotchMinimal: return 16
        case .standard, .compact: return 22
        }
    }
}

@MainActor
public final class DisplayMirroringMonitor: ObservableObject {
    @Published public private(set) var isMirroringActive: Bool = false
    @Published public private(set) var connectedScreenCount: Int = 1
    @Published public private(set) var hasNotchOnPrimaryScreen: Bool = false
    @Published public private(set) var activeDisplaySummary: String = ""

    public var onScreenParametersChanged: (() -> Void)?

    private var screenParametersCancellable: AnyCancellable?

    public init() {
        refresh()
        startObservingScreenParameters()
    }

    public func refresh() {
        let screens = NSScreen.screens
        let primaryScreen = screens.first ?? NSScreen.main

        let activeDisplays = Self.fetchActiveDisplayIDs()
        let mirroringDetected = activeDisplays.contains { CGDisplayIsInMirrorSet($0) != 0 }

        self.isMirroringActive = mirroringDetected
        self.connectedScreenCount = screens.count
        self.hasNotchOnPrimaryScreen = (primaryScreen?.safeAreaInsets.top ?? 0) > 0
        self.activeDisplaySummary = Self.makeDisplaySummary(
            screens: screens,
            primaryScreen: primaryScreen,
            isMirroringActive: mirroringDetected,
            hasNotch: self.hasNotchOnPrimaryScreen
        )
    }

    public static func frame(for preset: HUDPlacementPreset, on screen: NSScreen? = nil) -> NSRect {
        guard let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(origin: .zero, size: preset.size)
        }

        let visibleFrame = targetScreen.visibleFrame
        let safeTopY = safeTopEdge(for: targetScreen)
        let availableHeight = max(0, safeTopY - visibleFrame.minY)

        let size = NSSize(
            width: min(preset.size.width, visibleFrame.width),
            height: min(preset.size.height, availableHeight)
        )

        let topMargin: CGFloat
        let idealCenterX: CGFloat

        switch preset {
        case .cameraNotchLock, .interviewNotchMinimal:
            topMargin = 4
            idealCenterX = targetScreen.frame.midX
        case .standard:
            topMargin = 16
            idealCenterX = visibleFrame.midX
        case .compact:
            topMargin = 12
            idealCenterX = visibleFrame.midX
        }

        let rawX = idealCenterX - (size.width / 2)
        let rawY = safeTopY - topMargin - size.height

        let minX = visibleFrame.minX
        let maxX = max(minX, visibleFrame.maxX - size.width)
        let minY = visibleFrame.minY
        let maxY = max(minY, safeTopY - size.height)

        return NSRect(
            x: min(max(rawX, minX), maxX).rounded(),
            y: min(max(rawY, minY), maxY).rounded(),
            width: size.width,
            height: size.height
        )
    }

    public static func clampedFrame(_ frame: NSRect) -> NSRect {
        let screens = NSScreen.screens
        let targetScreen = bestContainingScreen(for: frame, in: screens)
            ?? NSScreen.main
            ?? screens.first

        guard let targetScreen else { return frame }

        let visibleFrame = targetScreen.visibleFrame
        let safeTopY = safeTopEdge(for: targetScreen)
        let availableHeight = max(0, safeTopY - visibleFrame.minY)

        let width = min(frame.width, visibleFrame.width)
        let height = min(frame.height, availableHeight)

        let minX = visibleFrame.minX
        let maxX = max(minX, visibleFrame.maxX - width)
        let minY = visibleFrame.minY
        let maxY = max(minY, safeTopY - height)

        return NSRect(
            x: min(max(frame.origin.x, minX), maxX).rounded(),
            y: min(max(frame.origin.y, minY), maxY).rounded(),
            width: width,
            height: height
        )
    }

    private func startObservingScreenParameters() {
        screenParametersCancellable = NotificationCenter.default
            .publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                    self?.onScreenParametersChanged?()
                }
            }
    }

    private static func fetchActiveDisplayIDs() -> [CGDirectDisplayID] {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return []
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        var actualCount: UInt32 = 0
        guard CGGetActiveDisplayList(displayCount, &displays, &actualCount) == .success, actualCount > 0 else {
            return []
        }
        return Array(displays.prefix(Int(actualCount)))
    }

    private static func safeTopEdge(for screen: NSScreen) -> CGFloat {
        let notchAwareTop = screen.frame.maxY - screen.safeAreaInsets.top
        return min(screen.visibleFrame.maxY, notchAwareTop)
    }

    private static func bestContainingScreen(for frame: NSRect, in screens: [NSScreen]) -> NSScreen? {
        var bestScreen: NSScreen?
        var largestArea: CGFloat = 0
        for screen in screens {
            let intersection = screen.visibleFrame.intersection(frame)
            guard !intersection.isNull, !intersection.isEmpty else { continue }
            let area = intersection.width * intersection.height
            if area > largestArea {
                largestArea = area
                bestScreen = screen
            }
        }
        return bestScreen
    }

    private static func makeDisplaySummary(
        screens: [NSScreen],
        primaryScreen: NSScreen?,
        isMirroringActive: Bool,
        hasNotch: Bool
    ) -> String {
        guard let primaryScreen else { return "ディスプレイ未検出" }
        let name = primaryScreen.localizedName
        let modeDescription: String
        if isMirroringActive {
            modeDescription = "ミラーリング中"
        } else if screens.count > 1 {
            modeDescription = "拡張デスクトップ (\(screens.count)画面)"
        } else {
            modeDescription = "単一ディスプレイ"
        }
        return "\(name) / \(modeDescription)\(hasNotch ? "・ノッチあり" : "")"
    }
}
