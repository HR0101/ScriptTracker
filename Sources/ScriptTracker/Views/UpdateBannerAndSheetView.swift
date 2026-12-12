import SwiftUI

// MARK: - 1. 新バージョン通知バナー

/// `MainContentView` の上部に控えめに表示するスリムなアップデート通知バナー。
public struct UpdateAvailableBannerView: View {
    @ObservedObject private var updateManager: AppUpdateManager
    private let accentColor: Color
    private let onDismissForVersion: @MainActor (String) -> Void

    public init(
        updateManager: AppUpdateManager,
        accentColor: Color,
        onDismissForVersion: @escaping @MainActor (String) -> Void
    ) {
        self.updateManager = updateManager
        self.accentColor = accentColor
        self.onDismissForVersion = onDismissForVersion
    }

    public var body: some View {
        Group {
            switch updateManager.state {
            case .available(let info):
                bannerContainer(beaconState: .live, beaconColor: accentColor) {
                    HStack(spacing: 10) {
                        Text("新しいバージョン v\(info.version) が公開されました")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            Button("更新する") {
                                Task {
                                    await updateManager.downloadAndVerifyUpdate(info)
                                }
                            }
                            .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))

                            Button("詳細") {
                                updateManager.isShowingUpdateSheet = true
                            }
                            .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                            .workspacePanelTrigger(.update)

                            Button("後で") {
                                onDismissForVersion(info.tagName)
                            }
                            .buttonStyle(StudioButtonStyle(.ghost, accent: accentColor, compact: true))
                        }
                    }
                }

            case .downloading(let progress):
                let clamped = min(max(progress, 0.0), 1.0)
                let percent = Int((clamped * 100).rounded())

                bannerContainer(beaconState: .starting, beaconColor: accentColor) {
                    HStack(spacing: 12) {
                        Text("アップデートをダウンロード中")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)

                        SlimUpdateProgressBar(progress: clamped, accent: accentColor)
                            .frame(maxWidth: 200)

                        Text("\(percent)%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(StudioPalette.inkSecondary)
                            .frame(minWidth: 34, alignment: .trailing)

                        Spacer(minLength: 8)

                        Button("詳細") {
                            updateManager.isShowingUpdateSheet = true
                        }
                        .buttonStyle(StudioButtonStyle(.ghost, accent: accentColor, compact: true))
                        .workspacePanelTrigger(.update)
                    }
                }

            case .verifying:
                bannerContainer(beaconState: .starting, beaconColor: StudioPalette.signalAmber) {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.75)

                        Text("署名とSHA-256を検証中...")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 8)
                    }
                }

            case .readyToInstall(let info, _):
                bannerContainer(beaconState: .live, beaconColor: StudioPalette.signalEmerald) {
                    HStack(spacing: 10) {
                        Text("更新の準備ができました")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)

                        Spacer(minLength: 8)

                        HStack(spacing: 6) {
                            Button("再起動して適用") {
                                updateManager.installAndRelaunch()
                            }
                            .buttonStyle(StudioButtonStyle(.primary, accent: StudioPalette.signalEmerald, compact: true))

                            Button("詳細") {
                                updateManager.isShowingUpdateSheet = true
                            }
                            .buttonStyle(StudioButtonStyle(.ghost, accent: accentColor, compact: true))
                            .workspacePanelTrigger(.update)

                            Button("後で") {
                                onDismissForVersion(info.tagName)
                            }
                            .buttonStyle(StudioButtonStyle(.ghost, accent: accentColor, compact: true))
                        }
                    }
                }

            case .idle, .checking, .upToDate, .installing, .failed:
                EmptyView()
            }
        }
        .animation(.snappy(duration: 0.22), value: bannerVisibilityKey)
    }

    @ViewBuilder
    private func bannerContainer<Content: View>(
        beaconState: VisualActivityState,
        beaconColor: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VisualStatusBeacon(state: beaconState, accent: beaconColor, size: 7)
                content()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .background(StudioPalette.elevatedSurface)

            StudioDivider(.horizontal, style: .hairline)
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var bannerVisibilityKey: Int {
        switch updateManager.state {
        case .available: return 1
        case .downloading: return 2
        case .verifying: return 3
        case .readyToInstall: return 4
        default: return 0
        }
    }
}

// MARK: - 2. アップデート詳細・進捗シート

/// `ElasticSheetOverlay` 内で表示するアップデート詳細・進捗シート。
public struct UpdateDetailSheetView: View {
    @ObservedObject private var updateManager: AppUpdateManager
    private let accentColor: Color
    private let onClose: (@MainActor () -> Void)?

    @State private var cachedReleaseInfo: ReleaseUpdateInfo?

