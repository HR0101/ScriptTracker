import AppKit
import SwiftUI

@MainActor
public final class FloatingPrompterController {
    private var panel: NSPanel?
    private var hostingView: NSHostingView<AnyView>?
    private var panelDelegate: PanelDelegate?
    private var isHiding: Bool = false

    public var isVisible: Bool { panel?.isVisible ?? false }
    public var onClose: (() -> Void)?

    public init() {}

    public func show(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        let rootView = makeRootView(viewModel: viewModel, settings: settings)

        if let existingPanel = panel {
            if let existingHosting = hostingView {
                existingHosting.rootView = rootView
            } else {
                attachHostingView(rootView, to: existingPanel)
            }
            updateOpacity(settings.overlayOpacity)
            existingPanel.orderFrontRegardless()
            return
        }

        let initialSize = NSSize(width: 780, height: 248)
        let initialRect = Self.initialFrame(size: initialSize)

        let newPanel = NSPanel(
            contentRect: initialRect,
            styleMask: [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        newPanel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        newPanel.hidesOnDeactivate = false
        newPanel.isFloatingPanel = true
        newPanel.becomesKeyOnlyIfNeeded = true
        newPanel.isReleasedWhenClosed = false
        newPanel.isRestorable = false
        // Zoom / Meet の画面共有や録画にカンペHUDが映り込まないよう保護
        newPanel.sharingType = settings.hideAllWindowsFromCapture ? .none : .readOnly
        newPanel.ignoresMouseEvents = settings.hudClickThroughEnabled

        newPanel.titleVisibility = .hidden
        newPanel.titlebarAppearsTransparent = true
        newPanel.isMovableByWindowBackground = true
        newPanel.isOpaque = false
        newPanel.backgroundColor = .clear
        newPanel.hasShadow = true
        newPanel.minSize = NSSize(width: 540, height: 184)

        newPanel.standardWindowButton(.closeButton)?.isHidden = true
        newPanel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        newPanel.standardWindowButton(.zoomButton)?.isHidden = true

        attachHostingView(rootView, to: newPanel)

        let delegate = PanelDelegate { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isHiding else { return }
                self.onClose?()
            }
        }
        newPanel.delegate = delegate

        self.panelDelegate = delegate
        self.panel = newPanel

        updateOpacity(settings.overlayOpacity)
        newPanel.orderFrontRegardless()
    }

    public func hide(notify: Bool = false) {
        guard let panel, !isHiding else { return }
        isHiding = true
        defer { isHiding = false }

        if panel.isVisible {
            panel.orderOut(nil)
            if notify {
                onClose?()
            }
        }
    }

    public func updateOpacity(_ opacity: Double) {
        guard opacity.isFinite else { return }
        let clamped = min(max(opacity, 0.2), 1.0)
        panel?.alphaValue = CGFloat(clamped)
    }

    public func applyPreset(_ preset: HUDPlacementPreset) {
        guard let panel else { return }
        let targetFrame = DisplayMirroringMonitor.frame(for: preset, on: panel.screen)
        panel.setFrame(targetFrame, display: true, animate: true)
    }

    public func clampToVisibleScreens() {
        guard let panel else { return }
        let clamped = DisplayMirroringMonitor.clampedFrame(panel.frame)
        if clamped != panel.frame {
            panel.setFrame(clamped, display: true, animate: false)
        }
    }

    public func updateClickThrough(_ enabled: Bool) {
        panel?.ignoresMouseEvents = enabled
    }

    public func refreshContent(viewModel: ScriptTrackerViewModel, settings: AppSettings) {
        guard let hostingView else { return }
        hostingView.rootView = makeRootView(viewModel: viewModel, settings: settings)
        if settings.isInterviewCueMode {
            panel?.minSize = NSSize(width: 340, height: 140)
            applyPreset(.interviewNotchMinimal)
        } else {
            panel?.minSize = NSSize(width: 540, height: 184)
            applyPreset(settings.hudPlacementPreset == .interviewNotchMinimal ? .standard : settings.hudPlacementPreset)
        }
    }

    private func makeRootView(viewModel: ScriptTrackerViewModel, settings: AppSettings) -> AnyView {
        if settings.isInterviewCueMode {
            return AnyView(
                InterviewCueHUDView(
                    viewModel: viewModel,
                    settings: settings,
                    onClose: { [weak self] in self?.hide(notify: true) },
                    onSwitchToPrompter: { [weak viewModel] in viewModel?.setInterviewCueMode(false) }
                )
            )
        }
        return AnyView(
            FloatingPrompterHUDView(
                viewModel: viewModel,
                settings: settings,
                onClose: { [weak self] in self?.hide(notify: true) }
            )
        )
    }

    private func attachHostingView(_ rootView: AnyView, to targetPanel: NSPanel) {
        let effectView = NSVisualEffectView()
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .darkAqua)
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true

        let newHosting = NSHostingView(rootView: rootView)
        if #available(macOS 13.0, *) {
            newHosting.sizingOptions = []
        }
        newHosting.translatesAutoresizingMaskIntoConstraints = false
        effectView.addSubview(newHosting)

