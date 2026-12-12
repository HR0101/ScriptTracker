import AppKit
import SwiftUI

// MARK: - 0. Centralized Asymmetric Elastic Motion Tokens

public enum ElasticMotion {
    // Video-Derived Asymmetric Springs (Bouncy Open / Snappy Close)
    public static let elasticArchOpen = Animation.spring(response: 0.45, dampingFraction: 0.52)
    public static let liquidOpen = Animation.spring(response: 0.45, dampingFraction: 0.50)
    public static let liquidClose = Animation.spring(response: 0.30, dampingFraction: 0.92)
    public static let iconSpin = Animation.spring(response: 0.28, dampingFraction: 0.72)
    public static let pillExpand = Animation.spring(response: 0.42, dampingFraction: 0.68)

    // Cute Elastic Extension Springs
    public static let squishPress = Animation.spring(response: 0.22, dampingFraction: 0.78)
    public static let squishRelease = Animation.spring(response: 0.36, dampingFraction: 0.45)
    public static let elasticTabFast = Animation.spring(response: 0.28, dampingFraction: 0.56)
    public static let elasticTabSlow = Animation.spring(response: 0.44, dampingFraction: 0.64)
    public static let jellyPop = Animation.spring(response: 0.46, dampingFraction: 0.52)
    public static let rubberSnap = Animation.spring(response: 0.44, dampingFraction: 0.48)
    public static let sparkleBurst = Animation.spring(response: 0.48, dampingFraction: 0.55)
    public static let toastOpen = Animation.spring(response: 0.42, dampingFraction: 0.52)
    public static let toastClose = Animation.spring(response: 0.28, dampingFraction: 0.92)
    public static let microFade = Animation.easeOut(duration: 0.16)
}

// MARK: - Pattern 5: Volume-Preserving Squishy Button Style

public struct SquishyPillButtonStyle: ButtonStyle {
    public var pressScaleX: CGFloat
    public var pressScaleY: CGFloat
    public var enableHaptic: Bool

    public init(pressScaleX: CGFloat = 1.07, pressScaleY: CGFloat = 0.90, enableHaptic: Bool = true) {
        self.pressScaleX = pressScaleX
        self.pressScaleY = pressScaleY
        self.enableHaptic = enableHaptic
    }

    public func makeBody(configuration: Configuration) -> some View {
        SquishyBody(
            configuration: configuration,
            pressScaleX: pressScaleX,
            pressScaleY: pressScaleY,
            enableHaptic: enableHaptic
        )
    }

    private struct SquishyBody: View {
        let configuration: Configuration
        let pressScaleX: CGFloat
        let pressScaleY: CGFloat
        let enableHaptic: Bool
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .scaleEffect(
                    x: configuration.isPressed && !reduceMotion ? pressScaleX : 1.0,
                    y: configuration.isPressed && !reduceMotion ? pressScaleY : 1.0,
                    anchor: .center
                )
                .brightness(configuration.isPressed ? -0.03 : 0)
                .animation(
                    reduceMotion
                        ? ElasticMotion.microFade
                        : (configuration.isPressed ? ElasticMotion.squishPress : ElasticMotion.squishRelease),
                    value: configuration.isPressed
                )
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed && enableHaptic {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
        }
    }
}

// MARK: - Pattern 1: Elastic Arch Modal Sheet (Quiet Backing 1.0x + 20% Scrim)

public struct ElasticArchSheetShape: Shape {
    public var cornerRadius: CGFloat = 20
    /// Positive: upward convex arch; negative: downward concave sag; 0: flat
    public var bowOffset: CGFloat

    public init(cornerRadius: CGFloat = 20, bowOffset: CGFloat) {
        self.cornerRadius = cornerRadius
        self.bowOffset = bowOffset
    }

    public var animatableData: CGFloat {
        get { bowOffset }
        set { bowOffset = newValue }
    }

    public func path(in rect: CGRect) -> Path {
        var path = Path()
        let r = min(cornerRadius, rect.width / 2, rect.height / 2)

        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.maxY),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY - r),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - r, y: rect.minY),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        // Quadratic Bezier midpoint displacement is controlY / 2, so multiply bowOffset by 2
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + r, y: rect.minY),
            control: CGPoint(x: rect.midX, y: rect.minY - bowOffset * 2)
        )
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.minY + r),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

public struct ElasticSheetOverlay<Content: View>: View {
    @Binding public var isPresented: Bool
    public var maxWidth: CGFloat
    public var maxHeight: CGFloat
    public var dismissOnBackdrop: Bool
    @ViewBuilder public var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bowOffset: CGFloat = 0
    @State private var sheetVisible = false
    @State private var archTask: Task<Void, Never>?

