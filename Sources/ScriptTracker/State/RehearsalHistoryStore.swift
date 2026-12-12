import Foundation
import SwiftUI

public struct SectionTiming: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var sectionTitle: String
    public var duration: TimeInterval
    public var estimatedDuration: TimeInterval

    public init(
        id: UUID = UUID(),
        sectionTitle: String,
        duration: TimeInterval,
        estimatedDuration: TimeInterval
    ) {
        self.id = id
        self.sectionTitle = sectionTitle
        self.duration = duration
        self.estimatedDuration = estimatedDuration
    }

    public var overtimeSeconds: TimeInterval {
        duration - estimatedDuration
    }
}

public struct RehearsalRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public var date: Date
    public var scriptTitle: String
    public var actualDuration: TimeInterval
    public var targetDuration: TimeInterval
    public var completionRate: Double
    public var averageCharsPerMinute: Double
    public var sectionTimings: [SectionTiming]

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        scriptTitle: String,
        actualDuration: TimeInterval,
        targetDuration: TimeInterval,
        completionRate: Double,
        averageCharsPerMinute: Double,
        sectionTimings: [SectionTiming] = []
    ) {
        self.id = id
        self.date = date
        self.scriptTitle = scriptTitle
        self.actualDuration = actualDuration
        self.targetDuration = targetDuration
        self.completionRate = completionRate
        self.averageCharsPerMinute = averageCharsPerMinute
        self.sectionTimings = sectionTimings
    }

    public var overtimeSeconds: TimeInterval {
        actualDuration - targetDuration
    }

    public var paceLabel: String {
        switch averageCharsPerMinute {
        case ..<1: return "計測なし"
        case ..<260: return "ゆっくり"
        case 260..<380: return "ちょうど良い"
        case 380..<460: return "やや早口"
        default: return "早口"
        }
    }
}

@MainActor
public final class RehearsalHistoryStore: ObservableObject {
    public static let maxRecords = 50
    @Published public private(set) var records: [RehearsalRecord] = []
    @Published public private(set) var storageError: String?
    @Published private(set) var hasUnsavedRecords = false
    @Published private(set) var canUndoDeletion = false
    private(set) var isReadOnly = false

    private let fileURL: URL
    private let fileManager: FileManager
    private var lastDeletedRecord: RehearsalRecord?

    public init(storageURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.fileURL = storageURL ?? Self.defaultStorageURL(fileManager: fileManager)
        load()
    }

    @discardableResult
    public func addRecord(_ record: RehearsalRecord) -> Bool {
        guard !isReadOnly else { return false }
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        records.sort { $0.date > $1.date }
        if records.count > Self.maxRecords {
            records = Array(records.prefix(Self.maxRecords))
        }
        if records.count == Self.maxRecords { lastDeletedRecord = nil }
        canUndoDeletion = lastDeletedRecord != nil
        hasUnsavedRecords = true
        return retrySave()
    }

    public func deleteRecord(id: UUID) {
        guard let record = records.first(where: { $0.id == id }),
              save(records.filter { $0.id != id }) else { return }
        lastDeletedRecord = record
        canUndoDeletion = true
    }

    public func clearAll() {
        guard !records.isEmpty, save([]) else { return }
        lastDeletedRecord = nil
        canUndoDeletion = false
    }

    func undoDeletion() {
        guard let lastDeletedRecord,
              save((records + [lastDeletedRecord]).sorted { $0.date > $1.date }) else { return }
        self.lastDeletedRecord = nil
        canUndoDeletion = false
    }

    @discardableResult
    func retrySave() -> Bool {
        save(records)
    }

    private static func defaultStorageURL(fileManager: FileManager) -> URL {
        let appSupportDir = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupportDir
            .appendingPathComponent("ScriptTracker", isDirectory: true)
            .appendingPathComponent("rehearsal_history.json", isDirectory: false)
    }

    private func load() {
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let decoded = try decoder.decode([RehearsalRecord].self, from: data)
            records = Array(decoded.sorted { $0.date > $1.date }.prefix(Self.maxRecords))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            records = []
        } catch {
            let underlying = (error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
            if underlying?.domain == NSPOSIXErrorDomain, underlying?.code == Int(POSIXErrorCode.ENOTDIR.rawValue) { return }
            isReadOnly = true
            storageError = "リハーサル履歴を読み込めません。元のファイルを確認してからアプリを開き直してください。"
        }
    }

