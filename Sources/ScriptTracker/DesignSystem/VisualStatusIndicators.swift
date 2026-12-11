import SwiftUI

// MARK: - Visual Activity State (Zero-Text Status Semantics)

public enum VisualActivityState: Equatable, Sendable {
    case idle
    case live
    case demo
    case starting
    case warning

    var accessibilityDescription: String {
        switch self {
        case .idle: return "待機中"
        case .live: return "音声追従中"
        case .demo: return "デモ再生中"
        case .starting: return "起動中"
        case .warning: return "注意が必要"
        }
    }
}

// MARK: - VisualStatusBeacon

/// 文字に頼らず脈動リング・ドット・回転インジケータで動作状態を伝えるネイティブ風ビーコン
public struct VisualStatusBeacon: View {
    public let state: VisualActivityState
    public let accent: Color
    public let size: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing: Bool = false
    @State private var isSpinning: Bool = false

    public init(
        state: VisualActivityState,
        accent: Color = StudioPalette.obsidianPurple,
        size: CGFloat = 8
    ) {
        self.state = state
        self.accent = accent
        self.size = size
    }

    private var coreColor: Color {
        switch state {
        case .idle:
            return StudioPalette.inkTertiary.opacity(0.65)
        case .live:
            return accent
        case .demo, .starting, .warning:
            return StudioPalette.signalAmber
        }
    }

    private var shouldPulse: Bool {
        (state == .live || state == .demo) && !reduceMotion
    }

    public var body: some View {
        ZStack {
            if state == .starting {
                Circle()
                    .stroke(StudioPalette.signalAmber.opacity(0.24), lineWidth: 1.5)
                    .frame(width: size + 4, height: size + 4)

                Circle()
                    .trim(from: 0, to: 0.34)
                    .stroke(StudioPalette.signalAmber, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: size + 4, height: size + 4)
                    .rotationEffect(.degrees(isSpinning && !reduceMotion ? 360 : 0))
                    .animation(
                        reduceMotion ? nil : .linear(duration: 0.95).repeatForever(autoreverses: false),
                        value: isSpinning
                    )
            } else if shouldPulse {
                Circle()
                    .stroke(coreColor.opacity(isPulsing ? 0.0 : 0.65), lineWidth: 1.4)
                    .frame(width: size, height: size)
                    .scaleEffect(isPulsing ? 2.15 : 1.0)
                    .animation(
                        .easeOut(duration: 1.35).repeatForever(autoreverses: false),
                        value: isPulsing
                    )
            } else if state == .live || state == .demo || state == .warning {
                Circle()
                    .fill(coreColor.opacity(0.22))
                    .frame(width: size + 5, height: size + 5)
            }

            Circle()
                .fill(coreColor)
                .frame(width: size, height: size)
                .overlay {
                    if state == .idle {
                        Circle()
                            .strokeBorder(StudioPalette.strongBorder.opacity(0.65), lineWidth: 0.75)
                    }
                }
        }
        .frame(width: max(size + 6, 12), height: max(size + 6, 12))
        .onAppear { syncAnimationState() }
        .onChange(of: state) { _, _ in syncAnimationState() }
        .onChange(of: reduceMotion) { _, _ in syncAnimationState() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(state.accessibilityDescription)
    }

    private func syncAnimationState() {
        isPulsing = shouldPulse
        isSpinning = (state == .starting && !reduceMotion)
    }
}

// MARK: - VisualLivePill

/// "ON AIR" / "DEMO" のテキストを使わず、脈動ビーコンと極小波形バー（または再生アイコン）で稼働中を示す
public struct VisualLivePill: View {
    public let isDemo: Bool
    public let audioLevel: Float
    public let accent: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        isDemo: Bool,
        audioLevel: Float = 0.35,
        accent: Color = StudioPalette.obsidianPurple
    ) {
        self.isDemo = isDemo
        self.audioLevel = audioLevel
        self.accent = accent
    }

    private var tint: Color {
        isDemo ? StudioPalette.signalAmber : accent
    }

    private var helpText: String {
        isDemo ? "デモ再生中" : "音声追従中"
    }

