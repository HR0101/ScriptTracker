import AppKit
import SwiftUI

// MARK: - Studio Dark Crisp Flat Palette (Zero Gradients, Sharp Contrast)

public enum StudioPalette {
    /// 最背面ウィンドウシャーシ (Obsidian Deep #111116)
    public static let chassisBase = Color(red: 0.067, green: 0.067, blue: 0.086)
    /// サイドバー・外殻サーフェス (Obsidian Sidebar #16161D)
    public static let shellSurface = Color(red: 0.086, green: 0.086, blue: 0.114)
    /// メインステージ・インセットキャンバス (Obsidian Editor #1E1E26)
    public static let canvasSurface = Color(red: 0.118, green: 0.118, blue: 0.149)
    /// パネル・カード・スライダー溝 (#252530)
    public static let cardSurface = Color(red: 0.145, green: 0.145, blue: 0.188)
    /// ホバー・キーキャップ・ポップオーバー (#2F2F3D)
    public static let elevatedSurface = Color(red: 0.184, green: 0.184, blue: 0.239)

    /// 本文インク（くっきり高コントラスト #F3F2F8）
    public static let inkPrimary = Color(red: 0.953, green: 0.949, blue: 0.973)
    /// セカンダリ文字 (#A8A6BC)
    public static let inkSecondary = Color(red: 0.659, green: 0.651, blue: 0.737)
    /// 刻印・マイクロラベル (#716F87)
    public static let inkTertiary = Color(red: 0.443, green: 0.435, blue: 0.529)

    /// パキッとしたObsidianパープル＆シグナルカラー
    public static let obsidianPurple = Color(red: 0.545, green: 0.361, blue: 0.965)      // #8B5CF6
    public static let obsidianPurpleBright = Color(red: 0.655, green: 0.545, blue: 0.980) // #A78BFA
    public static let obsidianPurpleSurface = Color(red: 0.145, green: 0.106, blue: 0.243) // #251B3E
    public static let onAirRed = Color(red: 0.545, green: 0.361, blue: 0.965)             // LIVE状態をObsidianパープルに統一
    public static let signalAmber = Color(red: 1.0, green: 0.651, blue: 0.0)
    public static let signalEmerald = Color(red: 0.0, green: 0.800, blue: 0.522)
    public static let signalCyan = Color(red: 0.0, green: 0.780, blue: 1.0)

    /// ソリッド 1px ボーダー階層（Obsidianスレート調・グラデーション不使用）
    public static let hairline = Color(red: 0.188, green: 0.188, blue: 0.243)
    public static let hairlineSubtle = Color(red: 0.149, green: 0.149, blue: 0.196)
    public static let specularBorder = Color(red: 0.247, green: 0.247, blue: 0.322)
    public static let recessedBorder = Color(red: 0.169, green: 0.169, blue: 0.220)
    public static let strongBorder = Color(red: 0.341, green: 0.333, blue: 0.447)

    public static let chassisNSColor = NSColor(red: 0.067, green: 0.067, blue: 0.086, alpha: 1.0)
}

// MARK: - Studio Divider (Solid 1px crisp line, zero gradients)

public struct StudioDivider: View {
    public enum Orientation { case horizontal, vertical }
    public enum Style { case hairline, etched, fade }

    private let orientation: Orientation
    private let style: Style

    public init(_ orientation: Orientation = .horizontal, style: Style = .hairline) {
        self.orientation = orientation
        self.style = style
    }

    public var body: some View {
        switch orientation {
        case .horizontal:
            Rectangle()
                .fill(style == .etched ? StudioPalette.specularBorder : StudioPalette.hairline)
                .frame(height: 1)
        case .vertical:
            Rectangle()
                .fill(StudioPalette.hairline)
                .frame(width: 1)
        }
    }
}

// MARK: - Micro Section Engraving Label

public struct StudioSectionLabel: View {
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title.uppercased())
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .tracking(1.3)
            .foregroundStyle(StudioPalette.inkTertiary)
    }
}

// MARK: - Crisp Flat Keycap Badge

public struct StudioKeycap: View {
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundStyle(StudioPalette.inkPrimary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(StudioPalette.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(StudioPalette.strongBorder, lineWidth: 1)
            )
    }
}

// MARK: - Crisp Flat Studio ButtonStyle (Zero Gradients, Zero Fuzzy Shadows)

public enum StudioButtonVariant {
    case primary
    case secondary
    case ghost
    case destructive
}