    public init(
        isPresented: Binding<Bool>,
        maxWidth: CGFloat = 720,
        maxHeight: CGFloat = 600,
        dismissOnBackdrop: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self._isPresented = isPresented
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.dismissOnBackdrop = dismissOnBackdrop
        self.content = content
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            if sheetVisible {
                Color.black.opacity(0.24)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { if dismissOnBackdrop { isPresented = false } }
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    Capsule()
                        .fill(StudioPalette.strongBorder)
                        .frame(width: 40, height: 4)
                        .padding(.top, 10)
                        .padding(.bottom, 4)
                        .offset(y: -bowOffset * 0.6)

                    content()
                }
                .frame(maxWidth: maxWidth, maxHeight: maxHeight)
                .background(
                    ElasticArchSheetShape(cornerRadius: 20, bowOffset: bowOffset)
                        .fill(StudioPalette.shellSurface)
                        .overlay(
                            ElasticArchSheetShape(cornerRadius: 20, bowOffset: bowOffset)
                                .stroke(StudioPalette.specularBorder, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 24, y: -4)
                )
                .clipShape(ElasticArchSheetShape(cornerRadius: 20, bowOffset: bowOffset))
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: isPresented) { _, show in
            archTask?.cancel()
            if show {
                withAnimation(reduceMotion ? .easeOut(duration: 0.18) : ElasticMotion.elasticArchOpen) {
                    sheetVisible = true
                    bowOffset = reduceMotion ? 0 : 34
                }
                guard !reduceMotion else { return }
                archTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(90))
                    guard !Task.isCancelled else { return }
                    withAnimation(ElasticMotion.elasticArchOpen) {
                        bowOffset = 0
                    }
                }
            } else {
                withAnimation(reduceMotion ? .easeOut(duration: 0.18) : ElasticMotion.liquidClose) {
                    bowOffset = 0
                    sheetVisible = false
                }
            }
        }
        .onAppear {
            if isPresented {
                sheetVisible = true
                bowOffset = 0
            }
        }
        .onDisappear {
            archTask?.cancel()
        }
    }
}

private struct PanelCloseFocus: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .task {
                await Task.yield()
                focused = true
            }
    }
}

extension View {
    func panelCloseFocus() -> some View {
        modifier(PanelCloseFocus())
    }
}

// MARK: - Pattern 4: Liquid Metaball Cascade Header (Canvas alphaThreshold + blur)

public struct LiquidMetaballActionHeader: View {
    @Binding public var isExpanded: Bool
    public var title: String
    public var subtitle: String?
    public var badgeText: String?
    public var primaryActionTitle: String
    public var primaryActionIcon: String
    public var primaryActionColor: Color
    public var secondaryActionTitle: String?
    public var secondaryActionIcon: String?
    public var accentColor: Color
    public var onPrimaryAction: () -> Void
    public var onSecondaryAction: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var p1: CGFloat = 0
    @State private var p2: CGFloat = 0
    @State private var showLabel1 = false
    @State private var showLabel2 = false
    @State private var showTitle = true
    @State private var iconRotation: Angle = .zero
    @State private var pill1Width: CGFloat = 96
    @State private var pill2Width: CGFloat = 112
    @State private var cascadeTask: Task<Void, Never>?

    public init(
        isExpanded: Binding<Bool>,
        title: String,
        subtitle: String? = nil,
        badgeText: String? = nil,
        primaryActionTitle: String,
        primaryActionIcon: String,
        primaryActionColor: Color = StudioPalette.onAirRed,
        secondaryActionTitle: String? = nil,
        secondaryActionIcon: String? = nil,
        accentColor: Color = StudioPalette.obsidianPurple,
        onPrimaryAction: @escaping () -> Void,
        onSecondaryAction: (() -> Void)? = nil
    ) {
        self._isExpanded = isExpanded
        self.title = title
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.primaryActionTitle = primaryActionTitle
        self.primaryActionIcon = primaryActionIcon
        self.primaryActionColor = primaryActionColor
        self.secondaryActionTitle = secondaryActionTitle
        self.secondaryActionIcon = secondaryActionIcon
        self.accentColor = accentColor
        self.onPrimaryAction = onPrimaryAction
        self.onSecondaryAction = onSecondaryAction
    }

    private var hasSecondary: Bool {
        secondaryActionTitle != nil && onSecondaryAction != nil
    }

