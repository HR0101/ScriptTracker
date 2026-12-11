import SwiftUI

// MARK: - EditorFindReplaceBar

public struct EditorFindReplaceBar: View {
    private enum FocusedField: Hashable {
        case query
        case replace
    }

    @Binding public var query: String
    @Binding public var replaceText: String
    @Binding public var isReplaceExpanded: Bool
    @Binding public var isCaseSensitive: Bool
    @Binding public var isRegularExpression: Bool

    public let matchCount: Int
    public let activeIndex: Int?
    public let activeSectionTitle: String?
    public let errorMessage: String?
    public let allowReplace: Bool
    public let accentColor: Color
    public let focusTrigger: Int
    public let onFindNext: () -> Void
    public let onFindPrevious: () -> Void
    public let onReplaceCurrent: () -> Void
    public let onReplaceAll: () -> Void
    public let onClose: () -> Void

    @FocusState private var focusedField: FocusedField?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        query: Binding<String>,
        replaceText: Binding<String>,
        isReplaceExpanded: Binding<Bool>,
        isCaseSensitive: Binding<Bool>,
        isRegularExpression: Binding<Bool>,
        matchCount: Int,
        activeIndex: Int?,
        activeSectionTitle: String?,
        errorMessage: String?,
        allowReplace: Bool,
        accentColor: Color,
        focusTrigger: Int,
        onFindNext: @escaping () -> Void,
        onFindPrevious: @escaping () -> Void,
        onReplaceCurrent: @escaping () -> Void,
        onReplaceAll: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self._query = query
        self._replaceText = replaceText
        self._isReplaceExpanded = isReplaceExpanded
        self._isCaseSensitive = isCaseSensitive
        self._isRegularExpression = isRegularExpression
        self.matchCount = matchCount
        self.activeIndex = activeIndex
        self.activeSectionTitle = activeSectionTitle
        self.errorMessage = errorMessage
        self.allowReplace = allowReplace
        self.accentColor = accentColor
        self.focusTrigger = focusTrigger
        self.onFindNext = onFindNext
        self.onFindPrevious = onFindPrevious
        self.onReplaceCurrent = onReplaceCurrent
        self.onReplaceAll = onReplaceAll
        self.onClose = onClose
    }

    private var hasError: Bool {
        if let errorMessage, !errorMessage.isEmpty {
            return true
        }
        return false
    }

    private var canNavigateMatches: Bool {
        !query.isEmpty && matchCount > 0 && !hasError
    }

    private var canReplace: Bool {
        allowReplace && !query.isEmpty && matchCount > 0 && !hasError
    }

    private var barAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.14) : ElasticMotion.squishRelease
    }

    private var matchCounterText: String {
        if hasError {
            return "エラー"
        }
        if query.isEmpty || matchCount == 0 {
            return "0件"
        }
        let current = min(max((activeIndex ?? 0) + 1, 1), matchCount)
        return "\(current) / \(matchCount)"
    }

    private var matchCounterColor: Color {
        if hasError {
            return StudioPalette.onAirRed
        }
        if query.isEmpty {
            return StudioPalette.inkTertiary
        }
        if matchCount == 0 {
            return StudioPalette.signalAmber
        }
        return StudioPalette.inkPrimary
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                findRow

                if allowReplace && isReplaceExpanded {
                    replaceRow
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let errorMessage, !errorMessage.isEmpty {
                    errorBanner(message: errorMessage)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(StudioPalette.shellSurface)

            StudioDivider(.horizontal, style: .hairline)
        }
        .onAppear {
            focusedField = .query
        }
        .onChange(of: focusTrigger) { _, _ in
            focusedField = .query
        }
        .onKeyPress(.escape) {
            onClose()
            return .handled
        }
    }

    private var findRow: some View {
        HStack(spacing: 8) {
            if allowReplace {
                Button {
                    withAnimation(barAnimation) {
                        isReplaceExpanded.toggle()
                    }
                } label: {
                    Image(systemName: isReplaceExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(StudioPalette.cardSurface)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.04, pressScaleY: 0.93))
                .accessibilityLabel(isReplaceExpanded ? "置換バーを閉じる" : "置換バーを開く")
            }

            findInputField

            HStack(spacing: 4) {
                optionPill(
                    label: "Aa",
                    accessibilityTitle: "大文字と小文字を区別",
                    isSelected: isCaseSensitive
                ) {
                    withAnimation(barAnimation) {
                        isCaseSensitive.toggle()
                    }
                }

                optionPill(
                    label: ".*",
                    accessibilityTitle: "正規表現を使用",
                    isSelected: isRegularExpression
                ) {
                    withAnimation(barAnimation) {
                        isRegularExpression.toggle()
                    }
                }
            }

            if let activeSectionTitle, !activeSectionTitle.isEmpty, !query.isEmpty, matchCount > 0 {
                Text(activeSectionTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 140, alignment: .leading)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(StudioPalette.elevatedSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
            }

            Text(matchCounterText)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(matchCounterColor)
                .frame(minWidth: 52, alignment: .trailing)

            HStack(spacing: 4) {
                navigationButton(
                    systemImage: "chevron.up",
                    accessibilityLabel: "前の候補",
                    isEnabled: canNavigateMatches,
                    action: onFindPrevious
                )

                navigationButton(
                    systemImage: "chevron.down",
                    accessibilityLabel: "次の候補",
                    isEnabled: canNavigateMatches,
                    action: onFindNext
                )
            }

            Button(action: onClose) {
                HStack(spacing: 4) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkSecondary)
                    StudioKeycap("Esc")
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(StudioPalette.cardSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.04, pressScaleY: 0.93))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("検索バーを閉じる")
        }
    }

    private var findInputField: some View {
        let borderColor: Color = {
            if hasError {
                return StudioPalette.onAirRed
            }
            if focusedField == .query {
                return accentColor
            }
            return StudioPalette.hairline
        }()

        return HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hasError ? StudioPalette.onAirRed : StudioPalette.inkTertiary)

            TextField("検索...", text: $query)
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 12.5))
                .foregroundStyle(StudioPalette.inkPrimary)
                .focused($focusedField, equals: .query)
                .onSubmit {
                    onFindNext()
                }

            if !query.isEmpty {
                Button {
                    query = ""
                    focusedField = .query
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioPalette.inkTertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("検索文字列をクリア")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .frame(minWidth: 180, maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(borderColor, lineWidth: focusedField == .query || hasError ? 1.5 : 1)
        )
    }

    private var replaceRow: some View {
        HStack(spacing: 8) {
            Color.clear
                .frame(width: 24, height: 24)

            replaceInputField

            Button("置換", action: onReplaceCurrent)
                .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                .disabled(!canReplace)

            Button("すべて置換", action: onReplaceAll)
                .buttonStyle(StudioButtonStyle(.primary, accent: accentColor, compact: true))
                .disabled(!canReplace)
        }
    }

    private var replaceInputField: some View {
        let isFocused = focusedField == .replace

        return HStack(spacing: 6) {
            Image(systemName: "arrow.2.squarepath")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioPalette.inkTertiary)

            TextField("置換後のテキスト...", text: $replaceText)
                .textFieldStyle(.plain)
                .focusEffectDisabled()
                .font(.system(size: 12.5))
                .foregroundStyle(StudioPalette.inkPrimary)
                .focused($focusedField, equals: .replace)
                .onSubmit {
                    if canReplace {
                        onReplaceCurrent()
                    }
                }

            if !replaceText.isEmpty {
                Button {
                    replaceText = ""
                    focusedField = .replace
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioPalette.inkTertiary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("置換文字列をクリア")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .frame(minWidth: 180, maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(StudioPalette.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(isFocused ? accentColor : StudioPalette.hairline, lineWidth: isFocused ? 1.5 : 1)
        )
    }

    private func optionPill(
        label: String,
        accessibilityTitle: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(isSelected ? StudioPalette.inkPrimary : StudioPalette.inkSecondary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    Capsule(style: .continuous)
                        .fill(isSelected ? accentColor.opacity(0.24) : StudioPalette.cardSurface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(isSelected ? accentColor : StudioPalette.hairline, lineWidth: 1)
                )
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.05, pressScaleY: 0.92))
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(isSelected ? "オン" : "オフ")
    }

    private func navigationButton(
        systemImage: String,
        accessibilityLabel: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(isEnabled ? StudioPalette.inkPrimary : StudioPalette.inkTertiary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(StudioPalette.cardSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.04, pressScaleY: 0.93))
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
    }

    private func errorBanner(message: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(StudioPalette.onAirRed)

            Text(message)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioPalette.onAirRed)
                .lineLimit(2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(StudioPalette.onAirRed.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(StudioPalette.onAirRed.opacity(0.45), lineWidth: 1)
        )
    }
}

// MARK: - EditorStatusBar

public struct EditorStatusBar: View {
    public let metrics: EditorSelectionMetrics
    public let editorFontSize: Double
    public let accentColor: Color
    public let onZoomOut: () -> Void
    public let onZoomIn: () -> Void
    public let onZoomReset: () -> Void

    public init(
        metrics: EditorSelectionMetrics,
        editorFontSize: Double,
        accentColor: Color,
        onZoomOut: @escaping () -> Void,
        onZoomIn: @escaping () -> Void,
        onZoomReset: @escaping () -> Void
    ) {
        self.metrics = metrics
        self.editorFontSize = editorFontSize
        self.accentColor = accentColor
        self.onZoomOut = onZoomOut
        self.onZoomIn = onZoomIn
        self.onZoomReset = onZoomReset
    }

    public var body: some View {
        VStack(spacing: 0) {
            StudioDivider(.horizontal, style: .hairline)

            HStack(spacing: 10) {
                Text("行 \(metrics.caretLine) : 列 \(metrics.caretColumn)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(StudioPalette.inkPrimary)

                verticalHairline

                Text("全体 \(metrics.totalCharacters)字 (\(metrics.totalLines)行)")
                    .font(.system(size: 11, weight: .regular).monospacedDigit())
                    .foregroundStyle(StudioPalette.inkSecondary)

                if metrics.selectedCharacters > 0 {
                    verticalHairline

                    Text("選択 \(metrics.selectedCharacters)字 (発話 \(metrics.selectedSpokenCharacters)字 / 約\(Int(metrics.estimatedReadingSeconds.rounded()))秒)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(StudioPalette.inkPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(accentColor.opacity(0.20))
                        )
                        .overlay(
                            Capsule(style: .continuous)
                                .strokeBorder(accentColor.opacity(0.65), lineWidth: 1)
                        )
                }

                Spacer(minLength: 8)

                Text("UTF-8")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)

                verticalHairline

                zoomControls
            }
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(StudioPalette.shellSurface)
        }
    }

    private var verticalHairline: some View {
        Rectangle()
            .fill(StudioPalette.hairline)
            .frame(width: 1, height: 12)
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button(action: onZoomOut) {
                Text("-")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.05, pressScaleY: 0.92))
            .accessibilityLabel("文字サイズを小さくする")

            Button(action: onZoomReset) {
                Text("\(Int(editorFontSize.rounded()))pt")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(StudioPalette.inkPrimary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 38)
                    .frame(height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.04, pressScaleY: 0.93))
            .accessibilityLabel("文字サイズをリセット")

            Button(action: onZoomIn) {
                Text("+")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkSecondary)
                    .frame(width: 24, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(StudioPalette.cardSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.05, pressScaleY: 0.92))
            .accessibilityLabel("文字サイズを大きくする")
        }
    }
}