    public var body: some View {
        HStack(spacing: 5) {
            VisualStatusBeacon(
                state: isDemo ? .demo : .live,
                accent: accent,
                size: 6
            )

            if isDemo {
                Image(systemName: "play.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(tint)
            } else {
                miniWaveform
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(0.14))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.45), lineWidth: 0.9)
        )
        .help(helpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(helpText)
    }

    private var miniWaveform: some View {
        let clamped = audioLevel.isFinite ? CGFloat(min(max(audioLevel, 0.12), 1.0)) : 0.3
        let multipliers: [CGFloat] = [0.55, 1.0, 0.72, 0.42]
        return HStack(spacing: 1.8) {
            ForEach(0..<multipliers.count, id: \.self) { index in
                let height = max(3.5, min(11.0, 11.0 * clamped * multipliers[index] + 1.5))
                Capsule(style: .continuous)
                    .fill(tint)
                    .frame(width: 2, height: reduceMotion ? 6.5 : height)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: clamped)
            }
        }
        .frame(height: 11)
        .accessibilityHidden(true)
    }
}

// MARK: - VisualPaceBalanceMeter

/// "STANDBY" / "ON PACE" の文字を排したセンターゼロ型ペースバランスゲージ
public struct VisualPaceBalanceMeter: View {
    public let isActive: Bool
    public let deltaSeconds: Double
    public let isOvertime: Bool
    public let accent: Color

    public init(
        isActive: Bool,
        deltaSeconds: Double,
        isOvertime: Bool,
        accent: Color = StudioPalette.obsidianPurple
    ) {
        self.isActive = isActive
        self.deltaSeconds = deltaSeconds
        self.isOvertime = isOvertime
        self.accent = accent
    }

    /// -1.0（大幅遅れ）〜 0.0（適正）〜 +1.0（余裕）
    private var normalizedOffset: Double {
        guard isActive, deltaSeconds.isFinite else { return 0 }
        let clamped = min(max(deltaSeconds / 45.0, -1.0), 1.0)
        return clamped
    }

    private var indicatorColor: Color {
        guard isActive else { return StudioPalette.inkTertiary }
        if isOvertime { return StudioPalette.onAirRed }
        if deltaSeconds > 10 { return StudioPalette.signalEmerald }
        if deltaSeconds < -10 { return StudioPalette.signalAmber }
        return accent
    }

    private var statusHelpText: String {
        guard isActive else { return "発表開始前の待機状態" }
        if isOvertime { return "目標時間を超過しています" }
        let rounded = Int(abs(deltaSeconds).rounded())
        if deltaSeconds > 10 { return "予定より約\(rounded)秒余裕があります" }
        if deltaSeconds < -10 { return "予定より約\(rounded)秒遅れています" }
        return "ちょうど良いペースです"
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let midX = width * 0.5
            let usableHalf = max(1, (width - 10) * 0.5)
            let markerX = midX + CGFloat(normalizedOffset) * usableHalf

            ZStack {
                // Track
                Capsule(style: .continuous)
                    .fill(StudioPalette.chassisBase)
                    .frame(height: 5)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 0.75)
                    )

                // Center target notch
                Rectangle()
                    .fill(StudioPalette.strongBorder)
                    .frame(width: 1.5, height: 10)
                    .position(x: midX, y: geo.size.height * 0.5)

                // Active deviation fill from center to marker
                if isActive && abs(normalizedOffset) > 0.04 {
                    let barWidth = abs(markerX - midX)
                    let barCenterX = (midX + markerX) * 0.5
                    Capsule(style: .continuous)
                        .fill(indicatorColor.opacity(0.65))
                        .frame(width: barWidth, height: 3.5)
                        .position(x: barCenterX, y: geo.size.height * 0.5)
                }

                // Marker puck
                Circle()
                    .fill(indicatorColor)
                    .frame(width: isActive ? 8 : 6, height: isActive ? 8 : 6)
                    .overlay(
                        Circle()
                            .strokeBorder(StudioPalette.canvasSurface, lineWidth: 1)
                    )
                    .position(x: markerX, y: geo.size.height * 0.5)
            }
        }
        .frame(width: 62, height: 14)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(isActive ? indicatorColor.opacity(0.10) : StudioPalette.cardSurface.opacity(0.6))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(isActive ? indicatorColor.opacity(0.32) : StudioPalette.hairline, lineWidth: 0.75)
        )
        .animation(.easeOut(duration: 0.2), value: normalizedOffset)
        .animation(.easeOut(duration: 0.2), value: isActive)
        .help(statusHelpText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("発表ペース")
        .accessibilityValue(statusHelpText)
    }
}