    public var body: some View {
        ZStack {
            // Centered title that steps aside before pills expand and returns after collapse
            HStack(spacing: 8) {
                VStack(alignment: .center, spacing: 1) {
                    if let subtitle {
                        StudioSectionLabel(subtitle)
                    }
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                        if let badgeText {
                            Text(badgeText)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(StudioPalette.inkTertiary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(StudioPalette.chassisBase))
                        }
                    }
                }
            }
            .opacity(showTitle ? 1 : 0)
            .blur(radius: showTitle ? 0 : 4)
            .allowsHitTesting(false)

            HStack {
                ZStack(alignment: .leading) {
                    LiquidMetaballBackdrop(
                        p1: p1,
                        p2: hasSecondary ? p2 : 0,
                        w1: pill1Width,
                        w2: pill2Width,
                        fillColor: StudioPalette.elevatedSurface
                    )
                    .frame(width: 44 + pill1Width + (hasSecondary ? pill2Width + 24 : 16), height: 42)
                    .allowsHitTesting(false)

                    HStack(spacing: 8) {
                        Button {
                            isExpanded.toggle()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(StudioPalette.inkPrimary)
                                .rotationEffect(iconRotation)
                                .frame(width: 34, height: 34)
                                .contentShape(Circle())
                        }
                        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.08, pressScaleY: 0.88))
                        .help(isExpanded ? "キャンセル" : "アクションを開く")

                        if showLabel1 {
                            Button {
                                onPrimaryAction()
                                isExpanded = false
                            } label: {
                                Label(primaryActionTitle, systemImage: primaryActionIcon)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(primaryActionColor)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .clipShape(Capsule())
                                    .background(
                                        GeometryReader { geo in
                                            Color.clear.preference(key: Pill1WidthKey.self, value: geo.size.width)
                                        }
                                    )
                            }
                            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.05, pressScaleY: 0.92))
                            .offset(x: (p1 - 1) * 44)
                            .transition(.opacity.combined(with: .scale(scale: 0.90)))
                        }

                        if hasSecondary, showLabel2, let secTitle = secondaryActionTitle, let secIcon = secondaryActionIcon, let secAction = onSecondaryAction {
                            Button {
                                secAction()
                                isExpanded = false
                            } label: {
                                Label(secTitle, systemImage: secIcon)
                                    .font(.system(size: 11.5, weight: .bold))
                                    .foregroundStyle(StudioPalette.inkPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .clipShape(Capsule())
                                    .background(
                                        GeometryReader { geo in
                                            Color.clear.preference(key: Pill2WidthKey.self, value: geo.size.width)
                                        }
                                    )
                            }
                            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.05, pressScaleY: 0.92))
                            .offset(x: (p2 - 1) * 28)
                            .transition(.opacity.combined(with: .scale(scale: 0.90)))
                        }
                    }
                    .padding(.leading, 4)
                    .accessibilityElement(children: .contain)
                }
                .onPreferenceChange(Pill1WidthKey.self) { width in
                    if width > 10 { pill1Width = max(76, width) }
                }
                .onPreferenceChange(Pill2WidthKey.self) { width in
                    if width > 10 { pill2Width = max(90, width) }
                }

                Spacer()
            }
        }
        .onChange(of: isExpanded) { _, expanded in
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            cascadeTask?.cancel()
            cascadeTask = Task { @MainActor in
                if expanded {
                    withAnimation(.easeOut(duration: 0.12)) { showTitle = false }
                    withAnimation(reduceMotion ? .linear(duration: 0.12) : ElasticMotion.iconSpin) {
                        iconRotation = .degrees(90)
                    }
                    withAnimation(reduceMotion ? .easeOut(duration: 0.15) : ElasticMotion.liquidOpen) { p1 = 1 }
                    try? await Task.sleep(for: .milliseconds(75))
                    guard !Task.isCancelled, isExpanded else { return }
                    withAnimation(.easeOut(duration: 0.15)) { showLabel1 = true }
                    if hasSecondary {
                        try? await Task.sleep(for: .milliseconds(45))
                        guard !Task.isCancelled, isExpanded else { return }
                        withAnimation(reduceMotion ? .easeOut(duration: 0.15) : ElasticMotion.liquidOpen) { p2 = 1 }
                        try? await Task.sleep(for: .milliseconds(90))
                        guard !Task.isCancelled, isExpanded else { return }
                        withAnimation(.easeOut(duration: 0.16)) { showLabel2 = true }
                    }
                } else {
                    if hasSecondary {
                        withAnimation(.easeIn(duration: 0.08)) { showLabel2 = false }
                        withAnimation(ElasticMotion.liquidClose) {
                            iconRotation = .zero
                            p2 = 0
                        }
                        try? await Task.sleep(for: .milliseconds(55))
                        guard !Task.isCancelled, !isExpanded else { return }
                    } else {
                        withAnimation(ElasticMotion.liquidClose) {
                            iconRotation = .zero
                        }
                    }
                    withAnimation(.easeIn(duration: 0.09)) { showLabel1 = false }
                    withAnimation(ElasticMotion.liquidClose) { p1 = 0 }
                    try? await Task.sleep(for: .milliseconds(180))
                    guard !Task.isCancelled, !isExpanded else { return }
                    withAnimation(ElasticMotion.microFade) { showTitle = true }
                }
            }
        }
        .onDisappear {
            cascadeTask?.cancel()
        }
    }
}