        NSLayoutConstraint.activate([
            newHosting.leadingAnchor.constraint(equalTo: effectView.leadingAnchor),
            newHosting.trailingAnchor.constraint(equalTo: effectView.trailingAnchor),
            newHosting.topAnchor.constraint(equalTo: effectView.topAnchor),
            newHosting.bottomAnchor.constraint(equalTo: effectView.bottomAnchor)
        ])

        targetPanel.contentView = effectView
        self.hostingView = newHosting
    }

    private static func initialFrame(size: NSSize) -> NSRect {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            return NSRect(origin: .zero, size: size)
        }
        let visible = screen.visibleFrame
        let x = visible.midX - (size.width / 2)
        let y = visible.maxY - size.height - 14
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}

private final class PanelDelegate: NSObject, NSWindowDelegate {
    private let onWillClose: @Sendable () -> Void
    init(onWillClose: @escaping @Sendable () -> Void) { self.onWillClose = onWillClose }
    func windowWillClose(_ notification: Notification) { onWillClose() }
}

struct FloatingPrompterHUDView: View {
    @ObservedObject var viewModel: ScriptTrackerViewModel
    @ObservedObject var settings: AppSettings
    let onClose: () -> Void

    @State private var isHovered = false

    private var accentColor: Color { settings.theme.accentColor }
    private var isTrackingActive: Bool { viewModel.trackingState.isListening || viewModel.isDemoRunning }

