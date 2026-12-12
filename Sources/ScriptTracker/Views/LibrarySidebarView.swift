import SwiftUI

public struct LibrarySidebarView: View {
    @ObservedObject public var viewModel: ScriptTrackerViewModel
    @ObservedObject public var library: ScriptLibraryStore
    @ObservedObject public var settings: AppSettings

    public var onShowHistory: () -> Void
    public var onShowShortcuts: () -> Void

    public enum SidebarTab: String, CaseIterable, Identifiable {
        case library = "マイ原稿"
        case outline = "アウトライン"
        public var id: String { rawValue }
    }

    @State private var selectedTab: SidebarTab = .library
    @State private var searchText: String = ""
    @State private var isShowingSettings = false
    @State private var hoveredScriptID: UUID?

    public init(
        viewModel: ScriptTrackerViewModel,
        library: ScriptLibraryStore,
        settings: AppSettings,
        onShowHistory: @escaping () -> Void = {},
        onShowShortcuts: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.library = library
        self.settings = settings
        self.onShowHistory = onShowHistory
        self.onShowShortcuts = onShowShortcuts
    }

    private var isLive: Bool {
        viewModel.trackingState.isListening || viewModel.isDemoRunning
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Traffic-light breathing space + brand engraving
            HStack {
                Spacer()
                engineStatusBadge
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .padding(.bottom, 10)

            if viewModel.displayMonitor.isMirroringActive {
                Button {
                    viewModel.isShowingPreflight = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudioPalette.signalAmber)
                        Text("ミラーリング検出: カンペ映り込み注意")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(StudioPalette.signalAmber.opacity(0.16)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(StudioPalette.signalAmber.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            // MARK: - Top Control Hub (ON AIR Tally + Oscilloscope + Mode + Timecode)
            sidebarPrimarySection
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            StudioDivider(.horizontal, style: .etched)

            // MARK: - Navigation Tabs (Custom Sliding Pill)
            StudioSegmentedControl(
                selection: $selectedTab,
                items: [
                    StudioSegmentedItem(.library, label: "マイ原稿", systemImage: "doc.text"),
                    StudioSegmentedItem(.outline, label: "アウトライン", systemImage: "list.bullet.indent")
                ],
                accent: settings.theme.accentColor,
                compact: true
            )
            .tutorialAnchor(.scriptLibrary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            switch selectedTab {
            case .library:
                libraryTabView
            case .outline:
                outlineTabView
            }

            StudioDivider(.horizontal, style: .etched)

            // MARK: - Hardware Keycap Action Deck
            sidebarActionDeck
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

            StudioDivider(.horizontal, style: .hairline)

            // MARK: - Minimal Utility Footer
            sidebarFooter
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .background(StudioPalette.shellSurface)
        .onChange(of: viewModel.isEditing) { _, editing in
            if editing {
                selectedTab = .library
            }
        }
    }

    private var isLocalStarting: Bool {
        if case .starting = viewModel.asrCoordinator.serverManager.status { return true }
        return false
    }

    private var engineStatusBadge: some View {
        VisualEngineBadge(
            engineType: settings.speechEngine,
            isListening: viewModel.trackingState.isListening,
            isStarting: isLocalStarting,
            isFallback: viewModel.asrCoordinator.isFallbackActive
        )
    }

    // MARK: - Primary Section

    private var sidebarPrimarySection: some View {
        VStack(spacing: 9) {
            // Solid Crisp ON-AIR Tally Button + Integrated Oscilloscope (Zero Gradients)
            Button {
                viewModel.toggleListening()
            } label: {
                VStack(spacing: 7) {
                    HStack(spacing: 8) {
                        // Morphing REC Circle <-> STOP Square
                        ZStack {
                            RoundedRectangle(cornerRadius: viewModel.trackingState.isListening ? 2 : 6, style: .continuous)
                                .fill(viewModel.trackingState.isListening ? StudioPalette.onAirRed : settings.theme.accentColor)
                                .frame(width: 10, height: 10)
                        }
                        .frame(width: 16, height: 16)
                        .background(
                            Circle()
                                .fill(viewModel.trackingState.isListening ? StudioPalette.onAirRed.opacity(0.22) : settings.theme.accentColor.opacity(0.18))
                        )
                        .animation(viewModel.trackingState.isListening ? ElasticMotion.squishRelease : ElasticMotion.liquidClose, value: viewModel.trackingState.isListening)

                        HStack(spacing: 6) {
                            Text(viewModel.trackingState.isListening ? "音声追従を停止" : "音声追従を開始")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(StudioPalette.inkPrimary)
                            if viewModel.trackingState.isListening {
                                VisualStatusBeacon(state: .live, accent: StudioPalette.onAirRed, size: 6)
                            }
                        }

                        Spacer()

                        StudioKeycap("⌘↩")
                    }

                    // Isolated 12-bar Canvas Oscilloscope
                    LiveAudioOscilloscope(
                        audioLevel: viewModel.audioLevel,
                        isActive: isLive,
                        accent: viewModel.trackingState.isListening ? StudioPalette.onAirRed : settings.theme.accentColor
                    )
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(StudioPalette.chassisBase)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(StudioPalette.hairline, lineWidth: 1)
                    )
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(viewModel.trackingState.isListening ? StudioPalette.obsidianPurpleSurface : StudioPalette.cardSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(
                            viewModel.trackingState.isListening
                                ? StudioPalette.obsidianPurple
                                : StudioPalette.specularBorder,
                            lineWidth: viewModel.trackingState.isListening ? 1.5 : 1
                        )
                )
            }
            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.04, pressScaleY: 0.93))
            .help("音声追従を開始/一時停止 (⌘Return)")
            .tutorialAnchor(.voiceTracking)

            // Custom Mode Switcher (Zero Picker(.segmented))
            StudioSegmentedControl(
                selection: $viewModel.isEditing,
                items: [
                    StudioSegmentedItem(false, label: "発表ステージ", systemImage: "play.display"),
                    StudioSegmentedItem(true, label: "原稿エディタ", systemImage: "pencil.line")
                ],
                accent: settings.theme.accentColor
            )
            .opacity(viewModel.trackingState.isListening ? 0.55 : 1.0)
            .tutorialAnchor(.modeSwitcher)

            // Master Timecode + 24-Segment LED Gauge
            CountdownPillView(
                metrics: viewModel.metrics,
                isTimerRunning: viewModel.isTimerActive,
                targetMinutes: $settings.targetDurationMinutes,
                enableSoundAlert: $settings.enableTimerSoundAlert,
                accentColor: settings.theme.accentColor,
                onToggleTimer: { viewModel.toggleCountdown() },
                onResetTimer: { viewModel.resetCountdown() },
                onSelectMinutes: { viewModel.setTargetMinutes($0) }
            )
            .tutorialAnchor(.countdownTimer)
        }
    }

    // MARK: - Hardware Keycap Action Deck

    private var sidebarActionDeck: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                keycapTile(
                    title: "前の文",
                    systemImage: "chevron.up",
                    isActive: false,
                    help: "前の文へ移動 (⌘⌥↑)"
                ) {
                    viewModel.previousSentence()
                }

                keycapTile(
                    title: "次の文",
                    systemImage: "chevron.down",
                    isActive: false,
                    help: "次の文へ移動 (⌘⌥↓)"
                ) {
                    viewModel.nextSentence()
                }

                if viewModel.metrics.elapsedTime >= 5 {
                    keycapTile(
                        title: "記録戻す",
                        systemImage: "checkmark.circle",
                        isActive: true,
                        tint: StudioPalette.signalEmerald,
                        help: "リハーサル履歴に保存して先頭へ戻す (⌘⇧R)"
                    ) {
                        viewModel.recordRehearsalAndReset()
                    }
                } else {
                    keycapTile(
                        title: "先頭へ",
                        systemImage: "arrow.counterclockwise",
                        isActive: false,
                        help: "先頭にリセット (⌘R)"
                    ) {
                        viewModel.resetProgress()
                    }
                }
            }
            .tutorialAnchor(.actionDeckNav)

            HStack(spacing: 6) {
                keycapTile(
                    title: viewModel.isDemoRunning ? "停止" : "デモ",
                    systemImage: viewModel.isDemoRunning ? "stop.fill" : "play.circle",
                    isActive: viewModel.isDemoRunning,
                    tint: StudioPalette.signalAmber,
                    help: "マイクなしで追従をプレビュー (⌘⇧D)"
                ) {
                    viewModel.toggleDemoMode()
                }

                keycapTile(
                    title: "カンペ",
                    systemImage: viewModel.isFloatingOverlayVisible ? "rectangle.on.rectangle.fill" : "rectangle.on.rectangle",
                    isActive: viewModel.isFloatingOverlayVisible,
                    tint: settings.theme.accentColor,
                    help: "最前面フローティングHUDを表示/非表示 (⌘⌥U)"
                ) {
                    viewModel.toggleOverlay()
                }

                keycapTile(
                    title: "集中",
                    systemImage: "arrow.up.left.and.arrow.down.right",
                    isActive: viewModel.isZenMode,
                    tint: settings.theme.accentColor,
                    help: "集中モード (⌘⌥Z)"
                ) {
                    viewModel.toggleZenMode()
                }
            }
            .tutorialAnchor(.actionDeckTools)

            HStack(spacing: 6) {
                keycapTile(
                    title: "診断前",
                    systemImage: "checklist.checked",
                    isActive: viewModel.isShowingPreflight,
                    tint: StudioPalette.signalEmerald,
                    help: "本番前プリフライトチェック (⌘⌥P)"
                ) {
                    viewModel.isShowingPreflight = true
                }
                .workspacePanelTrigger(.preflight)

                keycapTile(
                    title: "Q&A",
                    systemImage: "questionmark.bubble",
                    isActive: viewModel.isShowingQADrawer,
                    tint: settings.theme.accentColor,
                    help: "想定Q&A・パニック要約ドロワー (⌘⌥Q)"
                ) {
                    viewModel.isShowingQADrawer = true
                }
                .workspacePanelTrigger(.qa)

                keycapTile(
                    title: "録音文字",
                    systemImage: "waveform.badge.mic",
                    isActive: viewModel.isShowingVoiceTranscriber,
                    tint: settings.theme.accentColor,
                    help: "音声を録音して全文文字起こし・スピーチ診断 (⌘⇧M)"
                ) {
                    viewModel.isShowingVoiceTranscriber = true
                }
                .workspacePanelTrigger(.voice)
            }
            .tutorialAnchor(.actionDeckPrep)
        }
    }