// MARK: - StudioConfirmOverwriteModal

public struct StudioConfirmOverwriteModal: View {
    public let title: String
    public let message: String
    public let confirmLabel: String
    public let onConfirm: () -> Void
    public let onCancel: () -> Void

    public init(
        title: String,
        message: String,
        confirmLabel: String,
        onConfirm: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.message = message
        self.confirmLabel = confirmLabel
        self.onConfirm = onConfirm
        self.onCancel = onCancel
    }

    public var body: some View {
        ZStack {
            StudioPalette.chassisBase
                .opacity(0.72)
                .ignoresSafeArea()
                .onTapGesture {
                    onCancel()
                }

            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    NativeSectionHeader("確認", systemImage: "exclamationmark.triangle.fill", accent: StudioPalette.signalAmber)

                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkPrimary)

                    Text(message)
                        .font(.system(size: 12.5))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)

                StudioDivider(.horizontal, style: .hairline)

                HStack(spacing: 10) {
                    Spacer(minLength: 0)

                    Button(action: onCancel) {
                        HStack(spacing: 6) {
                            Text("キャンセル")
                            StudioKeycap("Esc")
                        }
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, compact: true))
                    .keyboardShortcut(.cancelAction)

                    Button(confirmLabel, action: onConfirm)
                        .buttonStyle(StudioButtonStyle(.primary, compact: true))
                        .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
            .frame(width: 420)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(StudioPalette.elevatedSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(StudioPalette.specularBorder, lineWidth: 1)
            )
        }
    }
}