public struct StudioButtonStyle: ButtonStyle {
    private let variant: StudioButtonVariant
    private let accent: Color
    private let compact: Bool

    public init(_ variant: StudioButtonVariant = .secondary, accent: Color = StudioPalette.obsidianPurple, compact: Bool = false) {
        self.variant = variant
        self.accent = accent
        self.compact = compact
    }

    public func makeBody(configuration: Configuration) -> some View {
        StudioButtonBody(
            configuration: configuration,
            variant: variant,
            accent: accent,
            compact: compact
        )
    }

    private struct StudioButtonBody: View {
        let configuration: Configuration
        let variant: StudioButtonVariant
        let accent: Color
        let compact: Bool
        @State private var isHovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .font(.system(size: compact ? 11 : 12, weight: variant == .primary ? .bold : .semibold))
                .foregroundStyle(foregroundColor)
                .padding(.horizontal, compact ? 9 : 12)
                .padding(.vertical, compact ? 5 : 7)
                .background(backgroundShape)
                .overlay(borderOverlay)
                .scaleEffect(
                    x: configuration.isPressed && !reduceMotion ? (compact ? 1.05 : 1.07) : 1.0,
                    y: configuration.isPressed && !reduceMotion ? (compact ? 0.92 : 0.90) : 1.0,
                    anchor: .center
                )
                .brightness(configuration.isPressed ? -0.03 : 0)
                .animation(
                    reduceMotion
                        ? ElasticMotion.microFade
                        : (configuration.isPressed ? ElasticMotion.squishPress : ElasticMotion.squishRelease),
                    value: configuration.isPressed
                )
                .animation(.easeOut(duration: 0.10), value: isHovered)
                .onHover { isHovered = $0 }
                .onChange(of: configuration.isPressed) { _, pressed in
                    if pressed {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                }
        }

        private var foregroundColor: Color {
            switch variant {
            case .primary:
                return StudioPalette.inkPrimary
            case .secondary:
                return StudioPalette.inkPrimary
            case .ghost:
                return isHovered ? StudioPalette.inkPrimary : StudioPalette.inkSecondary
            case .destructive:
                return StudioPalette.onAirRed
            }
        }

        @ViewBuilder
        private var backgroundShape: some View {
            let radius: CGFloat = compact ? 6 : 8
            switch variant {
            case .primary:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(isHovered ? accent.opacity(0.90) : accent)
            case .secondary:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(isHovered ? StudioPalette.elevatedSurface : StudioPalette.cardSurface)
            case .ghost:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(isHovered ? StudioPalette.cardSurface : Color.clear)
            case .destructive:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(StudioPalette.onAirRed.opacity(isHovered ? 0.24 : 0.14))
            }
        }

        @ViewBuilder
        private var borderOverlay: some View {
            let radius: CGFloat = compact ? 6 : 8
            switch variant {
            case .primary:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(accent, lineWidth: 1)
            case .secondary:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(isHovered ? StudioPalette.strongBorder : StudioPalette.specularBorder, lineWidth: 1)
            case .ghost:
                EmptyView()
            case .destructive:
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(StudioPalette.onAirRed, lineWidth: 1)
            }
        }
    }
}

// MARK: - Studio Segmented Control (Crisp Solid Pill)

public struct StudioSegmentedItem<Value: Hashable>: Identifiable {
    public let value: Value
    public let label: String
    public let systemImage: String?
    public var id: Value { value }

    public init(_ value: Value, label: String, systemImage: String? = nil) {
        self.value = value
        self.label = label
        self.systemImage = systemImage
    }
}

private struct StudioSegmentFramesKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

public struct StudioSegmentedControl<Value: Hashable>: View {
    @Binding private var selection: Value
    private let items: [StudioSegmentedItem<Value>]
    private let accent: Color
    private let compact: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredValue: Value?
    @State private var tabFrames: [Int: CGRect] = [:]
    @State private var pillMinX: CGFloat = 0
    @State private var pillMaxX: CGFloat = 0
    @State private var pillHeight: CGFloat = 26
    @State private var initialized = false
    @State private var lastSelectedIndex: Int = 0

    public init(
        selection: Binding<Value>,
        items: [StudioSegmentedItem<Value>],
        accent: Color = StudioPalette.obsidianPurple,
        compact: Bool = false
    ) {
        self._selection = selection
        self.items = items
        self.accent = accent
        self.compact = compact
    }