    private func save(_ updatedRecords: [RehearsalRecord]) -> Bool {
        guard !isReadOnly else { return false }
        do {
            let directory = fileURL.deletingLastPathComponent()
            if !fileManager.fileExists(atPath: directory.path) {
                try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(updatedRecords)
            try data.write(to: fileURL, options: [.atomic])
            records = updatedRecords
            hasUnsavedRecords = false
            storageError = nil
            return true
        } catch {
            storageError = "履歴を保存できません。保存先を確認して再試行してください。\n\(error.localizedDescription)"
            return false
        }
    }
}

private enum RehearsalFormatter {
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let minutes = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", minutes, secs)
    }

    static func signedDelta(_ seconds: TimeInterval) -> String {
        let rounded = Int(seconds.rounded())
        if rounded == 0 { return "±0:00" }
        let prefix = rounded > 0 ? "+" : "-"
        let absVal = abs(rounded)
        return String(format: "%@%d:%02d", prefix, absVal / 60, absVal % 60)
    }

    static func percentage(_ rate: Double) -> String {
        let normalized = rate > 1.0 ? min(rate, 100.0) : max(0.0, rate) * 100.0
        return String(format: "%.0f%%", normalized.rounded())
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
    }
}

public struct RehearsalHistorySheet: View {
    @ObservedObject public var store: RehearsalHistoryStore
    public let accentColor: Color
    public var onClose: () -> Void

    @State private var selectedRecordID: UUID?
    @State private var isShowingClearConfirmation = false

    public init(store: RehearsalHistoryStore, accentColor: Color = .accentColor, onClose: @escaping () -> Void) {
        self.store = store
        self.accentColor = accentColor
        self.onClose = onClose
    }

    private var activeRecord: RehearsalRecord? {
        if let selectedRecordID, let matched = store.records.first(where: { $0.id == selectedRecordID }) {
            return matched
        }
        return store.records.first
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    StudioSectionLabel("REHEARSAL ANALYTICS")
                    HStack(spacing: 6) {
                        Text("リハーサル履歴と振り返り")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                        Text("\(store.records.count)/\(RehearsalHistoryStore.maxRecords)")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(StudioPalette.inkTertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(StudioPalette.chassisBase, in: Capsule())
                    }
                }

                Spacer()

                if !store.records.isEmpty {
                    Button(role: .destructive) {
                        isShowingClearConfirmation = true
                    } label: {
                        Label("すべて削除", systemImage: "trash")
                    }
                    .buttonStyle(StudioButtonStyle(.destructive, accent: accentColor, compact: true))
                    .focusable()
                    .confirmationDialog("すべてのリハーサル履歴を削除しますか？", isPresented: $isShowingClearConfirmation, titleVisibility: .visible) {
                        Button("すべて削除", role: .destructive) {
                            store.clearAll()
                            selectedRecordID = nil
                        }
                        Button("キャンセル", role: .cancel) {}
                    }
                }

                Button("閉じる", action: onClose)
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                    .keyboardShortcut(.cancelAction)
                    .panelCloseFocus()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            StudioDivider(.horizontal, style: .etched)

            if let storageError = store.storageError {
                HStack {
                    Text(storageError)
                        .foregroundStyle(StudioPalette.signalAmber)
                    Spacer()
                    if store.hasUnsavedRecords {
                        Button("再試行") { store.retrySave() }
                            .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                            .focusable()
                    }
                }
                .font(.system(size: 12))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            }

            if store.canUndoDeletion {
                Button("直前の削除を取り消す") { store.undoDeletion() }
                    .buttonStyle(StudioButtonStyle(.secondary, accent: accentColor, compact: true))
                    .focusable()
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }

            if store.records.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(StudioPalette.inkTertiary)
                    Text("リハーサル履歴がありません")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                    Text("練習後に「記録戻す」を押すと、所要時間・発話速度・セクション別分析がここに残ります。")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioPalette.inkSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        if let record = activeRecord {
                            JellyRubberCard(appearIndex: 0) {
                                summaryCard(for: record, isLatest: record.id == store.records.first?.id)
                            }
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            StudioSectionLabel("PAST SESSIONS")
                            LazyVStack(spacing: 6) {
                                ForEach(Array(store.records.enumerated()), id: \.element.id) { idx, record in
                                    JellyRubberCard(appearIndex: idx + 1) {
                                        historyRow(record: record, isSelected: activeRecord?.id == record.id, isLatest: store.records.first?.id == record.id)
                                    }
                                }
                            }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudioPalette.shellSurface)
        .preferredColorScheme(.dark)
    }

