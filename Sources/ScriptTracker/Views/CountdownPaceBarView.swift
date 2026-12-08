import SwiftUI

public struct CountdownPillView: View {
    private let metrics: PresentationPaceMetrics
    private let isTimerRunning: Bool
    @Binding private var targetMinutes: Double
    @Binding private var enableSoundAlert: Bool
    private let accentColor: Color
    private let onToggleTimer: () -> Void
    private let onResetTimer: () -> Void
    private let onSelectMinutes: (Double) -> Void

    @State private var isPopoverPresented: Bool = false
    @State private var isPillHovered: Bool = false

    private let presetMinutes: [Double] = [1, 3, 5, 7, 10, 15, 20, 30]
    private let minMinutes: Double = 1
    private let maxMinutes: Double = 60

    public init(
        metrics: PresentationPaceMetrics,
        isTimerRunning: Bool,
        targetMinutes: Binding<Double>,
        enableSoundAlert: Binding<Bool>,
        accentColor: Color,
        onToggleTimer: @escaping () -> Void,
        onResetTimer: @escaping () -> Void,
        onSelectMinutes: @escaping (Double) -> Void
    ) {
        self.metrics = metrics
        self.isTimerRunning = isTimerRunning
        self._targetMinutes = targetMinutes
        self._enableSoundAlert = enableSoundAlert
        self.accentColor = accentColor
        self.onToggleTimer = onToggleTimer
        self.onResetTimer = onResetTimer
        self.onSelectMinutes = onSelectMinutes
    }

    private var elapsedRatio: Double {
        guard metrics.targetDuration > 0 else { return 0 }
        return min(max(metrics.elapsedTime / metrics.targetDuration, 0), 1)
    }