    public init(
        updateManager: AppUpdateManager,
        accentColor: Color,
        onClose: (@MainActor () -> Void)? = nil
    ) {
        self.updateManager = updateManager
        self.accentColor = accentColor
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerSection
            StudioDivider(.horizontal, style: .hairline)

            VStack(alignment: .leading, spacing: 14) {
                versionComparisonRow
                releaseNotesSection
                verificationAndProgressSection
            }
            .padding(18)

            StudioDivider(.horizontal, style: .hairline)
            footerActions
        }
        .frame(width: 520)
        .background(StudioPalette.shellSurface)
        .onAppear {
            syncCachedReleaseInfo()
        }
        .onChange(of: activeReleaseInfo?.tagName) { _, _ in
            syncCachedReleaseInfo()
        }
    }

    private var headerSection: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accentColor.opacity(0.16))
                    .frame(width: 36, height: 36)

                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accentColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("ソフトウェアアップデート")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(StudioPalette.inkPrimary)

                if let publishedAt = displayedReleaseInfo?.publishedAt {
                    Text("公開日時: \(UpdateDateFormatters.japaneseDateTime(publishedAt))")
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioPalette.inkSecondary)
                } else {
                    Text("GitHub Releases の最新ビルドと照合します")
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioPalette.inkSecondary)
                }
            }

            Spacer()

            VisualStatusBeacon(
                state: statusBeaconAppearance.state,
                accent: statusBeaconAppearance.color,
                size: 8
            )
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(StudioPalette.elevatedSurface)
    }

    private var versionComparisonRow: some View {
        let currentBuildText = updateManager.currentBuildNumber.map { "build \($0)" } ?? "ローカルビルド"
        return HStack(spacing: 12) {
            versionBadge(
                title: "現在のバージョン",
                version: "v\(updateManager.currentVersion)",
                subtitle: currentBuildText,
                isHighlighted: false
            )

            Image(systemName: "arrow.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(StudioPalette.inkTertiary)

            versionBadge(
                title: "最新バージョン",
                version: displayedReleaseInfo.map { "v\($0.version)" } ?? (isChecking ? "確認中" : "v\(updateManager.currentVersion)"),
                subtitle: displayedReleaseInfo?.tagName ?? "最新状態",
                isHighlighted: displayedReleaseInfo != nil
            )
        }
    }

    private func versionBadge(
        title: String,
        version: String,
        subtitle: String,
        isHighlighted: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(StudioPalette.inkSecondary)

            Text(version)
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
                .foregroundStyle(isHighlighted ? accentColor : StudioPalette.inkPrimary)

            Text(subtitle)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(StudioPalette.inkTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    isHighlighted ? accentColor.opacity(0.45) : StudioPalette.hairline,
                    lineWidth: 1
                )
        )
    }

    private var releaseNotesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            NativeSectionHeader("リリースノート", systemImage: "doc.text")

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    let notes = displayedReleaseInfo?.releaseNotes.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if notes.isEmpty {
                        Text(emptyReleaseNotesMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(StudioPalette.inkSecondary)
                    } else {
                        Text(markdownAttributedString(from: notes))
                            .font(.system(size: 12))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioPalette.chassisBase)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(StudioPalette.hairline, lineWidth: 1)
            )
        }
    }

    private var emptyReleaseNotesMessage: String {
        switch updateManager.state {
        case .checking:
            return "GitHub Releases から最新情報を取得しています..."
        case .upToDate:
            return "現在お使いの ScriptTracker は最新バージョンです。"
        case .failed(let message):
            return message
        default:
            return "このリリースの変更内容は記載されていません。"
        }
    }

    private var verificationAndProgressSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            UpdateSHA256StatusCard(state: updateManager.state, accent: accentColor)

            switch updateManager.state {
            case .downloading(let progress):
                let clamped = min(max(progress, 0.0), 1.0)
                let percent = Int((clamped * 100).rounded())

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("ダウンロード進捗")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(StudioPalette.inkPrimary)
                        Spacer()
                        Text("\(percent)%")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(accentColor)
                    }
                    SlimUpdateProgressBar(progress: clamped, accent: accentColor, height: 6)
                }

            case .verifying:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("ダウンロードしたパッケージの署名とSHA-256を検証しています...")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioPalette.inkSecondary)
                }

            case .installing:
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("アップデートを適用してアプリを再起動しています...")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioPalette.inkSecondary)
                }

            default:
                EmptyView()
            }
        }
    }

    private var footerActions: some View {
        HStack(spacing: 8) {
            if let info = displayedReleaseInfo {
                Button("GitHubで開く") {
                    updateManager.openReleasePage(info)
                }
                .buttonStyle(StudioButtonStyle(.ghost, accent: accentColor, compact: true))
            }

            Spacer()

            Button("閉じる") {
                closeSheet()
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
            .disabled(isInstalling)
            .keyboardShortcut(.cancelAction)
            .panelCloseFocus()

            primaryActionButton
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(StudioPalette.elevatedSurface)
    }

    @ViewBuilder
    private var primaryActionButton: some View {
        switch updateManager.state {
        case .available(let info):
            Button("今すぐダウンロード") {
                Task {
                    await updateManager.downloadAndVerifyUpdate(info)
                }
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))

        case .readyToInstall:
            Button("再起動してアップデート") {
                updateManager.installAndRelaunch()
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: StudioPalette.signalEmerald, compact: true))

        case .downloading, .verifying:
            Button("処理中...") {}
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
                .disabled(true)

        case .installing:
            Button("再起動中...") {}
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
                .disabled(true)

        case .failed:
            if let info = displayedReleaseInfo {
                Button("今すぐダウンロード") {
                    Task {
                        await updateManager.downloadAndVerifyUpdate(info)
                    }
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
            } else {
                Button("再確認") {
                    Task {
                        await updateManager.checkForUpdates(userInitiated: true)
                    }
                }
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
            }

        case .idle, .upToDate:
            Button("再確認") {
                Task {
                    await updateManager.checkForUpdates(userInitiated: true)
                }
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))

        case .checking:
            Button("確認中...") {}
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
                .disabled(true)
        }
    }

    private var activeReleaseInfo: ReleaseUpdateInfo? {
        switch updateManager.state {
        case .available(let info):
            return info
        case .readyToInstall(let info, _):
            return info
        default:
            return nil
        }
    }

    private var displayedReleaseInfo: ReleaseUpdateInfo? {
        activeReleaseInfo ?? cachedReleaseInfo
    }

    private var isChecking: Bool {
        if case .checking = updateManager.state { return true }
        return false
    }

    private var isInstalling: Bool {
        if case .installing = updateManager.state { return true }
        return false
    }

    private var statusBeaconAppearance: (state: VisualActivityState, color: Color) {
        switch updateManager.state {
        case .available:
            return (.live, accentColor)
        case .checking, .downloading, .installing:
            return (.starting, accentColor)
        case .verifying:
            return (.starting, StudioPalette.signalAmber)
        case .readyToInstall, .upToDate:
            return (.live, StudioPalette.signalEmerald)
        case .failed:
            return (.warning, StudioPalette.onAirRed)
        case .idle:
            return (.idle, StudioPalette.inkTertiary)
        }
    }

    private func syncCachedReleaseInfo() {
        if let info = activeReleaseInfo {
            cachedReleaseInfo = info
        }
    }

    private func closeSheet() {
        if let onClose {
            onClose()
        } else {
            updateManager.isShowingUpdateSheet = false
        }
    }

    private func markdownAttributedString(from raw: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace
        )
        return (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)
    }
}