    private func summaryCard(for record: RehearsalRecord, isLatest: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(isLatest ? "LATEST" : "SELECTED")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .tracking(1.0)
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(accentColor.opacity(0.15), in: Capsule())
                        Text(RehearsalFormatter.dateTime(record.date))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioPalette.inkTertiary)
                    }
                    Text(record.scriptTitle.isEmpty ? "無題の原稿" : record.scriptTitle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(StudioPalette.inkPrimary)
                }
                Spacer()
                let over = record.overtimeSeconds
                let badgeColor: Color = over > 15 ? StudioPalette.onAirRed : (over > 0 ? StudioPalette.signalAmber : StudioPalette.signalEmerald)
                Text(over > 0 ? "\(RehearsalFormatter.signedDelta(over)) 超過" : "\(RehearsalFormatter.signedDelta(over)) 余裕")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(badgeColor.opacity(0.14), in: Capsule())
            }

            HStack(spacing: 10) {
                metricBox(title: "実績 / 目標", value: "\(RehearsalFormatter.duration(record.actualDuration)) / \(RehearsalFormatter.duration(record.targetDuration))")
                metricBox(title: "原稿達成率", value: RehearsalFormatter.percentage(record.completionRate))
                metricBox(title: "発話速度", value: "\(Int(record.averageCharsPerMinute.rounded())) 字/分 (\(record.paceLabel))")
            }

            if !record.sectionTimings.isEmpty {
                StudioDivider(.horizontal, style: .hairline)
                StudioSectionLabel("SECTION BREAKDOWN")
                let maxVal = max(record.sectionTimings.map { max($0.duration, $0.estimatedDuration) }.max() ?? 1, 1)
                VStack(spacing: 8) {
                    ForEach(record.sectionTimings) { timing in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(timing.sectionTitle)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(StudioPalette.inkPrimary)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(RehearsalFormatter.duration(timing.duration)) / 目安 \(RehearsalFormatter.duration(timing.estimatedDuration))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(StudioPalette.inkSecondary)
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    RoundedRectangle(cornerRadius: 3).fill(StudioPalette.chassisBase)
                                    RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.14))
                                        .frame(width: max(3, geo.size.width * min(1, timing.estimatedDuration / maxVal)))
                                    RoundedRectangle(cornerRadius: 3).fill(timing.duration > timing.estimatedDuration * 1.1 ? StudioPalette.signalAmber : accentColor)
                                        .frame(width: max(3, geo.size.width * min(1, timing.duration / maxVal)))
                                }
                            }
                            .frame(height: 6)
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(StudioPalette.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(StudioPalette.specularBorder, lineWidth: 0.75))
    }

    private func metricBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(StudioPalette.inkTertiary)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(StudioPalette.inkPrimary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(StudioPalette.chassisBase, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(StudioPalette.hairline, lineWidth: 0.75))
    }

    private func historyRow(record: RehearsalRecord, isSelected: Bool, isLatest: Bool) -> some View {
        HStack(spacing: 12) {
            Button {
                selectedRecordID = record.id
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.scriptTitle.isEmpty ? "無題の原稿" : record.scriptTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(StudioPalette.inkPrimary)
                            .lineLimit(1)
                        Text(RehearsalFormatter.dateTime(record.date))
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(StudioPalette.inkTertiary)
                    }
                    Spacer()
                    Text("\(RehearsalFormatter.duration(record.actualDuration)) / \(RehearsalFormatter.percentage(record.completionRate))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(StudioPalette.inkSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable()

            Button {
                store.deleteRecord(id: record.id)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioPalette.inkTertiary)
            }
            .buttonStyle(.plain)
            .focusable()
            .accessibilityLabel("リハーサル履歴「\(record.scriptTitle.isEmpty ? "無題の原稿" : record.scriptTitle)」を削除")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? StudioPalette.cardSurface : Color.white.opacity(0.025))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isSelected ? accentColor.opacity(0.45) : Color.clear, lineWidth: 0.75)
        )
    }
}