private struct Pill1WidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct Pill2WidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct LiquidMetaballBackdrop: View, Animatable {
    var p1: CGFloat
    var p2: CGFloat
    var w1: CGFloat
    var w2: CGFloat
    var fillColor: Color

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(p1, p2) }
        set { p1 = newValue.first; p2 = newValue.second }
    }

    var body: some View {
        Canvas { context, _ in
            context.addFilter(.alphaThreshold(min: 0.5, color: fillColor))
            context.addFilter(.blur(radius: 6))
            context.drawLayer { layer in
                layer.fill(Path(ellipseIn: CGRect(x: 4, y: 4, width: 34, height: 34)), with: .color(.white))
                if p1 > 0.01 {
                    let x1 = 4 + 42 * p1
                    let curW1 = 34 + (w1 - 34) * min(p1, 1.0)
                    layer.fill(Path(roundedRect: CGRect(x: x1, y: 4, width: curW1, height: 34), cornerRadius: 17), with: .color(.white))
                }
                if p2 > 0.01 {
                    let targetX2 = 4 + 34 + 8 + w1 + 8
                    let x2 = 46 + (targetX2 - 46) * p2
                    let curW2 = 34 + (w2 - 34) * min(p2, 1.0)
                    layer.fill(Path(roundedRect: CGRect(x: x2, y: 4, width: curW2, height: 34), cornerRadius: 17), with: .color(.white))
                }
            }
        }
    }
}

// MARK: - Pattern 7: Jelly Entrance + Rubber-Band Pull Card

public struct JellyRubberCard<Content: View>: View {
    public var appearIndex: Int
    public var enableRubberDrag: Bool
    @ViewBuilder public var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var dragOffset: CGSize = .zero

    public init(
        appearIndex: Int = 0,
        enableRubberDrag: Bool = true,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.appearIndex = appearIndex
        self.enableRubberDrag = enableRubberDrag
        self.content = content
    }

    public var body: some View {
        let stretchX = 1.0 - min(abs(dragOffset.height) / 360, 0.05) + min(abs(dragOffset.width) / 260, 0.06)
        let stretchY = 1.0 + min(abs(dragOffset.height) / 260, 0.06) - min(abs(dragOffset.width) / 360, 0.04)

        let base = content()
            .scaleEffect(
                x: appeared ? (reduceMotion ? 1.0 : stretchX) : 0.92,
                y: appeared ? (reduceMotion ? 1.0 : stretchY) : 1.06,
                anchor: .center
            )
            .opacity(appeared ? 1 : 0)
            .offset(dragOffset)
            .rotationEffect(.degrees(Double(dragOffset.width) * 0.025))
            .task {
                guard !appeared else { return }
                let clampedIndex = min(appearIndex, 8)
                if !reduceMotion && clampedIndex > 0 {
                    try? await Task.sleep(for: .milliseconds(clampedIndex * 45))
                }
                withAnimation(reduceMotion ? .easeOut(duration: 0.18) : ElasticMotion.jellyPop) {
                    appeared = true
                }
            }

        if enableRubberDrag {
            base.simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        guard !reduceMotion else { return }
                        dragOffset = CGSize(
                            width: rubberBand(value.translation.width, limit: 28),
                            height: rubberBand(value.translation.height, limit: 22)
                        )
                    }
                    .onEnded { _ in
                        withAnimation(ElasticMotion.rubberSnap) {
                            dragOffset = .zero
                        }
                    }
            )
        } else {
            base
        }
    }

    private func rubberBand(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        let sign: CGFloat = value >= 0 ? 1 : -1
        let absVal = abs(value)
        return sign * (limit * absVal) / (absVal + limit)
    }
}

// MARK: - Pattern 8: Sparkle Pop Toggle

