import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

@MainActor
final class UsageHistoryStore: ObservableObject {
    static let shared = UsageHistoryStore()
    @Published private(set) var samples: [UsageHistorySample] = []
    @Published private(set) var storageError: String?
    @Published var isRecording: Bool {
        didSet { UserDefaults.standard.set(isRecording, forKey: "limit-bar.history-recording.v1") }
    }
    private let file: URL
    private let writer = DispatchQueue(label: "artsvit.limitbar.history", qos: .utility)

    init(directory: URL? = nil) {
        isRecording = UserDefaults.standard.object(forKey: "limit-bar.history-recording.v1") as? Bool ?? true
        let root = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Limit Bar", isDirectory: true)
        file = root.appendingPathComponent("usage-history-v1.json")
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                samples = try JSONDecoder().decode([UsageHistorySample].self, from: Data(contentsOf: file))
                    .filter { $0.date >= Date().addingTimeInterval(-UsageHistoryPolicy.retention) && $0.date <= Date() }
            } catch {
                storageError = "Saved history could not be read. New observations will start a new history."
            }
        }
    }

    func record(_ service: ServiceLimit) {
        guard isRecording, service.isConnected else { return }
        samples = UsageHistoryPolicy.recording(
            UsageHistorySample(provider: service.id.rawValue, date: service.lastUpdated ?? Date(),
                               session: service.current?.remainingPercent, weekly: service.weekly?.remainingPercent),
            in: samples
        )
        save()
    }

    func clear() {
        samples = []
        save()
    }

    private func save() {
        let snapshot = samples
        let destination = file
        writer.async { [weak self] in
            do {
                let data = try JSONEncoder().encode(snapshot)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: destination, options: .atomic)
                Task { @MainActor [weak self] in self?.storageError = nil }
            } catch {
                Task { @MainActor [weak self] in self?.storageError = "History could not be saved on this Mac." }
            }
        }
    }
}

private enum CompactStatsPeriod: String, CaseIterable, Identifiable {
    case day = "24h"
    case week = "7d"
    case month = "30d"

    var id: String { rawValue }

    var duration: TimeInterval {
        switch self {
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        }
    }

    var bucketCount: Int {
        switch self {
        case .day: return 12
        case .week: return 7
        case .month: return 15
        }
    }

    var startLabel: String {
        switch self {
        case .day: return "24h ago"
        case .week: return "7d ago"
        case .month: return "30d ago"
        }
    }
}

struct MenuStatsView: View {
    @EnvironmentObject private var store: LimitStore
    @ObservedObject private var history = UsageHistoryStore.shared
    @ObservedObject private var telemetryStore = LocalUsageTelemetryStore.shared
    @Binding var showsStats: Bool

    @State private var period: CompactStatsPeriod = .day
    @State private var window: HistoryLimitWindow = .session
    @State private var confirmsClear = false
    @State private var exportError: String?
    @State private var now = Date()

