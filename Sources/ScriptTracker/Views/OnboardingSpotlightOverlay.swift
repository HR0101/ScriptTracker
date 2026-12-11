import SwiftUI

// MARK: - Popover Layout Engine (Pure & Testable)

/// スポットライト横に表示するチュートリアルカードの配置を計算する純粋ロジック。
public enum TutorialPopoverLayout: Sendable {
    public static let cardWidth: CGFloat = 316
    public static let estimatedCardHeight: CGFloat = 196
    public static let targetMargin: CGFloat = 16
    public static let safeEdgeInset: CGFloat = 18
    public static let spotlightPadding: CGFloat = 6
    public static let spotlightCornerRadius: CGFloat = 11
    public static let pointerWidth: CGFloat = 14
    public static let pointerDepth: CGFloat = 8
    public static let pointerCornerSafeInset: CGFloat = 24

    public struct Placement: Equatable, Sendable {
        public let cardFrame: CGRect
        public let resolvedEdge: TutorialPopupEdge?
        public let pointerEdge: TutorialPopupEdge?
        public let pointerOffset: CGFloat

        public init(
            cardFrame: CGRect,
            resolvedEdge: TutorialPopupEdge?,
            pointerEdge: TutorialPopupEdge?,
            pointerOffset: CGFloat
        ) {
            self.cardFrame = cardFrame
            self.resolvedEdge = resolvedEdge
            self.pointerEdge = pointerEdge
            self.pointerOffset = pointerOffset
        }
    }

    public static func computePlacement(
        targetRect: CGRect?,
        containerSize: CGSize,
        preferredEdge: TutorialPopupEdge,
        cardSize: CGSize = CGSize(width: cardWidth, height: estimatedCardHeight),
        margin: CGFloat = targetMargin,
        safeInset: CGFloat = safeEdgeInset,
        spotlightPadding: CGFloat = spotlightPadding
    ) -> Placement {
        let safeWidth = max(0, containerSize.width - safeInset * 2)
        let safeHeight = max(0, containerSize.height - safeInset * 2)
        let effectiveWidth = safeWidth > 0 ? min(cardSize.width, safeWidth) : cardSize.width
        let effectiveHeight = safeHeight > 0 ? min(cardSize.height, safeHeight) : cardSize.height
        let containerRect = CGRect(origin: .zero, size: containerSize)

        guard
            let targetRect,
            isTargetVisible(targetRect, in: containerRect)
        else {
            let centered = clampedRect(
                idealOrigin: CGPoint(
                    x: (containerSize.width - effectiveWidth) / 2,
                    y: (containerSize.height - effectiveHeight) / 2
                ),
                size: CGSize(width: effectiveWidth, height: effectiveHeight),
                containerSize: containerSize,
                safeInset: safeInset
            )
            return Placement(
                cardFrame: centered,
                resolvedEdge: nil,
                pointerEdge: nil,
                pointerOffset: 0
            )
        }

        let spotlightRect = targetRect.insetBy(dx: -spotlightPadding, dy: -spotlightPadding)
        let effectiveSize = CGSize(width: effectiveWidth, height: effectiveHeight)
        let candidates = fallbackOrder(for: preferredEdge)

        let chosenEdge: TutorialPopupEdge
        if let fittingEdge = candidates.first(where: { edge in
            fitsOnPrimaryAxis(
                edge: edge,
                spotlightRect: spotlightRect,
                cardSize: effectiveSize,
                containerSize: containerSize,
                margin: margin,
                safeInset: safeInset
            )
        }) {
            chosenEdge = fittingEdge
        } else {
            chosenEdge = edgeWithMostSpace(
                candidates: candidates,
                spotlightRect: spotlightRect,
                containerSize: containerSize,
                safeInset: safeInset
            )
        }

        let idealOrigin = idealOrigin(
            for: chosenEdge,
            spotlightRect: spotlightRect,
            cardSize: effectiveSize,
            margin: margin
        )
        let cardFrame = clampedRect(
            idealOrigin: idealOrigin,
            size: effectiveSize,
            containerSize: containerSize,
            safeInset: safeInset
        )

        let pointerEdge = oppositeEdge(of: chosenEdge)
        let pointerOffset = computePointerOffset(
            pointerEdge: pointerEdge,
            spotlightRect: spotlightRect,
            cardFrame: cardFrame
        )

        return Placement(
            cardFrame: cardFrame,
            resolvedEdge: chosenEdge,
            pointerEdge: pointerEdge,
            pointerOffset: pointerOffset
        )
    }

