import SwiftUI

/// カメラ直下（ノッチ周辺）に配置する 360pt 幅・超ミニマル要点キュー HUD。
/// Obsidian Dark Purple（ゼログラデーション・純正コントロール不使用）に準拠し、
/// 視線移動を抑える位置固定フェードアウトとホバー時のみの操作バーを提供する。
public struct InterviewCueHUDView: View {
    @ObservedObject private var viewModel: ScriptTrackerViewModel
    @ObservedObject private var settings: AppSettings
    private let onClose: () -> Void
    private let onSwitchToPrompter: () -> Void

    @State private var isHovered: Bool = false

    private let hudWidth: CGFloat = 360

    public init(
        viewModel: ScriptTrackerViewModel,
        settings: AppSettings,
        onClose: @escaping () -> Void,
        onSwitchToPrompter: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.settings = settings
        self.onClose = onClose
        self.onSwitchToPrompter = onSwitchToPrompter
    }

    public var body: some View {
        let _ = viewModel.interviewRevision
        let deck = viewModel.interviewEngine.activeDeck
        let isMirroring = viewModel.displayMonitor.isMirroringActive
        let isProtected = viewModel.windowPrivacyGuard.lastReport.isFullyProtected

        VStack(alignment: .leading, spacing: 6) {
            statusHeaderRow(
                deck: deck,
                isMirroring: isMirroring,
                isProtected: isProtected
            )

            StudioDivider(.horizontal, style: .hairline)

            cueListSection(deck: deck)

            if isHovered {
                StudioDivider(.horizontal, style: .hairline)
                hoverActionBar
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(width: hudWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(StudioPalette.shellSurface.opacity(0.90))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isMirroring
                        ? StudioPalette.signalAmber.opacity(0.85)
                        : StudioPalette.specularBorder,
                    lineWidth: 1
                )
        )
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("要点キュー HUD")
    }

    private func statusHeaderRow(
        deck: InterviewCueDeck?,
        isMirroring: Bool,
        isProtected: Bool
    ) -> some View {
        HStack(spacing: 6) {
            Text(deckTitleLabel(for: deck))
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(StudioPalette.inkSecondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if settings.hudClickThroughEnabled {
                Image(systemName: "hand.raised.slash.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .frame(width: 18, height: 18)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.cardSurface)
                    )
                    .help("クリック透過オン")
                    .accessibilityLabel("クリック透過オン")
            }

            HStack(spacing: 3) {
                Circle()
                    .fill(settings.strictOnDeviceMode ? StudioPalette.signalEmerald : StudioPalette.inkTertiary)
                    .frame(width: 5, height: 5)
                Image(systemName: "cpu")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(settings.strictOnDeviceMode ? StudioPalette.inkSecondary : StudioPalette.inkTertiary)
            }
            .help(settings.strictOnDeviceMode ? "オンデバイス音声認識（外部送信遮断）" : "通常音声認識")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(settings.strictOnDeviceMode ? "オンデバイス音声認識" : "通常音声認識")

            let shieldColor: Color = isMirroring
                ? StudioPalette.signalAmber
                : (isProtected ? StudioPalette.signalEmerald : StudioPalette.onAirRed)
            let shieldHelp = isMirroring
                ? "画面ミラーリング検知中: 映り込みに注意してください"
                : (isProtected ? "画面共有非映り込み保護 有効" : "画面共有非映り込み保護 未確認")

            Image(systemName: "lock.shield.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(shieldColor)
                .help(shieldHelp)
        }
        .frame(height: 18)
    }

    private func deckTitleLabel(for deck: InterviewCueDeck?) -> String {
        let total = viewModel.interviewEngine.decks.count
        guard let deck, total > 0 else { return "要点キュー未設定" }
        let current = min(max(viewModel.interviewEngine.activeDeckIndex + 1, 1), total)
        return "\(deck.title) (\(current)/\(total))"
    }

    @ViewBuilder
    private func cueListSection(deck: InterviewCueDeck?) -> some View {
        if let deck, !deck.items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(deck.items.prefix(5).enumerated()), id: \.element.id) { index, item in
                    cueItemRow(
                        item: item,
                        index: index,
                        isFocused: index == viewModel.interviewEngine.focusedItemIndex
                    )
                }
            }
        } else {
            Text("要点キーワードを3〜5個登録してください")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioPalette.inkTertiary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 6)
        }
    }

    private func cueItemRow(
        item: InterviewCueItem,
        index: Int,
        isFocused: Bool
    ) -> some View {
        Button {
            viewModel.toggleInterviewCueItem(at: index)
        } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                    .fill(isFocused ? settings.theme.accentColor : Color.clear)
                    .frame(width: 2.5, height: 16)

                Text("[\(item.category.badgeText)]")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(badgeColor(for: item.category))
                    .frame(width: 24, alignment: .center)

                Text(item.label)
                    .font(.system(size: 12.5, weight: isFocused ? .semibold : .medium))
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(StudioPalette.signalEmerald)
                    .opacity(item.isCheckedOut ? 1 : 0)
                    .frame(width: 12, alignment: .trailing)
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isFocused ? StudioPalette.cardSurface.opacity(0.85) : StudioPalette.canvasSurface.opacity(0.45))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(item.isTentative ? StudioPalette.signalAmber.opacity(0.65) : Color.clear, lineWidth: 1)
            )
            .opacity(item.isCheckedOut ? 0.28 : 1.0)
            .animation(.easeOut(duration: 0.16), value: item.isCheckedOut)
            .animation(.easeOut(duration: 0.14), value: item.isTentative)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func badgeColor(for category: CueCategory) -> Color {
        switch category {
        case .situation, .task, .action, .result: return StudioPalette.signalCyan
        case .metric: return StudioPalette.signalAmber
        case .reverseQuestion: return StudioPalette.signalEmerald
        case .keyword: return StudioPalette.inkSecondary
        }
    }

    private var hoverActionBar: some View {
        HStack(spacing: 4) {
            hudControlButton(systemImage: "chevron.left", help: "前のデッキへ切替", isActive: false) {
                viewModel.selectPreviousInterviewDeck()
            }
            hudControlButton(systemImage: "chevron.right", help: "次のデッキへ切替", isActive: false) {
                viewModel.selectNextInterviewDeck()
            }
            Spacer(minLength: 4)
            hudControlButton(
                systemImage: isListening ? "mic.fill" : "mic.slash",
                help: isListening ? "音声追従を停止" : "音声追従を開始",
                isActive: isListening,
                activeColor: StudioPalette.onAirRed
            ) {
                viewModel.toggleListening()
            }
            hudControlButton(systemImage: "arrow.uturn.backward", help: "直前のチェックアウトを取り消す (⌫)", isActive: false) {
                viewModel.undoLastInterviewCheckout()
            }
            hudControlButton(systemImage: "arrow.counterclockwise", help: "現在のデッキをリセット", isActive: false) {
                viewModel.resetCurrentInterviewDeck()
            }
            hudControlButton(systemImage: "text.alignleft", help: "通常テレプロンプター HUD へ切替", isActive: false) {
                onSwitchToPrompter()
            }
            hudControlButton(systemImage: "xmark", help: "HUD を閉じる (⌥⌘H)", isActive: false) {
                onClose()
            }
        }
        .frame(height: 24)
    }

    private func hudControlButton(
        systemImage: String,
        help: String,
        isActive: Bool,
        activeColor: Color = StudioPalette.signalEmerald,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isActive ? activeColor : StudioPalette.inkSecondary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isActive ? activeColor.opacity(0.16) : StudioPalette.cardSurface.opacity(0.85))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(isActive ? activeColor.opacity(0.55) : StudioPalette.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var isListening: Bool {
        viewModel.trackingState.isListening
    }
}