    private var selectedIndex: Int {
        items.firstIndex(where: { $0.value == selection }) ?? 0
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            if initialized && pillMaxX > pillMinX {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StudioPalette.elevatedSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(StudioPalette.strongBorder, lineWidth: 1)
                    )
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(accent)
                            .frame(width: 22, height: 2)
                            .offset(y: -1)
                    }
                    .frame(width: max(18, pillMaxX - pillMinX), height: pillHeight)
                    .offset(x: pillMinX)
            }

            HStack(spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                    let isSelected = selection == item.value
                    let isHovered = hoveredValue == item.value

                    Button {
                        select(index: idx, value: item.value)
                    } label: {
                        HStack(spacing: 5) {
                            if let icon = item.systemImage {
                                Image(systemName: icon)
                                    .font(.system(size: compact ? 10 : 11, weight: .bold))
                            }
                            Text(item.label)
                                .font(.system(size: compact ? 10.5 : 11.5, weight: isSelected ? .bold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? StudioPalette.inkPrimary : (isHovered ? StudioPalette.inkPrimary.opacity(0.85) : StudioPalette.inkSecondary))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, compact ? 5 : 6.5)
                        .background {
                            if !isSelected && isHovered {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(StudioPalette.cardSurface.opacity(0.7))
                            }
                        }
                        .background(
                            GeometryReader { proxy in
                                Color.clear.preference(
                                    key: StudioSegmentFramesKey.self,
                                    value: [idx: proxy.frame(in: .named("studioElasticSegSpace"))]
                                )
                            }
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.04, pressScaleY: 0.93, enableHaptic: false))
                    .onHover { hovering in
                        hoveredValue = hovering ? item.value : (hoveredValue == item.value ? nil : hoveredValue)
                    }
                }
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioPalette.chassisBase)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
        )
        .coordinateSpace(name: "studioElasticSegSpace")
        .onPreferenceChange(StudioSegmentFramesKey.self) { frames in
            let currentIdx = selectedIndex
            let prevRect = tabFrames[currentIdx]
            tabFrames = frames
            guard let rect = frames[currentIdx], rect.width > 1 else { return }
            if !initialized {
                pillMinX = rect.minX
                pillMaxX = rect.maxX
                pillHeight = rect.height
                lastSelectedIndex = currentIdx
                initialized = true
            } else if let prevRect, abs(prevRect.width - rect.width) > 1.5 || abs(prevRect.minX - rect.minX) > 1.5 {
                pillMinX = rect.minX
                pillMaxX = rect.maxX
                pillHeight = rect.height
            }
        }
        .onChange(of: selection) { _, _ in
            let newIdx = selectedIndex
            guard newIdx != lastSelectedIndex else { return }
            animatePill(from: lastSelectedIndex, to: newIdx)
            lastSelectedIndex = newIdx
        }
    }

    private func select(index: Int, value: Value) {
        guard value != selection else { return }
        let oldIdx = selectedIndex
        selection = value
        lastSelectedIndex = index
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        animatePill(from: oldIdx, to: index)
    }

    private func animatePill(from oldIndex: Int, to newIndex: Int) {
        guard let target = tabFrames[newIndex], target.width > 1 else { return }
        if reduceMotion {
            withAnimation(ElasticMotion.microFade) {
                pillMinX = target.minX
                pillMaxX = target.maxX
                pillHeight = target.height
            }
            return
        }
        let movingRight = newIndex > oldIndex
        withAnimation(movingRight ? ElasticMotion.elasticTabSlow : ElasticMotion.elasticTabFast) {
            pillMinX = target.minX
        }
        withAnimation(movingRight ? ElasticMotion.elasticTabFast : ElasticMotion.elasticTabSlow) {
            pillMaxX = target.maxX
            pillHeight = target.height
        }
    }
}

// MARK: - Studio Hardware Fader Slider (Zero Gradients)

public struct StudioFaderSlider: View {
    private let title: String
    @Binding private var value: Double
    private let range: ClosedRange<Double>
    private let step: Double
    private let valueLabel: String
    private let accent: Color
    private let defaultValue: Double?

    @State private var isDragging = false
    @State private var isHovered = false