    public static func isTargetVisible(_ rect: CGRect, in containerRect: CGRect) -> Bool {
        guard !rect.isNull, !rect.isInfinite, rect.width > 0, rect.height > 0 else {
            return false
        }
        return containerRect.intersects(rect)
    }

    public static func fallbackOrder(for preferredEdge: TutorialPopupEdge) -> [TutorialPopupEdge] {
        switch preferredEdge {
        case .trailing:
            return [.trailing, .leading, .bottom, .top]
        case .leading:
            return [.leading, .trailing, .bottom, .top]
        case .bottom:
            return [.bottom, .top, .trailing, .leading]
        case .top:
            return [.top, .bottom, .trailing, .leading]
        }
    }

    public static func oppositeEdge(of edge: TutorialPopupEdge) -> TutorialPopupEdge {
        switch edge {
        case .trailing: return .leading
        case .leading: return .trailing
        case .top: return .bottom
        case .bottom: return .top
        }
    }

    private static func idealOrigin(
        for edge: TutorialPopupEdge,
        spotlightRect: CGRect,
        cardSize: CGSize,
        margin: CGFloat
    ) -> CGPoint {
        switch edge {
        case .trailing:
            return CGPoint(
                x: spotlightRect.maxX + margin,
                y: spotlightRect.midY - cardSize.height / 2
            )
        case .leading:
            return CGPoint(
                x: spotlightRect.minX - margin - cardSize.width,
                y: spotlightRect.midY - cardSize.height / 2
            )
        case .bottom:
            return CGPoint(
                x: spotlightRect.midX - cardSize.width / 2,
                y: spotlightRect.maxY + margin
            )
        case .top:
            return CGPoint(
                x: spotlightRect.midX - cardSize.width / 2,
                y: spotlightRect.minY - margin - cardSize.height
            )
        }
    }

    private static func fitsOnPrimaryAxis(
        edge: TutorialPopupEdge,
        spotlightRect: CGRect,
        cardSize: CGSize,
        containerSize: CGSize,
        margin: CGFloat,
        safeInset: CGFloat
    ) -> Bool {
        switch edge {
        case .trailing:
            return spotlightRect.maxX + margin + cardSize.width <= containerSize.width - safeInset
        case .leading:
            return spotlightRect.minX - margin - cardSize.width >= safeInset
        case .bottom:
            return spotlightRect.maxY + margin + cardSize.height <= containerSize.height - safeInset
        case .top:
            return spotlightRect.minY - margin - cardSize.height >= safeInset
        }
    }

    private static func edgeWithMostSpace(
        candidates: [TutorialPopupEdge],
        spotlightRect: CGRect,
        containerSize: CGSize,
        safeInset: CGFloat
    ) -> TutorialPopupEdge {
        func availableSpace(for edge: TutorialPopupEdge) -> CGFloat {
            switch edge {
            case .trailing:
                return containerSize.width - safeInset - spotlightRect.maxX
            case .leading:
                return spotlightRect.minX - safeInset
            case .bottom:
                return containerSize.height - safeInset - spotlightRect.maxY
            case .top:
                return spotlightRect.minY - safeInset
            }
        }

        return candidates.max { lhs, rhs in
            availableSpace(for: lhs) < availableSpace(for: rhs)
        } ?? .trailing
    }