    private func keycapTile(
        title: String,
        systemImage: String,
        isActive: Bool,
        tint: Color? = nil,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        let activeColor = tint ?? settings.theme.accentColor
        return Button(action: action) {
            VStack(spacing: 3.5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(height: 14)
                Text(title)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(isActive ? activeColor : StudioPalette.inkSecondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isActive
                            ? activeColor.opacity(0.16)
                            : StudioPalette.cardSurface
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isActive ? activeColor.opacity(0.55) : Color.white.opacity(0.07),
                        lineWidth: 0.75
                    )
            )
            .shadow(color: .black.opacity(0.35), radius: 1, y: 1.5)
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.06, pressScaleY: 0.91))
        .help(help)
    }

    // MARK: - Utility Footer

    private var sidebarFooter: some View {
        HStack(spacing: 6) {
            Button {
                onShowHistory()
            } label: {
                Label("履歴", systemImage: "chart.bar.doc.horizontal")
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("リハーサル履歴と振り返り")
            .workspacePanelTrigger(.history)

            Button {
                onShowShortcuts()
            } label: {
                Label("ガイド", systemImage: "questionmark.circle")
            }
            .buttonStyle(StudioButtonStyle(.ghost, accent: settings.theme.accentColor, compact: true))
            .help("ショートカット & 演出キューガイド")
            .workspacePanelTrigger(.shortcuts)

            Spacer()

            Button {
                isShowingSettings.toggle()
            } label: {
                Label("設定", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
            .tutorialAnchor(.settingsButton)
            .popover(isPresented: $isShowingSettings, arrowEdge: .trailing) {
                SettingsPopoverView(
                    settings: settings,
                    audioDevices: viewModel.audioDevices,
                    serverManager: viewModel.asrCoordinator.serverManager,
                    updateManager: viewModel.updateManager,
                    onReplayTutorial: { viewModel.replayOnboardingTutorial() }
                )
            }
            .help("表示・音声・マイク設定")
        }
    }

    // MARK: - My Scripts Library Tab

    private var libraryTabView: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                StudioSearchField(
                    text: $searchText,
                    placeholder: "原稿を検索... (⌘⇧F)",
                    accent: settings.theme.accentColor,
                    focusTrigger: viewModel.sidebarSearchFocusTrigger
                )

                HStack(spacing: 6) {
                    Button {
                        viewModel.createNewBlankScript(openEditor: true)
                    } label: {
                        Label("新規原稿", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
                    .help("新しい発表原稿を作成 (⌘N)")

                    Menu {
                        Button("クリップボードから作成") {
                            viewModel.createScriptFromClipboard()
                        }
                        Button("5分LTテンプレート") {
                            viewModel.createScriptFromTemplate(title: "LT発表（5分）", content: SampleScripts.ltTemplate, targetMinutes: 5)
                        }
                        Button("研究発表テンプレート") {
                            viewModel.createScriptFromTemplate(title: "研究発表", content: SampleScripts.researchTemplate, targetMinutes: 7)
                        }
                        Divider()
                        Button("スライド (.pptx / Marp .md) から取り込み...") {
                            viewModel.importSlideDeckPanel()
                        }
                        Button("起動中の Keynote から発表者ノートを取り込み") {
                            viewModel.importFromKeynote()
                        }
                        Divider()
                        Button("外部ファイル (.md/.txt) を開く...") {
                            viewModel.openScriptFile()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(StudioPalette.inkSecondary)
                            .frame(width: 28, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(StudioPalette.cardSurface))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 0.75))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("テンプレート・ファイル読み込み")
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if filteredScripts.isEmpty && !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(StudioPalette.inkTertiary)
                    Text("“\(searchText)” に一致する原稿がありません")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                    Button("検索をクリア") {
                        searchText = ""
                        viewModel.sidebarSearchFocusTrigger &+= 1
                    }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: settings.theme.accentColor, compact: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 3) {
                        ForEach(Array(filteredScripts.enumerated()), id: \.element.id) { idx, item in
                            JellyRubberCard(appearIndex: idx) {
                                savedScriptRow(item)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func savedScriptRow(_ item: SavedScriptItem) -> some View {
        let isSelected = library.selectedScriptID == item.id
        let isHovered = hoveredScriptID == item.id

        return Button {
            viewModel.selectSavedScript(item)
        } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isSelected ? settings.theme.accentColor : Color.clear)
                    .frame(width: 2.5, height: 26)
                    .shadow(color: isSelected ? settings.theme.accentColor.opacity(0.6) : .clear, radius: 4)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if item.isPinned || isHovered {
                            SparklePopIconButton(
                                isOn: item.isPinned,
                                activeSymbol: "pin.fill",
                                inactiveSymbol: "pin",
                                activeColor: StudioPalette.signalAmber,
                                inactiveColor: StudioPalette.inkTertiary,
                                iconSize: 9.5
                            ) {
                                withAnimation(ElasticMotion.jellyPop) {
                                    library.togglePin(id: item.id)
                                }
                            }
                            .help(item.isPinned ? "ピン留め解除" : "ピン留め")
                        }
                        Text(item.title.isEmpty ? "無題の原稿" : item.title)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? StudioPalette.inkPrimary : StudioPalette.inkPrimary.opacity(0.78))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(Int(item.targetMinutes))m")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(isSelected ? settings.theme.accentColor : StudioPalette.inkTertiary)
                    }

                    HStack(spacing: 8) {
                        Text("\(item.content.count)字")
                        Text(item.language.shortCode)
                        Spacer()
                        Text(formatDate(item.updatedAt))
                    }
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? StudioPalette.cardSurface : (isHovered ? Color.white.opacity(0.035) : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Color.white.opacity(0.09) : Color.clear, lineWidth: 0.75)
            )
        }
        .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.03, pressScaleY: 0.95, enableHaptic: false))
        .onHover { hovering in
            hoveredScriptID = hovering ? item.id : (hoveredScriptID == item.id ? nil : hoveredScriptID)
        }
        .contextMenu {
            Button(item.isPinned ? "ピン留め解除" : "ピン留め") { library.togglePin(id: item.id) }
            Button("複製") {
                if let copy = library.duplicate(id: item.id) {
                    viewModel.selectSavedScript(copy)
                }
            }
            Divider()
            Button("削除", role: .destructive) {
                let targetID = item.id
                Task { @MainActor in
                    library.delete(id: targetID)
                    if let next = library.selectedScript {
                        viewModel.selectSavedScript(next)
                    } else {
                        viewModel.clearSelection()
                    }
                }
            }
        }
    }

    private var filteredScripts: [SavedScriptItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty { return library.sortedItems }
        return library.sortedItems.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.content.localizedCaseInsensitiveContains(query)
        }
    }

    private func formatDate(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }

    // MARK: - Cue-Sheet Outline Tab

    private struct OutlineRowItem: Identifiable {
        let sentence: ScriptSentence
        let sectionHeader: String?
        var id: Int { sentence.id }
    }

    private var outlineRows: [OutlineRowItem] {
        var result: [OutlineRowItem] = []
        let sentences = viewModel.parsedScript.sentences
        result.reserveCapacity(sentences.count)
        var lastSection: String?
        for sentence in sentences {
            let header: String?
            if let sec = sentence.sectionTitle, sec != lastSection {
                header = sec
                lastSection = sec
            } else {
                header = nil
                if sentence.sectionTitle == nil {
                    lastSection = nil
                }
            }
            result.append(OutlineRowItem(sentence: sentence, sectionHeader: header))
        }
        return result
    }

    private var outlineTabView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                NativeSectionHeader("アウトライン", systemImage: "list.bullet.indent")
                Spacer()
                Text("\(viewModel.parsedScript.sentences.isEmpty ? 0 : viewModel.currentSentenceIndex + 1)/\(viewModel.parsedScript.sentences.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(outlineRows) { row in
                            let sentence = row.sentence
                            let isCurrent = sentence.id == viewModel.currentSentenceIndex
                            let isPast = sentence.id < viewModel.currentSentenceIndex
                            let textColor: Color = isCurrent ? StudioPalette.inkPrimary : (isPast ? StudioPalette.inkTertiary : StudioPalette.inkSecondary)
                            let dotColor: Color = isCurrent
                                ? settings.theme.accentColor
                                : (isPast ? StudioPalette.signalEmerald.opacity(0.6) : Color.white.opacity(0.16))
                            let rawDisplay = ScriptCueParser.extractDisplayText(from: sentence.text)
                            let display = TeXMathParser.replaceMathWithReadableUnicode(in: rawDisplay.isEmpty ? sentence.text : rawDisplay)

                            Button {
                                viewModel.jumpToSentence(sentence.id)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Circle()
                                        .fill(dotColor)
                                        .frame(width: 6, height: 6)
                                        .shadow(color: isCurrent ? settings.theme.accentColor.opacity(0.7) : .clear, radius: 4)
                                        .padding(.top, 5)
                                    VStack(alignment: .leading, spacing: 2) {
                                        if let sec = row.sectionHeader {
                                            Text(sec)
                                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(settings.theme.accentColor)
                                        }
                                        Text(display.isEmpty ? sentence.text : display)
                                            .font(.system(size: 11.5))
                                            .foregroundStyle(textColor)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(isCurrent ? StudioPalette.cardSurface : Color.clear)
                                )
                            }
                            .buttonStyle(SquishyPillButtonStyle(pressScaleX: 1.03, pressScaleY: 0.95, enableHaptic: false))
                            .id(sentence.id)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                }
                .onChange(of: viewModel.currentSentenceIndex) { _, newIndex in
                    guard !viewModel.parsedScript.sentences.isEmpty else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(newIndex, anchor: .center)
                    }
                }
            }
        }
    }
}