    public init(
        title: String,
        value: Binding<Double>,
        in range: ClosedRange<Double>,
        step: Double = 1,
        valueLabel: String,
        accent: Color = StudioPalette.obsidianPurple,
        defaultValue: Double? = nil
    ) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
        self.valueLabel = valueLabel
        self.accent = accent
        self.defaultValue = defaultValue
    }

    private var normalized: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return min(max((value - range.lowerBound) / span, 0), 1)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                Spacer()
                Text(valueLabel)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(isDragging ? accent : StudioPalette.inkSecondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.chassisBase)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
            }

            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let thumbW: CGFloat = 12
                let usableW = max(1, width - thumbW)
                let thumbX = usableW * CGFloat(normalized)

                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(StudioPalette.chassisBase)
                        .frame(height: 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                        )

                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(accent)
                        .frame(width: max(4, thumbX + thumbW / 2), height: 6)

                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(isDragging ? StudioPalette.inkPrimary : StudioPalette.elevatedSurface)
                        .frame(width: thumbW, height: 17)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .strokeBorder(isDragging ? accent : (isHovered ? StudioPalette.inkPrimary : StudioPalette.strongBorder), lineWidth: 1.2)
                        )
                        .overlay(
                            Rectangle()
                                .fill(isDragging ? StudioPalette.chassisBase : accent)
                                .frame(width: 2, height: 8)
                        )
                        .scaleEffect(x: isDragging ? 1.12 : 1.0, y: isDragging ? 0.92 : 1.0)
                        .animation(isDragging ? ElasticMotion.squishPress : ElasticMotion.squishRelease, value: isDragging)
                        .offset(x: thumbX)
                }
                .frame(height: 20)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            isDragging = true
                            let clampedX = min(max(gesture.location.x - thumbW / 2, 0), usableW)
                            let ratio = Double(clampedX / usableW)
                            let raw = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                            let stepped = step > 0 ? (raw / step).rounded() * step : raw
                            let finalVal = min(max(stepped, range.lowerBound), range.upperBound)
                            if abs(finalVal - value) > 1e-6 {
                                value = finalVal
                            }
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
                .onTapGesture(count: 2) {
                    if let defaultValue {
                        withAnimation(ElasticMotion.rubberSnap) {
                            value = defaultValue
                        }
                    }
                }
            }
            .frame(height: 20)
            .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Studio Crisp Rocker ToggleStyle

public struct StudioToggleStyle: ToggleStyle {
    private let accent: Color

    public init(accent: Color = StudioPalette.obsidianPurple) {
        self.accent = accent
    }

    public func makeBody(configuration: Configuration) -> some View {
        Button {
            let turningOn = !configuration.isOn
            withAnimation(turningOn ? ElasticMotion.squishRelease : ElasticMotion.liquidClose) {
                configuration.isOn.toggle()
            }
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        } label: {
            HStack(spacing: 10) {
                configuration.label
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(StudioPalette.inkPrimary)
                Spacer()
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule(style: .continuous)
                        .fill(configuration.isOn ? accent : StudioPalette.chassisBase)
                        .frame(width: 36, height: 20)
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(
                                    configuration.isOn ? accent : StudioPalette.strongBorder,
                                    lineWidth: 1
                                )
                        )

                    Circle()
                        .fill(configuration.isOn ? StudioPalette.chassisBase : StudioPalette.inkSecondary)
                        .frame(width: 14, height: 14)
                        .padding(3)
                }
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.03, pressScaleY: 0.94, enableHaptic: false))
    }
}

// MARK: - Studio Search Field (Solid Crisp Border)

public struct StudioSearchField: View {
    @Binding private var text: String
    private let placeholder: String
    private let accent: Color
    private let focusTrigger: Int
    @FocusState private var isFocused: Bool

    public init(
        text: Binding<String>,
        placeholder: String = "原稿を検索...",
        accent: Color = StudioPalette.obsidianPurple,
        focusTrigger: Int = 0
    ) {
        self._text = text
        self.placeholder = placeholder
        self.accent = accent
        self.focusTrigger = focusTrigger
    }

    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(isFocused ? accent : StudioPalette.inkTertiary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 11.5))
                .foregroundStyle(StudioPalette.inkPrimary)
                .focused($isFocused)
                .onExitCommand {
                    if !text.isEmpty {
                        text = ""
                    } else {
                        isFocused = false
                    }
                }

            if !text.isEmpty {
                Button {
                    text = ""
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(StudioPalette.inkSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(StudioPalette.chassisBase)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    isFocused ? accent : StudioPalette.hairline,
                    lineWidth: isFocused ? 1.5 : 1
                )
        )
        .animation(.easeOut(duration: 0.12), value: isFocused)
        .onChange(of: focusTrigger) { _, _ in
            isFocused = true
        }
    }
}