    private static func clampedRect(
        idealOrigin: CGPoint,
        size: CGSize,
        containerSize: CGSize,
        safeInset: CGFloat
    ) -> CGRect {
        let minX = safeInset
        let maxX = max(safeInset, containerSize.width - safeInset - size.width)
        let minY = safeInset
        let maxY = max(safeInset, containerSize.height - safeInset - size.height)

        let clampedX = min(max(idealOrigin.x, minX), maxX)
        let clampedY = min(max(idealOrigin.y, minY), maxY)

        return CGRect(x: clampedX, y: clampedY, width: size.width, height: size.height)
    }

    private static func computePointerOffset(
        pointerEdge: TutorialPopupEdge,
        spotlightRect: CGRect,
        cardFrame: CGRect
    ) -> CGFloat {
        switch pointerEdge {
        case .leading, .trailing:
            let limit = max(0, cardFrame.height / 2 - pointerCornerSafeInset)
            let raw = spotlightRect.midY - cardFrame.midY
            return min(max(raw, -limit), limit)
        case .top, .bottom:
            let limit = max(0, cardFrame.width / 2 - pointerCornerSafeInset)
            let raw = spotlightRect.midX - cardFrame.midX
            return min(max(raw, -limit), limit)
        }
    }
}

// MARK: - Spotlight Overlay View

/// 対象ボタンをスポットライトで切り抜き、横に機能解説ポップアップカードを表示するオーバーレイ。
public struct OnboardingSpotlightOverlay: View {
    @ObservedObject public var controller: OnboardingTutorialController
    public let anchors: [TutorialAnchorID: Anchor<CGRect>]
    public let accentColor: Color

    @State private var measuredCardHeight: CGFloat = TutorialPopoverLayout.estimatedCardHeight

    private let spotlightAnimation = Animation.spring(response: 0.34, dampingFraction: 0.82)

    public init(
        controller: OnboardingTutorialController,
        anchors: [TutorialAnchorID: Anchor<CGRect>],
        accentColor: Color
    ) {
        self.controller = controller
        self.anchors = anchors
        self.accentColor = accentColor
    }

    public var body: some View {
        if let step = controller.currentStep {
            GeometryReader { proxy in
                let containerSize = proxy.size
                let containerRect = CGRect(origin: .zero, size: containerSize)
                let rawTargetRect = anchors[step.id].map { proxy[$0] }
                let visibleTargetRect: CGRect? = rawTargetRect.flatMap { rect in
                    TutorialPopoverLayout.isTargetVisible(rect, in: containerRect) ? rect : nil
                }
                let cutoutRect: CGRect? = visibleTargetRect.map {
                    $0.insetBy(
                        dx: -TutorialPopoverLayout.spotlightPadding,
                        dy: -TutorialPopoverLayout.spotlightPadding
                    )
                }

                let placement = TutorialPopoverLayout.computePlacement(
                    targetRect: visibleTargetRect,
                    containerSize: containerSize,
                    preferredEdge: step.preferredEdge,
                    cardSize: CGSize(
                        width: TutorialPopoverLayout.cardWidth,
                        height: measuredCardHeight
                    )
                )

                ZStack(alignment: .topLeading) {
                    backdropLayer(cutoutRect: cutoutRect)

                    if let cutoutRect {
                        highlightRing(rect: cutoutRect)
                    }

                    popoverCard(step: step, placement: placement)
                        .frame(width: placement.cardFrame.width)
                        .background(
                            GeometryReader { cardProxy in
                                Color.clear.preference(
                                    key: TutorialCardHeightPreferenceKey.self,
                                    value: cardProxy.size.height
                                )
                            }
                        )
                        .position(
                            x: placement.cardFrame.midX,
                            y: placement.cardFrame.midY
                        )
                        .animation(spotlightAnimation, value: placement.cardFrame)
                        .animation(spotlightAnimation, value: controller.currentStepIndex)

                    keyboardShortcutBindings
                }
                .onPreferenceChange(TutorialCardHeightPreferenceKey.self) { newHeight in
                    if newHeight > 0, abs(newHeight - measuredCardHeight) > 0.5 {
                        measuredCardHeight = newHeight
                    }
                }
            }
            .ignoresSafeArea()
            .transition(.opacity.animation(.easeInOut(duration: 0.2)))
        }
    }