    public var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                // Play / Pause hardware key
                Button(action: onToggleTimer) {
                    Image(systemName: isTimerRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(isTimerRunning ? statusForegroundColor : accentColor)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(StudioPalette.elevatedSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(StudioPalette.specularBorder, lineWidth: 0.75)
                        )
                }
                .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.09, pressScaleY: 0.88))
                .help(isTimerRunning ? "タイマーを一時停止" : "タイマーを単独開始")

                // Master Timecode Readout
                Button {
                    isPopoverPresented.toggle()
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(formattedCountdownText)
                            .font(.system(size: 20, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                            .foregroundStyle(statusForegroundColor)

                        Spacer(minLength: 4)

                        VStack(alignment: .trailing, spacing: 1) {
                            Text(metrics.alertLevel == .overtime ? "OVER" : "REMAIN")
                                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                .tracking(1.0)
                                .foregroundStyle(metrics.alertLevel == .overtime ? StudioPalette.onAirRed : StudioPalette.inkTertiary)
                            Text("\(Int(targetMinutes))m")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(StudioPalette.inkSecondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { isPillHovered = $0 }
                .help("クリックして目標発表時間を設定")
                .popover(isPresented: $isPopoverPresented, arrowEdge: .trailing) {
                    timerSettingsPopover
                }
            }

            // 24-segment hardware LED progress gauge
            LEDProgressGauge(
                progress: elapsedRatio,
                alertLevel: metrics.alertLevel,
                accent: accentColor,
                segments: 24
            )
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudioPalette.chassisBase)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(pillBorderColor, lineWidth: 0.9)
        )
        .animation(.easeInOut(duration: 0.2), value: metrics.alertLevel)
    }

    private var timerSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                StudioSectionLabel("MASTER TIMECODE")
                Spacer()
                Text("目標 \(Int(targetMinutes))分")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accentColor.opacity(0.14)))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                ForEach(presetMinutes, id: \.self) { minutes in
                    let isSelected = Int(targetMinutes) == Int(minutes)
                    Button {
                        applyMinutes(minutes)
                    } label: {
                        Text("\(Int(minutes))m")
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .foregroundStyle(isSelected ? Color(red: 0.05, green: 0.06, blue: 0.08) : StudioPalette.inkPrimary)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? accentColor : StudioPalette.cardSurface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isSelected ? Color.white.opacity(0.25) : StudioPalette.hairline, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.07, pressScaleY: 0.90))
                }
            }

            StudioFaderSlider(
                title: "発表時間（分）",
                value: Binding(
                    get: { min(max(targetMinutes, minMinutes), maxMinutes) },
                    set: { applyMinutes($0.rounded()) }
                ),
                in: minMinutes...maxMinutes,
                step: 1,
                valueLabel: "\(Int(targetMinutes)) 分",
                accent: accentColor,
                defaultValue: 5
            )

            StudioDivider(.horizontal, style: .etched)

            Toggle("00:00で通知音を鳴らす", isOn: $enableSoundAlert)
                .toggleStyle(StudioToggleStyle(accent: accentColor))

            HStack(spacing: 8) {
                Button(action: onToggleTimer) {
                    Label(isTimerRunning ? "一時停止" : "開始", systemImage: isTimerRunning ? "pause.fill" : "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))

                Button(action: onResetTimer) {
                    Label("リセット", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
            }
        }
        .padding(16)
        .frame(width: 290)
        .background(StudioPalette.shellSurface)
    }

    private func applyMinutes(_ value: Double) {
        let clamped = min(max(value, minMinutes), maxMinutes)
        targetMinutes = clamped
        onSelectMinutes(clamped)
    }

    private var formattedCountdownText: String {
        let remaining = metrics.countdownRemaining
        if metrics.alertLevel == .overtime || remaining < 0 {
            let overSeconds = max(0, Int(abs(remaining)))
            return "+\(Self.formatMMSS(overSeconds))"
        } else {
            let secs = Int(ceil(max(0, remaining)))
            return Self.formatMMSS(secs)
        }
    }

    private var statusForegroundColor: Color {
        switch metrics.alertLevel {
        case .normal: return StudioPalette.inkPrimary
        case .warning: return StudioPalette.signalAmber
        case .overtime: return StudioPalette.onAirRed
        }
    }

    private var pillBorderColor: Color {
        switch metrics.alertLevel {
        case .normal: return isPillHovered ? Color.white.opacity(0.18) : StudioPalette.hairline
        case .warning: return StudioPalette.signalAmber.opacity(0.55)
        case .overtime: return StudioPalette.onAirRed.opacity(0.65)
        }
    }

    private static func formatMMSS(_ totalSeconds: Int) -> String {
        String(format: "%02d:%02d", totalSeconds / 60, totalSeconds % 60)
    }
}

public struct PaceCoachStripView: View {
    private let metrics: PresentationPaceMetrics
    private let accentColor: Color

    public init(metrics: PresentationPaceMetrics, accentColor: Color) {
        self.metrics = metrics
        self.accentColor = accentColor
    }

    private var timeProgress: Double {
        guard metrics.targetDuration > 0 else { return 0 }
        return min(max(metrics.elapsedTime / metrics.targetDuration, 0), 1)
    }

    private var scriptProgress: Double {
        min(max(metrics.progress, 0), 1)
    }

    private var paceDeltaSeconds: Double {
        guard metrics.targetDuration > 0 else { return 0 }
        return (scriptProgress * metrics.targetDuration) - metrics.elapsedTime
    }

    private var paceText: String {
        guard metrics.elapsedTime > 2 else { return "STANDBY" }
        let delta = paceDeltaSeconds
        if delta > 10 {
            return "+\(Int(delta.rounded()))s 余裕"
        } else if delta < -10 {
            return "-\(Int(abs(delta).rounded()))s 遅れ"
        } else {
            return "ON PACE"
        }
    }

    private var paceColor: Color {
        guard metrics.elapsedTime > 2 else { return StudioPalette.inkTertiary }
        if paceDeltaSeconds > 10 { return StudioPalette.signalEmerald }
        if paceDeltaSeconds < -10 { return metrics.alertLevel == .overtime ? StudioPalette.onAirRed : StudioPalette.signalAmber }
        return accentColor
    }

    public var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 5) {
                Circle()
                    .fill(paceColor)
                    .frame(width: 6, height: 6)
                Text(paceText)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(paceColor)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(paceColor.opacity(0.12))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(paceColor.opacity(0.28), lineWidth: 0.75)
            )

            VStack(spacing: 3) {
                miniBar(label: "TIME", ratio: timeProgress, color: metrics.alertLevel == .overtime ? StudioPalette.onAirRed : StudioPalette.inkSecondary.opacity(0.6))
                miniBar(label: "TEXT", ratio: scriptProgress, color: accentColor)
            }
            .frame(width: 136)
        }
    }

    private func miniBar(label: String, ratio: Double, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .tracking(0.6)
                .foregroundStyle(StudioPalette.inkTertiary)
                .frame(width: 28, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.07))
                    Capsule().fill(color).frame(width: max(ratio > 0 ? 3 : 0, geo.size.width * ratio))
                }
            }
            .frame(height: 3.5)
        }
    }
}