// MARK: - 3. 設定ポップオーバー用アップデートセクション

/// `SettingsPopoverView` に埋め込むソフトウェアアップデート設定セクション。
public struct SettingsUpdateSectionView: View {
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var updateManager: AppUpdateManager

    public init(
        settings: AppSettings,
        updateManager: AppUpdateManager
    ) {
        self.settings = settings
        self.updateManager = updateManager
    }

    private var accent: Color { settings.theme.accentColor }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NativeSectionHeader("アップデート", systemImage: "arrow.triangle.2.circlepath")

            HStack(alignment: .center, spacing: 9) {
                VisualStatusBeacon(
                    state: statusSummary.beaconState,
                    accent: statusSummary.beaconColor,
                    size: 6.5
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(versionLineText)
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(StudioPalette.inkPrimary)

                    Text(statusSummary.message)
                        .font(.system(size: 10.5))
                        .foregroundStyle(statusSummary.isError ? StudioPalette.onAirRed : StudioPalette.inkSecondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioPalette.chassisBase)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(StudioPalette.hairline, lineWidth: 1)
            )

            if case .downloading(let progress) = updateManager.state {
                let clamped = min(max(progress, 0.0), 1.0)
                HStack(spacing: 8) {
                    SlimUpdateProgressBar(progress: clamped, accent: accent)
                    Text("\(Int((clamped * 100).rounded()))%")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .frame(minWidth: 32, alignment: .trailing)
                }
            }

            Toggle("起動時に更新を確認してダウンロード", isOn: $settings.autoCheckForUpdates)
                .toggleStyle(StudioToggleStyle(accent: accent))

            Toggle("終了時に準備済みの更新を適用", isOn: $settings.installUpdatesOnQuit)
                .toggleStyle(StudioToggleStyle(accent: accent))

            HStack(spacing: 8) {
                Button {
                    Task {
                        await updateManager.checkForUpdates(userInitiated: true)
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isChecking {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                        }
                        Text(isChecking ? "確認中..." : "アップデートを確認")
                    }
                }
                .buttonStyle(StudioButtonStyle(.secondary, accent: accent, compact: true))
                .disabled(isBusy)

                Spacer(minLength: 4)

                contextualUpdateButton
            }
        }
    }

    private var versionLineText: String {
        if let build = updateManager.currentBuildNumber {
            return "v\(updateManager.currentVersion) (build \(build))"
        }
        return "v\(updateManager.currentVersion)"
    }

    @ViewBuilder
    private var contextualUpdateButton: some View {
        switch updateManager.state {
        case .available(let info):
            Button("今すぐ更新") {
                updateManager.isShowingUpdateSheet = true
                Task {
                    await updateManager.downloadAndVerifyUpdate(info)
                }
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: accent, compact: true))

        case .readyToInstall:
            Button("再起動して適用") {
                updateManager.installAndRelaunch()
            }
            .buttonStyle(StudioButtonStyle(.primary, accent: StudioPalette.signalEmerald, compact: true))

        case .downloading, .verifying:
            Button("詳細") {
                updateManager.isShowingUpdateSheet = true
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: accent, compact: true))

        default:
            EmptyView()
        }
    }

    private var isChecking: Bool {
        if case .checking = updateManager.state { return true }
        return false
    }

    private var isBusy: Bool {
        switch updateManager.state {
        case .checking, .downloading, .verifying, .installing:
            return true
        default:
            return false
        }
    }

    private var statusSummary: (beaconState: VisualActivityState, beaconColor: Color, message: String, isError: Bool) {
        switch updateManager.state {
        case .idle:
            if let lastCheckedAt = updateManager.lastCheckedAt {
                return (
                    .idle,
                    StudioPalette.inkTertiary,
                    "最終確認: \(UpdateDateFormatters.japaneseDateTime(lastCheckedAt))",
                    false
                )
            }
            return (.idle, StudioPalette.inkTertiary, "GitHubの最新リリースを確認できます", false)

        case .checking:
            return (.starting, accent, "GitHubの最新リリースを確認中...", false)

        case .upToDate(let currentVersion):
            return (.live, StudioPalette.signalEmerald, "最新バージョン (v\(currentVersion)) です", false)

        case .available(let info):
            return (.live, accent, "v\(info.version) が利用可能です", false)

        case .downloading(let progress):
            return (.starting, accent, "ダウンロード中 (\(Int((min(max(progress, 0), 1) * 100).rounded()))%)", false)

        case .verifying:
            return (.starting, StudioPalette.signalAmber, "署名とSHA-256を検証中...", false)

        case .readyToInstall(let info, _):
            return (.live, StudioPalette.signalEmerald, "v\(info.version) の適用準備が完了しました", false)

        case .installing:
            return (.starting, accent, "アップデートを適用して再起動中...", false)

        case .failed(let message):
            return (.warning, StudioPalette.onAirRed, message, true)
        }
    }
}