    // MARK: - Backdrop & Spotlight Ring

    @ViewBuilder
    private func backdropLayer(cutoutRect: CGRect?) -> some View {
        Group {
            if let cutoutRect {
                SpotlightCutoutShape(
                    cutoutRect: cutoutRect,
                    cornerRadius: TutorialPopoverLayout.spotlightCornerRadius
                )
                .fill(Color.black.opacity(0.68), style: FillStyle(eoFill: true))
                .animation(spotlightAnimation, value: cutoutRect)
            } else {
                Rectangle()
                    .fill(Color.black.opacity(0.68))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // チュートリアル表示中は背面の誤操作をブロック
        }
    }

    private func highlightRing(rect: CGRect) -> some View {
        RoundedRectangle(
            cornerRadius: TutorialPopoverLayout.spotlightCornerRadius,
            style: .continuous
        )
        .strokeBorder(accentColor, lineWidth: 2)
        .shadow(color: accentColor.opacity(0.45), radius: 8, x: 0, y: 0)
        .shadow(color: accentColor.opacity(0.22), radius: 16, x: 0, y: 0)
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .allowsHitTesting(false)
        .animation(spotlightAnimation, value: rect)
    }

    // MARK: - Popover Card

    private func popoverCard(
        step: TutorialStep,
        placement: TutorialPopoverLayout.Placement
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader(step: step)

            VStack(alignment: .leading, spacing: 7) {
                Text(step.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(step.description)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                if let hint = step.shortcutHint, !hint.isEmpty {
                    HStack(spacing: 6) {
                        Text("ショートカット")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(StudioPalette.inkTertiary)
                        StudioKeycap(hint)
                    }
                    .padding(.top, 2)
                }
            }

            Rectangle()
                .fill(StudioPalette.hairline)
                .frame(height: 1)

            cardFooter
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudioPalette.elevatedSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudioPalette.specularBorder, lineWidth: 1)
        )
        .overlay {
            if let pointerEdge = placement.pointerEdge {
                pointerAttachment(edge: pointerEdge, offset: placement.pointerOffset)
            }
        }
        .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 10)
        .shadow(color: Color.black.opacity(0.25), radius: 6, x: 0, y: 2)
    }

    private func cardHeader(step: TutorialStep) -> some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(accentColor.opacity(0.16))
                    .frame(width: 26, height: 26)
                Image(systemName: step.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            Text("\(controller.currentStepIndex + 1) / \(max(controller.steps.count, 1))")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(StudioPalette.inkSecondary)

            Spacer(minLength: 8)

            Button {
                controller.skip()
            } label: {
                HStack(spacing: 3) {
                    Text("スキップ")
                        .font(.system(size: 11, weight: .medium))
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(StudioPalette.inkTertiary)
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: accentColor, compact: true))
            .accessibilityLabel("チュートリアルをスキップ")
        }
    }

    private var cardFooter: some View {
        HStack(spacing: 8) {
            progressDots

            Spacer(minLength: 8)

            if !controller.isFirstStep {
                Button("戻る") {
                    controller.previous()
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
            }

            Button(controller.isLastStep ? "はじめる" : "次へ") {
                controller.next()
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
        }
    }

    private var progressDots: some View {
        HStack(spacing: 5) {
            ForEach(0..<controller.steps.count, id: \.self) { index in
                let isCurrent = index == controller.currentStepIndex
                Capsule(style: .continuous)
                    .fill(isCurrent ? accentColor : StudioPalette.inkTertiary.opacity(0.35))
                    .frame(width: isCurrent ? 14 : 5, height: 5)
                    .animation(spotlightAnimation, value: controller.currentStepIndex)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("ステップ \(controller.currentStepIndex + 1) / \(controller.steps.count)")
    }

    // MARK: - Pointer Indicator

    @ViewBuilder
    private func pointerAttachment(edge: TutorialPopupEdge, offset: CGFloat) -> some View {
        let width = TutorialPopoverLayout.pointerWidth
        let depth = TutorialPopoverLayout.pointerDepth

        GeometryReader { cardProxy in
            let cardW = cardProxy.size.width
            let cardH = cardProxy.size.height

            Group {
                switch edge {
                case .leading:
                    TutorialPointerTriangle(edge: .leading)
                        .fill(StudioPalette.elevatedSurface)
                        .overlay(
                            TutorialPointerStroke(edge: .leading)
                                .stroke(StudioPalette.specularBorder, lineWidth: 1)
                        )
                        .frame(width: depth, height: width)
                        .position(x: -depth / 2 + 1, y: cardH / 2 + offset)

                case .trailing:
                    TutorialPointerTriangle(edge: .trailing)
                        .fill(StudioPalette.elevatedSurface)
                        .overlay(
                            TutorialPointerStroke(edge: .trailing)
                                .stroke(StudioPalette.specularBorder, lineWidth: 1)
                        )
                        .frame(width: depth, height: width)
                        .position(x: cardW + depth / 2 - 1, y: cardH / 2 + offset)

                case .top:
                    TutorialPointerTriangle(edge: .top)
                        .fill(StudioPalette.elevatedSurface)
                        .overlay(
                            TutorialPointerStroke(edge: .top)
                                .stroke(StudioPalette.specularBorder, lineWidth: 1)
                        )
                        .frame(width: width, height: depth)
                        .position(x: cardW / 2 + offset, y: -depth / 2 + 1)

                case .bottom:
                    TutorialPointerTriangle(edge: .bottom)
                        .fill(StudioPalette.elevatedSurface)
                        .overlay(
                            TutorialPointerStroke(edge: .bottom)
                                .stroke(StudioPalette.specularBorder, lineWidth: 1)
                        )
                        .frame(width: width, height: depth)
                        .position(x: cardW / 2 + offset, y: cardH + depth / 2 - 1)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: - Keyboard Shortcuts

    private var keyboardShortcutBindings: some View {
        ZStack {
            Button("") {
                controller.skip()
            }
            .keyboardShortcut(.escape, modifiers: [])

            Button("") {
                controller.next()
            }
            .keyboardShortcut(.rightArrow, modifiers: [])

            Button("") {
                controller.next()
            }
            .keyboardShortcut(.return, modifiers: [])

            Button("") {
                if !controller.isFirstStep {
                    controller.previous()
                }
            }
            .keyboardShortcut(.leftArrow, modifiers: [])
            .disabled(controller.isFirstStep)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Supporting Shapes & PreferenceKey

private struct SpotlightCutoutShape: Shape {
    var cutoutRect: CGRect
    var cornerRadius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            AnimatablePair(
                AnimatablePair(cutoutRect.origin.x, cutoutRect.origin.y),
                AnimatablePair(cutoutRect.size.width, cutoutRect.size.height)
            )
        }
        set {
            cutoutRect = CGRect(
                x: newValue.first.first,
                y: newValue.first.second,
                width: max(0, newValue.second.first),
                height: max(0, newValue.second.second)
            )
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addRoundedRect(
            in: cutoutRect,
            cornerSize: CGSize(width: cornerRadius, height: cornerRadius),
            style: .continuous
        )
        return path
    }
}

private struct TutorialPointerTriangle: Shape {
    let edge: TutorialPopupEdge

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch edge {
        case .leading:
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .trailing:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        case .top:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        path.closeSubpath()
        return path
    }
}

private struct TutorialPointerStroke: Shape {
    let edge: TutorialPopupEdge

    func path(in rect: CGRect) -> Path {
        var path = Path()
        switch edge {
        case .leading:
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .trailing:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        case .top:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        return path
    }
}

private struct TutorialCardHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}