// MARK: - VisualEngineBadge

/// 音声認識エンジンの種別と稼働状態をテキストなしでアイコン＋ビーコンで表す
public struct VisualEngineBadge: View {
    public let engineType: SpeechEngineType
    public let isListening: Bool
    public let isStarting: Bool
    public let isFallback: Bool

    public init(
        engineType: SpeechEngineType,
        isListening: Bool,
        isStarting: Bool,
        isFallback: Bool
    ) {
        self.engineType = engineType
        self.isListening = isListening
        self.isStarting = isStarting
        self.isFallback = isFallback
    }

    private var beaconState: VisualActivityState {
        if isListening { return .live }
        if isStarting { return .starting }
        if isFallback { return .warning }
        return .idle
    }

    private var engineSymbol: String {
        if isFallback { return "waveform" }
        switch engineType {
        case .appleSpeech:
            return "waveform"
        case .cohereNanoLocal:
            return "desktopcomputer"
        case .cohereAPI:
            return "cloud"
        }
    }

    private var iconTint: Color {
        if isListening { return StudioPalette.onAirRed }
        if isStarting || isFallback { return StudioPalette.signalAmber }
        return StudioPalette.inkSecondary
    }

    private var tooltipText: String {
        let engineName: String = {
            if isFallback { return "Apple 音声認識（自動切替中）" }
            switch engineType {
            case .appleSpeech: return "Apple 音声認識"
            case .cohereNanoLocal: return "Cohere ローカル認識"
            case .cohereAPI: return "Cohere クラウド認識"
            }
        }()
        if isListening { return "\(engineName)・音声追従中" }
        if isStarting { return "\(engineName)・ローカルサーバー起動中" }
        return "\(engineName)・待機中"
    }

    public var body: some View {
        HStack(spacing: 5) {
            VisualStatusBeacon(
                state: beaconState,
                accent: StudioPalette.onAirRed,
                size: 6
            )

            Image(systemName: engineSymbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(iconTint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3.5)
        .background(
            Capsule(style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(
                    isListening ? StudioPalette.onAirRed.opacity(0.45) : StudioPalette.hairline,
                    lineWidth: 0.75
                )
        )
        .help(tooltipText)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tooltipText)
    }
}

// MARK: - NativeSectionHeader

/// 英語大文字の刻印ラベルに代わる、SF Symbol + 日本語の落ち着いたネイティブ風セクション見出し
public struct NativeSectionHeader: View {
    public let title: String
    public let systemImage: String
    public let accent: Color

    public init(
        _ title: String,
        systemImage: String,
        accent: Color = StudioPalette.inkSecondary
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
    }

    public var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(accent)
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(StudioPalette.inkSecondary)
        }
    }
}

// MARK: - VisualCheckGlyph

/// "READY" / "CHECK" / "ACTION" のテキストバッジを排したプリフライト状態グリフ
public enum VisualCheckSeverity: Equatable, Sendable {
    case ok
    case warning
    case error

    var symbolName: String {
        switch self {
        case .ok: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .ok: return StudioPalette.signalEmerald
        case .warning: return StudioPalette.signalAmber
        case .error: return StudioPalette.onAirRed
        }
    }

    var label: String {
        switch self {
        case .ok: return "準備完了"
        case .warning: return "確認が必要"
        case .error: return "対応が必要"
        }
    }
}

public struct VisualCheckGlyph: View {
    public let severity: VisualCheckSeverity

    public init(severity: VisualCheckSeverity) {
        self.severity = severity
    }

    public var body: some View {
        Image(systemName: severity.symbolName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(severity.color)
            .frame(width: 24, height: 24)
            .background(
                Circle()
                    .fill(severity.color.opacity(0.14))
            )
            .overlay(
                Circle()
                    .strokeBorder(severity.color.opacity(0.35), lineWidth: 0.75)
            )
            .help(severity.label)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(severity.label)
    }
}