// MARK: - Supporting Components

private struct SlimUpdateProgressBar: View {
    let progress: Double
    let accent: Color
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(progress, 0.0), 1.0)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(StudioPalette.hairline)
                Capsule(style: .continuous)
                    .fill(accent)
                    .frame(width: max(height, proxy.size.width * clamped))
            }
        }
        .frame(height: height)
    }
}

private struct UpdateSHA256StatusCard: View {
    let state: UpdateState
    let accent: Color

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(iconColor)

            Text(statusText)
                .font(.system(size: 11.5))
                .foregroundStyle(StudioPalette.inkSecondary)
                .lineLimit(2)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
        )
    }

    private var iconName: String {
        switch state {
        case .readyToInstall:
            return "checkmark.shield.fill"
        case .failed:
            return "exclamationmark.shield.fill"
        case .verifying:
            return "lock.shield"
        default:
            return "shield"
        }
    }

    private var iconColor: Color {
        switch state {
        case .readyToInstall:
            return StudioPalette.signalEmerald
        case .failed:
            return StudioPalette.onAirRed
        case .verifying:
            return StudioPalette.signalAmber
        default:
            return accent
        }
    }

    private var statusText: String {
        switch state {
        case .readyToInstall:
            return "SHA-256 チェックサムおよびコード署名の検証に合格しました。"
        case .verifying:
            return "ダウンロードファイルの SHA-256 チェックサムと署名を検証しています。"
        case .failed(let message):
            return message
        default:
            return "ダウンロード後に SHA-256 チェックサムとコード署名を自動検証します。"
        }
    }
}

private enum UpdateDateFormatters {
    static func japaneseDateTime(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute())
    }
}
