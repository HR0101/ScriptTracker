import SwiftUI
import AppKit

public enum TimedScriptExporter {
    public static func buildTimedMarkdown(from parsedScript: ParsedScript, targetMinutes: Double) -> String {
        let totalCharacters = parsedScript.totalCharacters
        let estimatedTotalSeconds = parsedScript.estimatedTotalDuration
        let targetSeconds = max(0, targetMinutes) * 60.0
        let title = parsedScript.title.isEmpty ? "発表原稿（リハーサル用）" : "\(parsedScript.title)（リハーサル用）"

        var lines: [String] = [
            "# \(title)",
            "",
            "| 項目 | 内容 |",
            "| --- | --- |",
            "| 総文字数 | \(totalCharacters) 文字 |",
            "| 推定所要時間 | \(formatTimestamp(estimatedTotalSeconds)) |",
            "| 目標発表時間 | \(formatTimestamp(targetSeconds)) |",
            ""
        ]

        var grouped: [(title: String, sentences: [ScriptSentence])] = []
        for sentence in parsedScript.sentences {
            let sec = sentence.sectionTitle ?? "本文"
            if let last = grouped.last, last.title == sec {
                grouped[grouped.count - 1].sentences.append(sentence)
            } else {
                grouped.append((title: sec, sentences: [sentence]))
            }
        }

        var cumulative: TimeInterval = 0
        for section in grouped {
            let sectionDuration = section.sentences.reduce(0.0) { $0 + $1.estimatedDuration }
            lines.append("## [\(formatTimestamp(cumulative))] \(section.title)（区間目安: \(formatTimestamp(sectionDuration))）")
            lines.append("")
            for sentence in section.sentences {
                lines.append(sentence.text)
            }
            lines.append("")
            cumulative += sectionDuration
        }

        lines.append("> `[\(formatTimestamp(cumulative))]` — 発表終了")
        return lines.joined(separator: "\n")
    }

    @MainActor
    public static func exportTimedMarkdown(parsedScript: ParsedScript, targetMinutes: Double) {
        let markdown = buildTimedMarkdown(from: parsedScript, targetMinutes: targetMinutes)
        let base = parsedScript.title.isEmpty ? "ScriptTracker_Timed" : "\(parsedScript.title)_Timed"
        ScriptDocumentIO.saveScriptPanel(content: markdown, suggestedName: "\(base).md")
    }

    private static func formatTimestamp(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

public struct ShortcutsGuideSheet: View {
    public let accentColor: Color
    public var onClose: () -> Void

    @State private var copiedSample = false

    public init(accentColor: Color, onClose: @escaping () -> Void) {
        self.accentColor = accentColor
        self.onClose = onClose
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "command.square.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    StudioSectionLabel("QUICK REFERENCE")
                    Text("ショートカット & キュー / TeX ガイド")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                }
                Spacer()
                Button("閉じる") { onClose() }
                    .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            StudioDivider(.horizontal, style: .etched)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    StudioSectionLabel("KEYBOARD SHORTCUTS")

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        JellyRubberCard(appearIndex: 0) {
                            shortcutCard("音声追従 & タイマー", items: [
                                ("音声追従 開始 / 一時停止", "⌘↩"),
                                ("デモ再生 開始 / 停止", "⌘⇧D"),
                                ("先頭にリセット", "⌘R"),
                                ("記録してリセット", "⌘⇧R")
                            ])
                        }
                        JellyRubberCard(appearIndex: 1) {
                            shortcutCard("ナビゲーション & 表示", items: [
                                ("前の文 / 次の文へ移動", "⌘↑ / ⌘↓"),
                                ("最前面 HUD 表示切替", "⌘⇧F"),
                                ("Zen（集中）モード切替", "⌘⇧Z"),
                                ("カウントダウン開始/停止", "⌘T")
                            ])
                        }
                        JellyRubberCard(appearIndex: 2) {
                            shortcutCard("原稿作成 & 保存", items: [
                                ("新しい原稿を作成", "⌘N"),
                                ("原稿を保存（外部上書き）", "⌘S"),
                                ("外部ファイルを開く", "⌘O"),
                                ("編集 / 発表モード切替", "⌘E")
                            ])
                        }
                    }

                    StudioDivider(.horizontal, style: .etched)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            StudioSectionLabel("CUES & TEX FORMULAS")
                            Text("演出キューと TeX 数式の書き方例")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(StudioPalette.inkPrimary)
                        }
                        Spacer()
                        Button(copiedSample ? "コピー済み" : "例文をコピー") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(Self.sampleCueText, forType: .string)
                            withAnimation(ElasticMotion.sparkleBurst) {
                                copiedSample = true
                            }
                        }
                        .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                    }

                    Text(Self.sampleCueText)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(StudioPalette.chassisBase)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(StudioPalette.hairline, lineWidth: 0.75)
                        )
                }
                .padding(20)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
    }

    private func shortcutCard(_ title: String, items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(accentColor)
            StudioDivider(.horizontal, style: .hairline)
            ForEach(items, id: \.0) { item in
                HStack {
                    Text(item.0)
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioPalette.inkPrimary.opacity(0.9))
                    Spacer()
                    StudioKeycap(item.1)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 0.75)
        )
    }

    private static let sampleCueText = """
    ## 導入・モデル定義
    [笑顔] 皆さん、こんにちは。本日は新しい手法をご紹介します。
    [ゆっくり] 損失関数は $L(\\theta) = \\frac{1}{N} \\sum_{i=1}^{N} (y_i - \\hat{y}_i)^2$ で定義されます。
    [スライド切替] 次のスライドで実際のデモをお見せします。
    """
}
