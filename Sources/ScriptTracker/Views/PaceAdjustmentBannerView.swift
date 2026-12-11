import SwiftUI

// MARK: - PaceAdjustmentBannerView

public struct PaceAdjustmentBannerView: View {
    @ObservedObject public var knowledgeStore: SessionKnowledgeStore
    public let metrics: PresentationPaceMetrics
    public let currentSectionTitle: String?
    public let accent: Color

    public init(
        knowledgeStore: SessionKnowledgeStore,
        metrics: PresentationPaceMetrics,
        currentSectionTitle: String?,
        accent: Color
    ) {
        self._knowledgeStore = ObservedObject(wrappedValue: knowledgeStore)
        self.metrics = metrics
        self.currentSectionTitle = currentSectionTitle
        self.accent = accent
    }

    private var paceDeltaSeconds: TimeInterval {
        (metrics.progress * metrics.targetDuration) - metrics.elapsedTime
    }

    private var isTotalDurationExceeded: Bool {
        metrics.targetDuration > 0 && metrics.elapsedTime > metrics.targetDuration
    }

    public var body: some View {
        let pacingHint = knowledgeStore.activePacingHint(paceDeltaSeconds: paceDeltaSeconds)
        let sectionInfo = knowledgeStore.sectionBudgetDelta(
            for: currentSectionTitle,
            elapsedTime: metrics.elapsedTime
        )

        if pacingHint == nil && sectionInfo == nil {
            EmptyView()
        } else {
            let sectionDelta = sectionInfo?.remainingSeconds
            let isSectionExceeded = (sectionDelta ?? 0) < 0
            let isExceeded = isSectionExceeded || isTotalDurationExceeded
            let statusColor = resolvedStatusColor(
                isBehind: pacingHint?.isBehind,
                isExceeded: isExceeded
            )

            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)

                if let hint = pacingHint {
                    Text("\(hint.label):")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statusColor)
                        .fixedSize()

                    Text(hint.hint)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else if let sectionTitle = currentSectionTitle, !sectionTitle.isEmpty {
                    Text(sectionTitle)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 8)

                if let delta = sectionDelta {
                    if pacingHint != nil {
                        StudioDivider(.vertical, style: .hairline)
                            .frame(height: 12)
                    }

                    Text(formattedSectionBudget(delta))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(delta < 0 ? StudioPalette.onAirRed : statusColor)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioPalette.cardSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(statusColor.opacity(0.38), lineWidth: 1)
            )
            .accessibilityElement(children: .combine)
            .animation(.easeInOut(duration: 0.2), value: isExceeded)
        }
    }

    private func resolvedStatusColor(isBehind: Bool?, isExceeded: Bool) -> Color {
        if isExceeded {
            return StudioPalette.onAirRed
        }
        guard let isBehind else {
            return accent
        }
        return isBehind ? StudioPalette.signalAmber : StudioPalette.signalEmerald
    }

    private func formattedSectionBudget(_ delta: TimeInterval) -> String {
        let formatted = Self.formatMinutesSeconds(delta)
        if delta < 0 {
            return "+\(formatted) 超過"
        }
        return "節残 \(formatted)"
    }

    private static func formatMinutesSeconds(_ seconds: TimeInterval) -> String {
        let totalSeconds = abs(Int(seconds.rounded()))
        let minutes = totalSeconds / 60
        let remainingSeconds = totalSeconds % 60
        return String(format: "%d:%02d", minutes, remainingSeconds)
    }
}

// MARK: - StructuredImportSummaryStrip

public struct StructuredImportSummaryStrip: View {
    @ObservedObject public var knowledgeStore: SessionKnowledgeStore
    public let accent: Color
    public let onOpenQADrawer: () -> Void

    public init(
        knowledgeStore: SessionKnowledgeStore,
        accent: Color,
        onOpenQADrawer: @escaping () -> Void
    ) {
        self._knowledgeStore = ObservedObject(wrappedValue: knowledgeStore)
        self.accent = accent
        self.onOpenQADrawer = onOpenQADrawer
    }

    private var hasStructuredExtraction: Bool {
        knowledgeStore.structuredDocument?.wasStructuredExtraction == true
    }

    private var glossaryCount: Int {
        knowledgeStore.structuredDocument?.glossaryEntries.count ?? 0
    }

    private var qaCardCount: Int {
        knowledgeStore.qaDeckCards.count
    }

    private var shouldDisplay: Bool {
        hasStructuredExtraction || qaCardCount > 0
    }

    public var body: some View {
        if !shouldDisplay {
            EmptyView()
        } else {
            HStack(spacing: 8) {
                if hasStructuredExtraction {
                    summaryTag(title: "原稿抽出", tint: accent)
                }

                if glossaryCount > 0 {
                    if hasStructuredExtraction {
                        StudioDivider(.vertical, style: .hairline)
                            .frame(height: 12)
                    }

                    Text("記号辞書 \(glossaryCount)件")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                }

                Spacer(minLength: 8)

                if qaCardCount > 0 {
                    Button(action: onOpenQADrawer) {
                        Text("Q&A \(qaCardCount)件")
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                }

                if knowledgeStore.isReadFrozen {
                    if qaCardCount > 0 {
                        StudioDivider(.vertical, style: .hairline)
                            .frame(height: 12)
                    }

                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StudioPalette.signalAmber)
                        .frame(width: 20, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(StudioPalette.signalAmber.opacity(0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(StudioPalette.signalAmber.opacity(0.32), lineWidth: 1)
                        )
                        .help("読み取り保護中（元のファイルは変更されません）")
                        .accessibilityLabel("読み取り保護中")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioPalette.shellSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(accent.opacity(0.24), lineWidth: 1)
            )
            .accessibilityElement(children: .contain)
        }
    }

    private func summaryTag(title: String, tint: Color) -> some View {
        Text(title)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(tint.opacity(0.14))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(tint.opacity(0.32), lineWidth: 1)
            )
            .lineLimit(1)
            .fixedSize()
    }
}
