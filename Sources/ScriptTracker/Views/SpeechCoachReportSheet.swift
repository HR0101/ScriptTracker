import AppKit
import SwiftUI

public struct SpeechCoachReportSheet: View {
    public let report: SpeechCoachReport
    public let accentColor: Color
    public var onJumpToSentence: (Int) -> Void
    public var onClose: () -> Void

    @State private var copied = false

    public init(
        report: SpeechCoachReport,
        accentColor: Color,
        onJumpToSentence: @escaping (Int) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.report = report
        self.accentColor = accentColor
        self.onJumpToSentence = onJumpToSentence
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(accentColor)

                Text("スピーチ診断レポート — \(report.scriptTitle)")
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .lineLimit(1)

                Spacer()

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report.toMarkdown(), forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "コピー済み" : "Markdownコピー", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))

                Button("閉じる") { onClose() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                    .keyboardShortcut(.cancelAction)
                    .panelCloseFocus()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            StudioDivider(.horizontal, style: .etched)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 3 KPI Cards
                    HStack(spacing: 12) {
                        kpiCard(
                            label: "台本カバー率",
                            value: "\(Int((report.coverageRate * 100).rounded()))%",
                            sub: "\(report.sentenceStatuses.count - report.skippedSentences.count) / \(report.sentenceStatuses.count) 文",
                            tint: report.coverageRate >= 0.8 ? StudioPalette.signalEmerald : StudioPalette.signalAmber
                        )
                        kpiCard(
                            label: "話すペース",
                            value: report.paceDisplayValue,
                            sub: report.hasMeasuredPace ? report.paceAssessment : "音声の長さが不明です",
                            tint: accentColor
                        )
                        kpiCard(
                            label: "フィラー語",
                            value: "\(report.totalFillerCount) 回",
                            sub: report.totalFillerCount == 0 ? "クリーンな発話" : "削減の余地あり",
                            tint: report.totalFillerCount <= 3 ? StudioPalette.signalEmerald : StudioPalette.signalAmber
                        )
                    }

                    // Filler breakdown
                    VStack(alignment: .leading, spacing: 8) {
                        NativeSectionHeader("フィラー語の内訳", systemImage: "bubble.left.and.exclamationmark.bubble.right", accent: StudioPalette.signalAmber)
                        if report.fillerBreakdown.isEmpty {
                            Text("「えーと」「あのー」「um」などのフィラー語は検出されませんでした。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(StudioPalette.inkSecondary)
                        } else {
                            HStack(spacing: 8) {
                                ForEach(report.fillerBreakdown) { item in
                                    HStack(spacing: 5) {
                                        Text(item.word)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(StudioPalette.inkPrimary)
                                        Text("×\(item.count)")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(StudioPalette.signalAmber)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Capsule().fill(StudioPalette.signalAmber.opacity(0.14)))
                                    .overlay(Capsule().strokeBorder(StudioPalette.signalAmber.opacity(0.4), lineWidth: 1))
                                }
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(StudioPalette.cardSurface))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioPalette.hairline, lineWidth: 1))

                    // Skipped sentences
                    VStack(alignment: .leading, spacing: 8) {
                        NativeSectionHeader("読み飛ばし・言い換え候補 (\(report.skippedSentences.count))", systemImage: "arrow.turn.down.right", accent: accentColor)
                        if report.skippedSentences.isEmpty {
                            Text("すべての文が台本通りにカバーされています。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(StudioPalette.signalEmerald)
                        } else {
                            ForEach(report.skippedSentences) { item in
                                Button {
                                    onJumpToSentence(item.id)
                                    onClose()
                                } label: {
                                    HStack(alignment: .top, spacing: 10) {
                                        Text("#\(item.id + 1)")
                                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                                            .foregroundStyle(accentColor)
                                            .frame(width: 34, alignment: .leading)
                                        VStack(alignment: .leading, spacing: 2) {
                                            if let sec = item.sectionTitle, !sec.isEmpty {
                                                Text(sec)
                                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                                    .foregroundStyle(StudioPalette.inkTertiary)
                                            }
                                            Text(item.text)
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(StudioPalette.inkPrimary)
                                                .multilineTextAlignment(.leading)
                                        }
                                        Spacer()
                                        Text("\(Int((item.similarity * 100).rounded()))%")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(StudioPalette.inkTertiary)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(StudioPalette.chassisBase))
                                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioPalette.hairline, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(StudioPalette.cardSurface))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioPalette.hairline, lineWidth: 1))
                }
                .padding(18)
            }
            .background(StudioPalette.canvasSurface)
        }
        .frame(width: 720, height: 560)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
    }

    private func kpiCard(label: String, value: String, sub: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(StudioPalette.inkTertiary)
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
            Text(sub)
                .font(.system(size: 11))
                .foregroundStyle(StudioPalette.inkSecondary)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(StudioPalette.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(StudioPalette.hairline, lineWidth: 1))
    }
}