public struct SparklePopIconButton: View {
    public let isOn: Bool
    public let activeSymbol: String
    public let inactiveSymbol: String
    public let activeColor: Color
    public let inactiveColor: Color
    public let iconSize: CGFloat
    public let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var burstProgress: CGFloat = 0
    @State private var burstOpacity: CGFloat = 0
    @State private var iconScale: CGFloat = 1.0
    @State private var animTask: Task<Void, Never>?

    public init(
        isOn: Bool,
        activeSymbol: String = "pin.fill",
        inactiveSymbol: String = "pin",
        activeColor: Color = StudioPalette.signalAmber,
        inactiveColor: Color = StudioPalette.inkTertiary,
        iconSize: CGFloat = 10.5,
        action: @escaping () -> Void
    ) {
        self.isOn = isOn
        self.activeSymbol = activeSymbol
        self.inactiveSymbol = inactiveSymbol
        self.activeColor = activeColor
        self.inactiveColor = inactiveColor
        self.iconSize = iconSize
        self.action = action
    }

    public var body: some View {
        Button {
            let willTurnOn = !isOn
            action()
            triggerBurst(turnedOn: willTurnOn)
        } label: {
            ZStack {
                ForEach(0..<6, id: \.self) { idx in
                    let angle = Double(idx) * (Double.pi * 2 / 6) - Double.pi / 6
                    let radius = 13 * burstProgress
                    Circle()
                        .fill(idx.isMultiple(of: 2) ? activeColor : StudioPalette.obsidianPurpleBright)
                        .frame(width: 4 * (1 - burstProgress * 0.65), height: 4 * (1 - burstProgress * 0.65))
                        .offset(x: cos(angle) * radius, y: sin(angle) * radius)
                        .opacity(burstOpacity)
                }

                Image(systemName: isOn ? activeSymbol : inactiveSymbol)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(isOn ? activeColor : inactiveColor)
                    .scaleEffect(iconScale)
            }
            .frame(width: 22, height: 22)
            .contentShape(Circle())
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.12, pressScaleY: 0.86))
    }

    private func triggerBurst(turnedOn: Bool) {
        animTask?.cancel()
        guard !reduceMotion else { return }
        if turnedOn {
            burstProgress = 0
            burstOpacity = 1
            iconScale = 0.72
            withAnimation(ElasticMotion.sparkleBurst) {
                iconScale = 1.24
                burstProgress = 1
            }
            animTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                withAnimation(ElasticMotion.squishRelease) { iconScale = 1.0 }
                withAnimation(.easeOut(duration: 0.22)) { burstOpacity = 0 }
            }
        } else {
            withAnimation(ElasticMotion.liquidClose) {
                iconScale = 1.0
                burstOpacity = 0
            }
        }
    }
}

// MARK: - Pattern 9: Floating Jelly Toast Pill

public struct ElasticToastEvent: Equatable, Identifiable {
    public let id: UUID
    public let message: String
    public let icon: String
    public let tint: Color

    public init(id: UUID = UUID(), message: String, icon: String = "checkmark.circle.fill", tint: Color = StudioPalette.obsidianPurple) {
        self.id = id
        self.message = message
        self.icon = icon
        self.tint = tint
    }
}

public struct JellyToastPill: View {
    public let event: ElasticToastEvent?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedEvent: ElasticToastEvent?
    @State private var expanded = false
    @State private var visible = false
    @State private var toastTask: Task<Void, Never>?

    public init(event: ElasticToastEvent?) {
        self.event = event
    }

    public var body: some View {
        Group {
            if visible, let active = displayedEvent {
                HStack(spacing: 8) {
                    Image(systemName: active.icon)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)

                    if expanded {
                        Text(active.message)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .transition(.opacity.combined(with: .move(edge: .leading)))
                    }
                }
                .padding(.horizontal, expanded ? 15 : 10)
                .frame(height: 34)
                .background(
                    Capsule(style: .continuous)
                        .fill(active.tint)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
                .clipShape(Capsule(style: .continuous))
                .shadow(color: active.tint.opacity(0.35), radius: 12, y: 4)
                .scaleEffect(expanded ? 1.0 : 0.78)
                .transition(.scale(scale: 0.65).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        .onChange(of: event) { _, newEvent in
            toastTask?.cancel()
            if let newEvent {
                displayedEvent = newEvent
                expanded = false
                withAnimation(reduceMotion ? .easeOut(duration: 0.14) : ElasticMotion.toastOpen) {
                    visible = true
                }
                toastTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(70))
                    guard !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : ElasticMotion.toastOpen) {
                        expanded = true
                    }
                }
            } else {
                withAnimation(ElasticMotion.toastClose) {
                    expanded = false
                    visible = false
                }
            }
        }
        .onDisappear {
            toastTask?.cancel()
        }
    }
}