    private var visibleProviders: [LimitService] {
        let connected = Set(store.activeServices.filter(\.isConnected).map(\.id))
        let cutoff = now.addingTimeInterval(-period.duration)
        let recorded = Set(
            history.samples
                .filter { $0.date >= cutoff && $0.date <= now }
                .compactMap { LimitService(rawValue: $0.provider) }
        )
        let withTelemetry = Set(
            telemetryStore.telemetryByProvider
                .filter { $0.value.totalTokens > 0 || $0.value.sessionCount > 0 }
                .map(\.key)
        )
        let active = LimitService.activeCases.filter {
            connected.contains($0) || recorded.contains($0) || withTelemetry.contains($0)
        }
        return active.isEmpty ? LimitService.activeCases : active
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            header
            controls
            cards
            footer
        }
        .onAppear {
            telemetryStore.refreshIfNeeded(duration: period.duration, bucketCount: period.bucketCount)
        }
        .onChange(of: period) {
            telemetryStore.refreshIfNeeded(duration: period.duration, bucketCount: period.bucketCount, force: true)
        }
        .onChange(of: history.samples) {
            now = Date()
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { tick in
            now = tick
        }
        .alert(
            "Could not export history",
            isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })
        ) {
            Button("OK") { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button {
                showsStats = false
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Usage Stats")
                        .font(.system(size: 16, weight: .semibold))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Back to limits")

            Spacer()

            MenuHeaderIconButton(systemName: "chart.xyaxis.line", helpText: "Back to limits", isActive: true) {
                showsStats = false
            }

            MenuHeaderIconButton(systemName: "gearshape", helpText: "Open settings") {
                SettingsWindowPresenter.shared.open(store: store)
            }

            MenuHeaderIconButton(systemName: "power") {
                NSApp.terminate(nil)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 8) {
            CompactSegmentedControl(
                items: CompactStatsPeriod.allCases,
                selection: $period,
                label: { $0.rawValue }
            )

            CompactSegmentedControl(
                items: HistoryLimitWindow.allCases,
                selection: $window,
                label: { $0.rawValue }
            )
            .frame(width: 132)
        }
    }

    private var cards: some View {
        VStack(spacing: 10) {
            ForEach(visibleProviders) { service in
                let periodSamples = samples(for: service)
                let liveService = store.activeServices.first { $0.id == service }
                let resolvedWindow = effectiveWindow(for: periodSamples, live: liveService)
                let telemetry = telemetryStore.telemetryByProvider[service]
                CompactProviderStatsCard(
                    service: service,
                    liveService: liveService,
                    telemetry: telemetry ?? ProviderTelemetry(supportsTokens: service != .antigravity),
                    isLoadingTelemetry: telemetry == nil && telemetryStore.isLoading,
                    analysis: HistoryAnalysis(samples: periodSamples, window: resolvedWindow),
                    window: resolvedWindow,
                    isFallbackWindow: resolvedWindow != window,
                    period: period,
                    now: now
                )
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = history.storageError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 8) {
                Button {
                    history.isRecording.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(history.isRecording ? SettingsPalette.greenFill : Color.orange)
                            .frame(width: 6, height: 6)
                        Text(history.isRecording ? "Recording" : "Paused")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(history.isRecording ? Color.secondary : Color.orange)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(SettingsPalette.surfaceRaised, in: Capsule())
                    .overlay(Capsule().strokeBorder(SettingsPalette.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help(history.isRecording ? "Pause local history recording" : "Resume local history recording")

                Spacer(minLength: 4)

                if confirmsClear {
                    Button("Confirm clear") {
                        history.clear()
                        confirmsClear = false
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SettingsPalette.destructiveText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(SettingsPalette.destructiveButtonSurface, in: Capsule())
                    .overlay(Capsule().strokeBorder(SettingsPalette.destructiveBorder, lineWidth: 1))

                    Button("Cancel") {
                        confirmsClear = false
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                } else {
                    Button("Export CSV") {
                        exportCSV()
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(history.samples.isEmpty ? .tertiary : .secondary)
                    .disabled(history.samples.isEmpty)

                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)

                    Button("Clear") {
                        confirmsClear = true
                    }
                    .buttonStyle(.plain)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(history.samples.isEmpty ? .tertiary : .secondary)
                    .disabled(history.samples.isEmpty)
                }
            }
        }
        .padding(.top, 2)
    }

    private func samples(for service: LimitService) -> [UsageHistorySample] {
        let cutoff = now.addingTimeInterval(-period.duration)
        return history.samples.filter {
            $0.provider == service.rawValue && $0.date >= cutoff && $0.date <= now
        }
    }

    /// Weekly-only plans (such as Codex Pro Lite) should show weekly stats when
    /// currently weekly-only or when only weekly readings exist in the period.
    private func effectiveWindow(for samples: [UsageHistorySample], live: ServiceLimit?) -> HistoryLimitWindow {
        if window == .session {
            if let live, live.isConnected, live.current == nil, live.weekly != nil {
                return .weekly
            }
            if !samples.contains(where: { $0.session != nil }),
               samples.contains(where: { $0.weekly != nil }) {
                return .weekly
            }
        }
        return window
    }

    private func exportCSV() {
        let cutoff = now.addingTimeInterval(-period.duration)
        let filtered = history.samples.filter { $0.date >= cutoff && $0.date <= now }
        let csv = HistoryAnalysis(samples: filtered, window: window).csv
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Limit-Bar-history-\(period.rawValue).csv"
        panel.message = "Export recorded readings from the last \(period.rawValue)."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try csv.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}

private struct CompactSegmentedControl<Item: Hashable & Identifiable>: View {
    let items: [Item]
    @Binding var selection: Item
    let label: (Item) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = item == selection
                Button {
                    selection = item
                } label: {
                    Text(label(item))
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? SettingsPalette.actionText : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(SettingsPalette.actionButtonSurface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(SettingsPalette.actionBorder, lineWidth: 1)
                                    )
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(SettingsPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(SettingsPalette.border, lineWidth: 1)
        )
    }
}

private struct CompactProviderStatsCard: View {
    private struct ActivitySlot: Identifiable {
        let id: Int
        let start: Date
        let end: Date
        let amount: Int
        let hasData: Bool
        let isTokenActivity: Bool
    }

    let service: LimitService
    let liveService: ServiceLimit?
    let telemetry: ProviderTelemetry
    let isLoadingTelemetry: Bool
    let analysis: HistoryAnalysis
    let window: HistoryLimitWindow
    let isFallbackWindow: Bool
    let period: CompactStatsPeriod
    let now: Date

    @State private var hoveredSlot: ActivitySlot?

    private var color: Color { Color(nsColor: service.markerColor) }

    private var livePercent: Int? {
        if let liveService, liveService.isConnected {
            return window == .session ? liveService.current?.remainingPercent : liveService.weekly?.remainingPercent
        }
        return analysis.latest?.value
    }

    private var windowShortName: String {
        window == .session ? "5H" : "WEEKLY"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            cardHeader
            metricsGrid
            contextLine
            activityBarStrip
        }
        .padding(12)
        .settingsCardSurface(cornerRadius: 14, fill: SettingsPalette.surfaceRaised)
        .onChange(of: period) { hoveredSlot = nil }
        .onChange(of: window) { hoveredSlot = nil }
    }

    private var cardHeader: some View {
        HStack(spacing: 7) {
            ServiceIcon(service: service, size: 19)

            Text(service.shortName)
                .font(.callout.weight(.semibold))

            if isFallbackWindow {
                Text(window.rawValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(SettingsPalette.purpleText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(SettingsPalette.purpleChip, in: Capsule())
                    .overlay(Capsule().strokeBorder(SettingsPalette.purpleChipBorder, lineWidth: 1))
            }

            Spacer(minLength: 6)

            if let hoveredSlot {
                Text(slotHoverText(hoveredSlot))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
                    .monospacedDigit()
            } else if let livePercent {
                Text(livePercent == 0 ? "Depleted" : "\(livePercent)% left")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(livePercent == 0 ? .secondary : .primary)
                    .monospacedDigit()
            } else {
                Text("—")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var metricsGrid: some View {
        HStack(spacing: 8) {
            metricCell(title: firstMetricTitle, value: firstMetricValue)
            metricCell(title: quotaMetricTitle, value: quotaMetricValue)
            metricCell(title: thirdMetricTitle, value: thirdMetricValue)
        }
    }

    private func metricCell(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
            Text(title)
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var contextLine: some View {
        Text(contextSummary)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var activityBarStrip: some View {
        let slots = buildActivitySlots()
        let peak = max(slots.map(\.amount).max() ?? 0, slots.first?.isTokenActivity == true ? 1 : 10)

        return VStack(spacing: 4) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(slots) { slot in
                    let isHovered = hoveredSlot?.id == slot.id
                    let fillFraction = slot.amount > 0
                        ? max(CGFloat(slot.amount) / CGFloat(peak), 0.22)
                        : 0

                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(slot.hasData ? SettingsPalette.trackTop : SettingsPalette.trackTop.opacity(0.45))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(isHovered ? color.opacity(0.5) : SettingsPalette.trackBorder, lineWidth: isHovered ? 1 : 0.5)
                            )

                        if fillFraction > 0 {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [color, color.opacity(0.68)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: max(24 * fillFraction, 4))
                                .opacity(isHovered ? 1 : 0.9)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                    .onHover { hovering in
                        hoveredSlot = hovering ? slot : (hoveredSlot?.id == slot.id ? nil : hoveredSlot)
                    }
                }
            }

            HStack {
                Text(period.startLabel)
                Spacer()
                Text("Now")
            }
            .font(.system(size: 9))
            .foregroundStyle(.tertiary)
        }
    }

    private func buildActivitySlots() -> [ActivitySlot] {
        let count = period.bucketCount
        let start = now.addingTimeInterval(-period.duration)
        let step = period.duration / Double(count)

        if analysis.observedDrop > 0 {
            return analysis.burnBuckets(count: count, duration: period.duration, now: now).map {
                ActivitySlot(
                    id: $0.id,
                    start: $0.start,
                    end: $0.end,
                    amount: $0.burned,
                    hasData: $0.hasObservations,
                    isTokenActivity: false
                )
            }
        }

        if telemetry.tokenBuckets.count == count, telemetry.tokenBuckets.contains(where: { $0 > 0 }) {
            return (0..<count).map { index in
                let bucketStart = start.addingTimeInterval(Double(index) * step)
                let amount = telemetry.tokenBuckets[index]
                return ActivitySlot(
                    id: index,
                    start: bucketStart,
                    end: bucketStart.addingTimeInterval(step),
                    amount: amount,
                    hasData: amount > 0,
                    isTokenActivity: true
                )
            }
        }

        return analysis.burnBuckets(count: count, duration: period.duration, now: now).map {
            ActivitySlot(
                id: $0.id,
                start: $0.start,
                end: $0.end,
                amount: $0.burned,
                hasData: $0.hasObservations,
                isTokenActivity: false
            )
        }
    }

    private func slotHoverText(_ slot: ActivitySlot) -> String {
        let timeText: String
        if period == .day {
            timeText = "\(slot.start.formatted(date: .omitted, time: .shortened))–\(slot.end.formatted(date: .omitted, time: .shortened))"
        } else {
            timeText = slot.start.formatted(date: .abbreviated, time: .omitted)
        }
        if slot.amount > 0 {
            if slot.isTokenActivity {
                let unit = telemetry.supportsTokens ? "tok" : (slot.amount == 1 ? "chat" : "chats")
                let formatted = telemetry.supportsTokens ? ProviderTelemetry.formatTokens(slot.amount) : "\(slot.amount)"
                return "\(formatted) \(unit) · \(timeText)"
            }
            return "-\(slot.amount)% of \(windowShortName.lowercased()) · \(timeText)"
        }
        return (slot.hasData ? "Idle · " : "No data · ") + timeText
    }

    // MARK: - Metrics

    private var firstMetricTitle: String {
        telemetry.supportsTokens ? "TOKENS" : "CHATS"
    }

    private var firstMetricValue: String {
        if isLoadingTelemetry { return "…" }
        if telemetry.supportsTokens {
            return telemetry.totalTokens > 0 ? ProviderTelemetry.formatTokens(telemetry.totalTokens) : "0"
        }
        return "\(telemetry.sessionCount)"
    }

    private var quotaMetricTitle: String {
        guard analysis.comparableIntervals > 0 else { return "QUOTA USED" }
        if analysis.observedDrop >= 100 {
            return "\(windowShortName) QUOTAS"
        }
        return "OF \(windowShortName) CAP"
    }

    private var quotaMetricValue: String {
        guard analysis.comparableIntervals > 0 else { return "—" }
        if analysis.observedDrop >= 100 {
            let cycles = Double(analysis.observedDrop) / 100.0
            return String(format: "%.1f×", cycles)
        }
        return "\(analysis.observedDrop)%"
    }

    private var thirdMetricTitle: String {
        if analysis.resetCount > 0 { return "RESETS" }
        if let _ = runwayText { return "RUNWAY" }
        return period == .day ? "PACE" : "LOWEST"
    }

    private var thirdMetricValue: String {
        if analysis.resetCount > 0 {
            return "\(analysis.resetCount)"
        }
        if let runway = runwayText {
            return runway
        }
        if period == .day {
            return paceText
        }
        return analysis.lowest?.value.map { "\($0)%" } ?? "—"
    }

    private var paceText: String {
        guard let ratePerHour = analysis.dropRatePerHour else { return "—" }
        if analysis.observedDrop == 0 { return "Idle" }
        return ratePerHour >= 1 ? "\(Int(ratePerHour.rounded()))%/h" : "<1%/h"
    }

    private var runwayText: String? {
        guard period == .day,
              let livePercent, livePercent > 0,
              let ratePerHour = analysis.dropRatePerHour, ratePerHour >= 1 else {
            return nil
        }
        let hours = Double(livePercent) / ratePerHour
        if let liveService {
            let balance = window == .session ? liveService.current : liveService.weekly
            if let balance, balance.hasKnownReset {
                let untilResetHours = balance.resetsAt.timeIntervalSinceNow / 3_600
                if untilResetHours > 0 && hours >= untilResetHours {
                    return "On track"
                }
            }
        }
        if hours < 1 { return "<1h" }
        if hours < 24 { return "~\(Int(hours.rounded()))h" }
        return "~\(Int((hours / 24).rounded()))d"
    }

    private var contextSummary: String {
        if isLoadingTelemetry {
            return "Scanning local sessions…"
        }
        if telemetry.supportsTokens {
            if telemetry.totalTokens > 0 {
                let output = ProviderTelemetry.formatTokens(telemetry.outputTokens)
                let cached = ProviderTelemetry.formatTokens(telemetry.cachedTokens)
                let chats = telemetry.sessionCount == 1 ? "1 chat" : "\(telemetry.sessionCount) chats"
                return "\(output) out · \(cached) cached · \(chats)"
            }
            return "No local chats in the last \(period.rawValue)"
        }

        let chats = telemetry.sessionCount == 1 ? "1 local chat" : "\(telemetry.sessionCount) local chats"
        if let ratePerHour = analysis.dropRatePerHour, analysis.observedDrop > 0 {
            let pace = period == .day
                ? (ratePerHour >= 1 ? "\(Int(ratePerHour.rounded()))%/h" : "<1%/h")
                : String(format: "%.1f×/d", (ratePerHour * 24) / 100)
            return "\(chats) · \(pace) · quota-only"
        }
        return "\(chats) · quota-only (no token logs)"
    }
}