    var body: some View {
        ZStack {
            StudioPalette.chassisBase.opacity(0.84)

            VStack(spacing: 8) {
                topControlBar
                    .opacity(isHovered ? 1.0 : 0.42)
                    .animation(.easeOut(duration: 0.18), value: isHovered)

                StudioDivider(.horizontal, style: .fade)

                mainScriptArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomStatusBar
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(StudioPalette.specularBorder, lineWidth: 0.9)
        )
        .onHover { isHovered = $0 }
        .preferredColorScheme(.dark)
    }

    private var topControlBar: some View {
        HStack(spacing: 10) {
            LiveAudioOscilloscope(
                audioLevel: viewModel.audioLevel,
                isActive: isTrackingActive,
                accent: viewModel.trackingState.isListening ? StudioPalette.onAirRed : accentColor
            )
            .frame(width: 48, height: 14)

            Text(currentSectionTitle)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(StudioPalette.inkSecondary)
                .lineLimit(1)

            // Camera eye-line marker + screen-share shield badge
            HStack(spacing: 4) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 8.5))
                Text("CAM")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .tracking(1.0)
            }
            .foregroundStyle(StudioPalette.inkTertiary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.white.opacity(0.05)))
            .help("画面共有・録画には映り込みません")

            Spacer()

            Button {
                viewModel.toggleCountdown()
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(countdownForegroundColor)
                        .frame(width: 5.5, height: 5.5)
                    Text(formattedCountdownTime)
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                }
                .foregroundStyle(countdownForegroundColor)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(Capsule().fill(countdownBackgroundColor))
            }
            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.06, pressScaleY: 0.91))
            .help("クリックでタイマー開始/一時停止")

            HStack(spacing: 2) {
                Button("A-") { settings.fontSize = max(18, settings.fontSize - 2) }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .frame(width: 24, height: 22)
                    .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.08, pressScaleY: 0.88))
                Button("A+") { settings.fontSize = min(56, settings.fontSize + 2) }
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .frame(width: 24, height: 22)
                    .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.08, pressScaleY: 0.88))
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.07)))

            HStack(spacing: 5) {
                hudIconButton(systemName: "backward.frame.fill", help: "前の文へ") { viewModel.previousSentence() }
                hudIconButton(
                    systemName: isTrackingActive ? "pause.fill" : "play.fill",
                    help: isTrackingActive ? "一時停止" : "開始",
                    isPrimary: true
                ) { viewModel.toggleListening() }
                hudIconButton(systemName: "forward.frame.fill", help: "次の文へ") { viewModel.nextSentence() }
                hudIconButton(systemName: "xmark", help: "HUDを閉じる") { onClose() }
            }
        }
    }

    private var mainScriptArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            Spacer(minLength: 0)

            if let previous = viewModel.previousSentenceItem {
                let raw = ScriptCueParser.extractDisplayText(from: previous.text)
                let text = TeXMathParser.replaceMathWithReadableUnicode(in: raw.isEmpty ? previous.text : raw)
                Text(text)
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudioPalette.inkPrimary.opacity(0.30))
                    .lineLimit(1)
                    .truncationMode(.head)
            }

            if let current = viewModel.currentSentence {
                let cues = ScriptCueParser.extractCues(from: current.text)
                if !cues.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(cues) { cue in
                            let cueColor = (cue.kind == .slide || cue.kind == .demo) ? StudioPalette.signalAmber : StudioPalette.signalCyan
                            Label(cue.label, systemImage: cue.kind.symbolName)
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(cueColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(cueColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }

                let currentTokens = hudTokens(for: current)
                if currentTokens.count == 1,
                   let mathToken = currentTokens.first,
                   let latex = mathToken.mathLatex,
                   mathToken.isDisplayMath {
                    MathFormulaView(
                        latex: latex,
                        fontSize: max(18, CGFloat(settings.fontSize) * 0.80),
                        color: .white,
                        isDisplay: true
                    )
                    .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    Text(highlightedAttributedText(for: current))
                        .font(.system(size: max(20, CGFloat(settings.fontSize) * 0.82), weight: .semibold))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text("原稿を読み込むとここに現在位置が表示されます")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }

            if let next = viewModel.nextSentenceItem {
                let raw = ScriptCueParser.extractDisplayText(from: next.text)
                let text = TeXMathParser.replaceMathWithReadableUnicode(in: raw.isEmpty ? next.text : raw)
                Text(text)
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(StudioPalette.inkPrimary.opacity(0.72))
                    .lineLimit(2)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 0)
        }
        .scaleEffect(x: settings.mirrorMode ? -1 : 1, y: 1)
    }

    private var bottomStatusBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            LEDProgressGauge(
                progress: viewModel.metrics.progress,
                alertLevel: viewModel.metrics.alertLevel,
                accent: accentColor,
                segments: 36
            )

            HStack(spacing: 6) {
                Circle()
                    .fill(isTrackingActive ? accentColor : StudioPalette.inkTertiary.opacity(0.4))
                    .frame(width: 5, height: 5)
                Text(viewModel.recognizedTail.isEmpty ? "音声待機中..." : viewModel.recognizedTail)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary.opacity(0.78))
                    .lineLimit(1)
                    .truncationMode(.head)
            }
        }
    }

    private var currentSectionTitle: String {
        if let title = viewModel.currentSentence?.sectionTitle, !title.isEmpty { return title }
        return viewModel.currentTitle.isEmpty ? "PROMPTER HUD" : viewModel.currentTitle
    }

    private var formattedCountdownTime: String {
        let remaining = viewModel.metrics.countdownRemaining
        let absSeconds = Int(abs(remaining).rounded(.towardZero))
        let minutes = absSeconds / 60
        let seconds = absSeconds % 60
        return remaining < 0
            ? String(format: "+%02d:%02d", minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }

    private var countdownForegroundColor: Color {
        switch viewModel.metrics.alertLevel {
        case .normal: return StudioPalette.inkPrimary
        case .warning: return StudioPalette.signalAmber
        case .overtime: return StudioPalette.onAirRed
        }
    }

    private var countdownBackgroundColor: Color {
        switch viewModel.metrics.alertLevel {
        case .normal: return Color.white.opacity(0.08)
        case .warning: return StudioPalette.signalAmber.opacity(0.20)
        case .overtime: return StudioPalette.onAirRed.opacity(0.22)
        }
    }

    private func hudTokens(for sentence: ScriptSentence) -> [ScriptToken] {
        let allTokens = viewModel.parsedScript.tokens
        guard sentence.tokenRange.lowerBound >= 0,
              sentence.tokenRange.upperBound <= allTokens.count,
              !sentence.tokenRange.isEmpty else {
            return []
        }
        return Array(allTokens[sentence.tokenRange])
    }

    private func highlightedAttributedText(for sentence: ScriptSentence) -> AttributedString {
        let allTokens = viewModel.parsedScript.tokens
        let rawFallback = ScriptCueParser.extractDisplayText(from: sentence.text)
        let displayFallback = TeXMathParser.replaceMathWithReadableUnicode(in: rawFallback.isEmpty ? sentence.text : rawFallback)
        guard sentence.tokenRange.lowerBound >= 0,
              sentence.tokenRange.upperBound <= allTokens.count,
              !sentence.tokenRange.isEmpty else {
            var fallback = AttributedString(displayFallback)
            fallback.foregroundColor = StudioPalette.inkPrimary
            return fallback
        }

        var result = AttributedString()
        let activeTokenIndex = viewModel.currentTokenIndex

        for token in allTokens[sentence.tokenRange] {
            var piece = AttributedString(token.text)
            if token.id < activeTokenIndex {
                piece.foregroundColor = StudioPalette.inkPrimary.opacity(0.32)
            } else if token.id == activeTokenIndex {
                piece.foregroundColor = .white
                piece.underlineStyle = .single
                piece.underlineColor = NSColor(accentColor)
            } else {
                piece.foregroundColor = StudioPalette.inkPrimary.opacity(0.92)
            }
            result.append(piece)
        }
        return result
    }

    private func hudIconButton(systemName: String, help: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(isPrimary ? Color(red: 0.05, green: 0.06, blue: 0.08) : StudioPalette.inkPrimary.opacity(0.85))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isPrimary ? accentColor : Color.white.opacity(0.09))
                )
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.10, pressScaleY: 0.88))
        .help(help)
    }
}