// MARK: - Live Audio Oscilloscope (Isolated 30fps Canvas)

public struct LiveAudioOscilloscope: View {
    public let audioLevel: Float
    public let isActive: Bool
    public let accent: Color

    @State private var bars: [CGFloat] = Array(repeating: 0.08, count: 12)

    public init(audioLevel: Float, isActive: Bool, accent: Color) {
        self.audioLevel = audioLevel
        self.isActive = isActive
        self.accent = accent
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isActive)) { timeline in
            Canvas { context, size in
                let count = bars.count
                let spacing: CGFloat = 2.5
                let barW = max(1.5, (size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
                let midY = size.height / 2

                for i in 0..<count {
                    let normPos = abs(CGFloat(i) - CGFloat(count - 1) / 2.0) / CGFloat(max(1, count / 2))
                    let centerWeight = 1.0 - normPos * 0.55
                    let value = isActive ? bars[i] : 0.08
                    let h = max(2.5, size.height * value * centerWeight)
                    let rect = CGRect(x: CGFloat(i) * (barW + spacing), y: midY - h / 2, width: barW, height: h)
                    let path = Path(roundedRect: rect, cornerRadius: 1.5)
                    let barColor = isActive ? accent : StudioPalette.inkTertiary.opacity(0.4)
                    context.fill(path, with: .color(barColor))
                }
            }
            .onChange(of: timeline.date) { _, _ in
                let safeLevel = audioLevel.isFinite ? CGFloat(min(max(audioLevel, 0), 1)) : 0
                for i in bars.indices {
                    let jitter = CGFloat.random(in: 0.72...1.25)
                    let target = min(1.0, max(0.10, safeLevel * jitter))
                    let coeff: CGFloat = target > bars[i] ? 0.48 : 0.16
                    bars[i] += (target - bars[i]) * coeff
                }
            }
        }
        .frame(height: 18)
    }
}

// MARK: - 24-Segment Hardware LED Progress Gauge

public struct LEDProgressGauge: View {
    public let progress: Double
    public let alertLevel: CountdownAlertLevel
    public let accent: Color
    public let segments: Int

    public init(progress: Double, alertLevel: CountdownAlertLevel, accent: Color, segments: Int = 24) {
        self.progress = progress
        self.alertLevel = alertLevel
        self.accent = accent
        self.segments = segments
    }

    public var body: some View {
        Canvas { context, size in
            let count = max(1, segments)
            let gap: CGFloat = 2
            let segW = max(2, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let clamped = min(max(progress.isFinite ? progress : 0, 0), 1)
            let litCount = Int((clamped * Double(count)).rounded())

            for i in 0..<count {
                let rect = CGRect(x: CGFloat(i) * (segW + gap), y: 0, width: segW, height: size.height)
                let path = Path(roundedRect: rect, cornerRadius: 1)
                if i < litCount {
                    let frac = Double(i) / Double(count)
                    let segColor: Color
                    if alertLevel == .overtime {
                        segColor = StudioPalette.onAirRed
                    } else if frac > 0.82 {
                        segColor = StudioPalette.onAirRed
                    } else if frac > 0.65 {
                        segColor = StudioPalette.signalAmber
                    } else {
                        segColor = accent
                    }
                    context.fill(path, with: .color(segColor))
                } else {
                    context.fill(path, with: .color(StudioPalette.hairline))
                }
            }
        }
        .frame(height: 5)
    }
}

// MARK: - Subtle Studio Dot Grid Background

public struct StudioDotGridBackground: View {
    public init() {}

    public var body: some View {
        Canvas { context, size in
            let pitch: CGFloat = 22
            let dotSize: CGFloat = 1.1
            var y: CGFloat = 11
            while y < size.height {
                var x: CGFloat = 11
                while x < size.width {
                    let rect = CGRect(x: x, y: y, width: dotSize, height: dotSize)
                    context.fill(Path(ellipseIn: rect), with: .color(StudioPalette.hairlineSubtle))
                    x += pitch
                }
                y += pitch
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Seamless Window Chrome Configurator (AppKit Bridge)

public struct WindowChromeConfigurator: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configure(window: view.window)
        }
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(window: nsView.window)
        }
    }

    private func configure(window: NSWindow?) {
        guard let window else { return }
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = false
        window.backgroundColor = StudioPalette.chassisNSColor
        window.appearance = NSAppearance(named: .darkAqua)
    }
}
