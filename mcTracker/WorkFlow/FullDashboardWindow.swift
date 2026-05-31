import AppKit
import Charts
import SwiftUI

// MARK: - Sidebar selection

public enum DashboardSection: String, CaseIterable, Identifiable {
    case explorer = "Explorer"
    case today    = "Today"
    case week     = "This Week"
    case events   = "Events"
    case insights = "Insights"
    case rules    = "Rules"

    public var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .explorer: return "magnifyingglass"
        case .today:    return "calendar.day.timeline.left"
        case .week:     return "calendar"
        case .events:   return "list.bullet.rectangle"
        case .rules:    return "slider.horizontal.3"
        case .insights: return "sparkles"
        }
    }
}

// MARK: - Root window

public struct FullDashboardWindow: View {
    @EnvironmentObject private var engine: TelemetryEngine
    @StateObject private var rules = RulesStore.shared
    @StateObject private var coordinator = ExplorerCoordinator.shared
    @State private var selection: DashboardSection = .explorer

    public init() {}

    public var body: some View {
        NavigationSplitView {
            List(DashboardSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
            .listStyle(.sidebar)
        } detail: {
            switch selection {
            case .explorer: ExplorerPane().environmentObject(coordinator)
            case .today:    TodayPane().environmentObject(coordinator)
            case .week:     WeekPane().environmentObject(coordinator)
            case .events:   EventsPane().environmentObject(coordinator)
            case .rules:    RulesPane().environmentObject(rules)
            case .insights: InsightsPane().environmentObject(coordinator)
            }
        }
        .navigationTitle("WorkFlow")
        .frame(minWidth: 1040, minHeight: 640)
        .onReceive(coordinator.$pendingSidebarSwitch) { pending in
            if pending {
                selection = .explorer
                coordinator.pendingSidebarSwitch = false
            }
        }
    }
}

// MARK: - Shared helpers

enum DashFmt {
    static func duration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let h = s / 3600
        let m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(s)s"
    }

    static func shortDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "EEE d"
        return f.string(from: date)
    }

    /// Returns ("+12%", .green) / ("−8%", .red) / ("—", .secondary) given a
    /// current value and a baseline. Useful for stat-card deltas.
    static func deltaLabel(current: Double, baseline: Double) -> (text: String, color: Color) {
        guard baseline > 0 else { return ("—", .secondary) }
        let pct = ((current - baseline) / baseline) * 100
        let sign = pct >= 0 ? "+" : "−"
        let text = "\(sign)\(Int(abs(pct).rounded()))%"
        let color: Color = pct >= 0 ? .green : .red
        return (text, color)
    }
}

// MARK: - Explorer pane (grand view)

struct ExplorerPane: View {
    @EnvironmentObject private var coordinator: ExplorerCoordinator
    @State private var allEvents: [FocusEvent] = []
    @State private var filtered: [FocusEvent] = []
    @State private var loadError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controlsBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    timelineChart
                    HStack(alignment: .top, spacing: 16) {
                        facetList(.category)
                        facetList(.project)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        facetList(.platform)
                        facetList(.language)
                    }
                    eventsTable
                    if let loadError {
                        Text(loadError).font(.caption).foregroundStyle(.red)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Explorer")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    exportCSV()
                } label: { Label("Export CSV", systemImage: "square.and.arrow.up") }
                    .help("Export the currently-filtered events to a CSV file.")
                Button { Task { await reload() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .onAppear { Task { await reload() } }
        .onChange(of: coordinator.filters) { _ in applyFilters() }
        .onChange(of: coordinator.timeRange) { _ in Task { await reload() } }
    }

    private var controlsBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("Time", selection: $coordinator.timeRange) {
                    ForEach(TimeRange.allCases) { r in
                        Text(r.displayName).tag(r)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 600)
                Spacer()
                Text(totalLabel)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if !coordinator.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(coordinator.allActive.enumerated()), id: \.offset) { _, chip in
                            chipView(facet: chip.facet, value: chip.value)
                        }
                        Button(role: .destructive) {
                            coordinator.clearAll()
                        } label: {
                            Label("Clear all", systemImage: "xmark.circle.fill")
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func chipView(facet: ExplorerCoordinator.Facet, value: String) -> some View {
        Button {
            coordinator.toggle(facet, value)
        } label: {
            HStack(spacing: 4) {
                Text(facet.rawValue.capitalized).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.caption.monospaced())
                Image(systemName: "xmark.circle.fill").font(.caption2)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 12).fill(.tint.opacity(0.18)))
        }
        .buttonStyle(.plain)
    }

    private var totalLabel: String {
        let total = filtered.compactMap { $0.duration }.reduce(0, +)
        return "\(filtered.count) events · \(DashFmt.duration(total))"
    }

    @ViewBuilder
    private var timelineChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Timeline").font(.headline)
            if filtered.isEmpty {
                Text("No events match these filters.").font(.caption).foregroundStyle(.secondary)
            } else {
                let bounds = coordinator.timeRange.bounds()
                Chart(filtered) { e in
                    if let dur = e.duration, dur > 0 {
                        BarMark(
                            xStart: .value("Start", e.timestamp),
                            xEnd:   .value("End",   e.timestamp.addingTimeInterval(dur)),
                            y:      .value("Day",   "Today")
                        )
                        .foregroundStyle(by: .value("Category", e.category ?? "Uncategorized"))
                    }
                }
                .chartXScale(domain: bounds.start...bounds.end)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month().day().hour())
                    }
                }
                .chartYAxis(.hidden)
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 70)
            }
        }
    }

    @ViewBuilder
    private func facetList(_ facet: ExplorerCoordinator.Facet) -> some View {
        let rollups = rollup(for: facet)
        VStack(alignment: .leading, spacing: 6) {
            Text(facet.rawValue.capitalized).font(.headline)
            if rollups.isEmpty {
                Text("—").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(rollups.prefix(8), id: \.value) { row in
                    let active = coordinator.filters[facet]?.contains(row.value) == true
                    Button {
                        coordinator.toggle(facet, row.value)
                    } label: {
                        HStack {
                            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                .font(.caption2)
                                .foregroundStyle(active ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            Text(row.value).font(.callout).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(DashFmt.duration(row.seconds))
                                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rollup(for facet: ExplorerCoordinator.Facet)
        -> [(value: String, seconds: Double)] {
        var totals: [String: Double] = [:]
        for e in filtered {
            guard let dur = e.duration, dur > 0 else { continue }
            let key: String? = {
                switch facet {
                case .category: return e.category ?? "Uncategorized"
                case .project:  return e.project
                case .platform: return e.platform
                case .language: return e.language
                }
            }()
            if let k = key, !k.isEmpty { totals[k, default: 0] += dur }
        }
        return totals.map { (value: $0.key, seconds: $0.value) }
            .sorted { $0.seconds > $1.seconds }
    }

    @ViewBuilder
    private var eventsTable: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Events").font(.headline)
                Spacer()
                Text("\(filtered.count) shown").font(.caption2).foregroundStyle(.secondary)
            }
            Table(filtered.prefix(150).map { $0 }) {
                TableColumn("Time") { e in
                    Text(e.timestamp, format: .dateTime.day().month().hour().minute())
                        .font(.caption.monospacedDigit())
                }
                .width(min: 110, ideal: 130)
                TableColumn("App")     { e in Text(e.appName).font(.caption) }.width(min: 80, ideal: 120)
                TableColumn("Project") { e in
                    Text(e.project ?? "—")
                        .font(.caption)
                        .foregroundStyle(e.project == nil ? .secondary : .primary)
                }.width(min: 100, ideal: 140)
                TableColumn("Platform") { e in
                    Text(e.platform ?? "—").font(.caption)
                }.width(min: 80, ideal: 100)
                TableColumn("Language") { e in
                    Text(e.language ?? "—").font(.caption)
                }.width(min: 70, ideal: 90)
                TableColumn("Category") { e in
                    Text(e.category ?? "Uncategorized")
                        .font(.caption2)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
                }.width(min: 90, ideal: 110)
                TableColumn("Duration") { e in
                    Text(DashFmt.duration(e.duration ?? 0))
                        .font(.caption.monospacedDigit())
                }.width(min: 60, ideal: 80)
            }
            .frame(height: 320)
        }
    }

    private func reload() async {
        let bounds = coordinator.timeRange.bounds()
        let pool = DatabaseManager.shared.dbPool
        do {
            let rows: [FocusEvent] = try await Task.detached {
                try pool.read { db in
                    try FocusEvent.fetchAll(
                        db,
                        sql: """
                            SELECT * FROM focusEvent
                            WHERE timestamp >= ? AND timestamp < ?
                            ORDER BY timestamp DESC
                            """,
                        arguments: [bounds.start, bounds.end]
                    )
                }
            }.value
            allEvents = rows
            applyFilters()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func applyFilters() {
        filtered = allEvents.filter { event in
            for facet in ExplorerCoordinator.Facet.allCases {
                let chips = coordinator.filters[facet] ?? []
                if chips.isEmpty { continue }
                let eventValue: String? = {
                    switch facet {
                    case .category: return event.category ?? "Uncategorized"
                    case .project:  return event.project
                    case .platform: return event.platform
                    case .language: return event.language
                    }
                }()
                guard let v = eventValue, chips.contains(v) else { return false }
            }
            return true
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "workflow-\(Int(Date().timeIntervalSince1970)).csv"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do { try CSVExporter.write(filtered, to: url) }
            catch { loadError = error.localizedDescription }
        }
    }
}

// MARK: - Today pane

struct TodayPane: View {
    @EnvironmentObject private var engine: TelemetryEngine

    @State private var categories: [CategorySlice] = []
    @State private var timeline: [TimelineEvent] = []
    @State private var projects: [ProjectUsage] = []
    @State private var platforms: [PlatformUsage] = []
    @State private var languages: [LanguageUsage] = []
    @State private var topApps: [AppUsage] = []
    @State private var lastError: String?

    private let dayStart = DashboardQuery.startOfToday()
    private var dayEnd: Date { dayStart.addingTimeInterval(24 * 3600) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                Divider()
                stackedBar
                timelineChart
                HStack(alignment: .top, spacing: 20) {
                    projectsList
                    platformsList
                }
                HStack(alignment: .top, spacing: 20) {
                    languagesList
                    topAppsList
                }
                if let lastError {
                    Text(lastError).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .navigationTitle("Today")
        .toolbar {
            ToolbarItem {
                Button { Task { await refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .onAppear { Task { await refresh() } }
        .onChange(of: engine.currentTelemetry) { _ in Task { await refresh() } }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Currently Active")
                    .font(.caption.smallCaps())
                    .foregroundStyle(.secondary)
                if let t = engine.currentTelemetry {
                    Text(t.appName).font(.title3.bold())
                    if let title = t.windowTitle, !title.isEmpty {
                        Text(title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let url = t.browserURL {
                        Text(url).font(.caption.monospaced()).foregroundStyle(.blue)
                    }
                } else {
                    Text("Idle").font(.title3.bold()).foregroundStyle(.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text("Today")
                    .font(.caption.smallCaps())
                    .foregroundStyle(.secondary)
                Text(DashFmt.duration(categories.reduce(0) { $0 + $1.seconds }))
                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
            }
        }
    }

    @ViewBuilder
    private var stackedBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Categories").font(.headline)
            if categories.isEmpty {
                placeholder("No activity yet today.")
            } else {
                Chart(categories) { slice in
                    BarMark(
                        x: .value("Seconds", slice.seconds),
                        y: .value("Day", "Today")
                    )
                    .foregroundStyle(by: .value("Category", slice.category))
                    .annotation(position: .overlay) {
                        if slice.seconds > 60 {
                            Text(DashFmt.duration(slice.seconds))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white)
                        }
                    }
                }
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 80)
            }
        }
    }

    @ViewBuilder
    private var timelineChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Timeline").font(.headline)
                Spacer()
                Text("\(timeline.count) events")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if timeline.isEmpty {
                placeholder("No timeline data yet.")
            } else {
                Chart(timeline) { event in
                    BarMark(
                        xStart: .value("Start", event.start),
                        xEnd:   .value("End",   event.end),
                        y:      .value("Today", "Today")
                    )
                    .foregroundStyle(by: .value("Category", event.category))
                }
                .chartXScale(domain: dayStart...dayEnd)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 2)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .chartYAxis(.hidden)
                .chartLegend(.hidden)
                .frame(height: 60)
            }
        }
    }

    @ViewBuilder private var projectsList:  some View { rollupList(title: "Top projects",  rows: projects.map  { (icon: "folder.fill",  primary: $0.project,  meta: $0.category, seconds: $0.seconds) }) }
    @ViewBuilder private var platformsList: some View { rollupList(title: "Top platforms", rows: platforms.map { (icon: "desktopcomputer", primary: $0.platform, meta: $0.category, seconds: $0.seconds) }) }
    @ViewBuilder private var languagesList: some View { rollupList(title: "Top languages", rows: languages.map { (icon: "chevron.left.forwardslash.chevron.right", primary: $0.language, meta: "", seconds: $0.seconds) }) }
    @ViewBuilder private var topAppsList:   some View { rollupList(title: "Top apps & sites", rows: topApps.map { (icon: "app.fill", primary: $0.displayName, meta: $0.category, seconds: $0.seconds) }) }

    @ViewBuilder
    private func rollupList(title: String,
                            rows: [(icon: String, primary: String, meta: String, seconds: Double)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            if rows.isEmpty {
                placeholder("Nothing here yet.")
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        Image(systemName: row.icon)
                            .font(.caption2).foregroundStyle(.tint).frame(width: 14)
                        Text(row.primary)
                            .font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if !row.meta.isEmpty {
                            Text(row.meta).font(.caption2).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
                        }
                        Text(DashFmt.duration(row.seconds))
                            .font(.callout.monospacedDigit())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
    }

    private func refresh() async {
        let pool = DatabaseManager.shared.dbPool
        let start = dayStart
        let end = dayEnd
        do {
            let (c, t, p, pl, l, a): (
                [CategorySlice], [TimelineEvent],
                [ProjectUsage], [PlatformUsage], [LanguageUsage], [AppUsage]
            ) = try await Task.detached {
                let c = try DashboardQuery.categoryTotals(in: pool, dayStart: start)
                let t = try DashboardQuery.timelineEvents(in: pool, dayStart: start, dayEnd: end)
                let p = try DashboardQuery.topProjects(in: pool, dayStart: start, limit: 8)
                let pl = try DashboardQuery.topPlatforms(in: pool, dayStart: start, limit: 8)
                let l = try DashboardQuery.topLanguages(in: pool, dayStart: start, limit: 8)
                let a = try DashboardQuery.topApps(in: pool, dayStart: start, limit: 8)
                return (c, t, p, pl, l, a)
            }.value
            categories = c; timeline = t; projects = p; platforms = pl; languages = l; topApps = a
            lastError = nil
        } catch {
            lastError = "Today: \(error.localizedDescription)"
        }
    }
}

// MARK: - Week pane

struct WeekPane: View {
    @State private var daily: [DailyCategoryTotal] = []
    @State private var projects: [ProjectUsage] = []
    @State private var platforms: [PlatformUsage] = []
    @State private var languages: [LanguageUsage] = []
    @State private var lastError: String?

    private let weekStart = Calendar.current.date(
        byAdding: .day, value: -6,
        to: Calendar.current.startOfDay(for: Date())
    )!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Last 7 days").font(.title2.bold())
                weeklyChart
                HStack(alignment: .top, spacing: 20) {
                    topList(title: "Top projects",  rows: projects.map  { ($0.project,  $0.category, $0.seconds) })
                    topList(title: "Top platforms", rows: platforms.map { ($0.platform, $0.category, $0.seconds) })
                    topList(title: "Top languages", rows: languages.map { ($0.language, "",          $0.seconds) })
                }
                if let lastError {
                    Text(lastError).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .navigationTitle("This Week")
        .toolbar {
            ToolbarItem {
                Button { Task { await refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .onAppear { Task { await refresh() } }
    }

    @ViewBuilder
    private var weeklyChart: some View {
        if daily.isEmpty {
            Text("No activity recorded in the last 7 days.")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            Chart(daily) { row in
                BarMark(
                    x: .value("Day", row.day, unit: .day),
                    y: .value("Seconds", row.seconds)
                )
                .foregroundStyle(by: .value("Category", row.category))
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let s = v.as(Double.self) {
                            Text(DashFmt.duration(s))
                                .font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartLegend(position: .bottom, alignment: .leading)
            .frame(height: 260)
        }
    }

    @ViewBuilder
    private func topList(title: String,
                         rows: [(String, String, Double)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            if rows.isEmpty {
                Text("—").foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack {
                        Text(row.0).font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        if !row.1.isEmpty {
                            Text(row.1).font(.caption2).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
                        }
                        Text(DashFmt.duration(row.2))
                            .font(.callout.monospacedDigit())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() async {
        let pool = DatabaseManager.shared.dbPool
        do {
            let (d, p, pl, l): (
                [DailyCategoryTotal], [ProjectUsage], [PlatformUsage], [LanguageUsage]
            ) = try await Task.detached {
                let d = try DashboardQuery.dailyCategoryTotals(in: pool, days: 7)
                let p = try DashboardQuery.topProjects(in: pool, dayStart: weekStart, limit: 8)
                let pl = try DashboardQuery.topPlatforms(in: pool, dayStart: weekStart, limit: 8)
                let l = try DashboardQuery.topLanguages(in: pool, dayStart: weekStart, limit: 8)
                return (d, p, pl, l)
            }.value
            daily = d; projects = p; platforms = pl; languages = l
            lastError = nil
        } catch {
            lastError = "Week: \(error.localizedDescription)"
        }
    }
}

// MARK: - Events pane

struct EventsPane: View {
    @State private var events: [FocusEvent] = []
    @State private var filtered: [FocusEvent] = []
    @State private var categoryFilter: String = ""
    @State private var searchText: String = ""
    @State private var selectedID: FocusEvent.ID? = nil
    @State private var editingEvent: FocusEvent?
    @State private var lastError: String?

    private let availableCategories = ["", "Coding", "Communication", "Browsing", "Uncategorized"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            filterBar
            Divider()
            table
        }
        .navigationTitle("Events")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    openEditorForSelection()
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
                .disabled(selectedID == nil)

                Button { Task { await reload() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .searchable(text: $searchText, placement: .toolbar,
                    prompt: "Search app, window, project…")
        .sheet(item: $editingEvent) { event in
            EventEditorSheet(event: event, onSave: { Task { await reload() } })
        }
        .onAppear { Task { await reload() } }
        .onChange(of: searchText)     { _ in applyFilters() }
        .onChange(of: categoryFilter) { _ in applyFilters() }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Text("Category:").font(.caption).foregroundStyle(.secondary)
            Picker("", selection: $categoryFilter) {
                ForEach(availableCategories, id: \.self) { c in
                    Text(c.isEmpty ? "All" : c).tag(c)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 460)
            Spacer()
            Text("\(filtered.count) of \(events.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var table: some View {
        Table(filtered, selection: $selectedID) {
            TableColumn("Time") { event in
                Text(event.timestamp, format: .dateTime.day().month().hour().minute())
                    .font(.caption.monospacedDigit())
            }
            .width(min: 110, ideal: 130)

            TableColumn("App") { event in
                Text(event.appName).font(.caption).lineLimit(1)
            }
            .width(min: 90, ideal: 120)

            TableColumn("Window / URL") { event in
                VStack(alignment: .leading, spacing: 1) {
                    if let title = event.windowTitle, !title.isEmpty {
                        Text(title).font(.caption).lineLimit(1).truncationMode(.middle)
                    }
                    if let url = event.browserURL {
                        Text(url).font(.caption2.monospaced())
                            .foregroundStyle(.blue).lineLimit(1)
                    }
                }
            }

            TableColumn("Project") { event in
                Text(event.project ?? "—")
                    .font(.caption)
                    .foregroundStyle(event.project == nil ? .secondary : .primary)
            }
            .width(min: 100, ideal: 140)

            TableColumn("Platform") { event in
                Text(event.platform ?? "—")
                    .font(.caption)
                    .foregroundStyle(event.platform == nil ? .secondary : .primary)
            }
            .width(min: 90, ideal: 110)

            TableColumn("Lang") { event in
                Text(event.language ?? "—")
                    .font(.caption)
                    .foregroundStyle(event.language == nil ? .secondary : .primary)
            }
            .width(min: 70, ideal: 90)

            TableColumn("Category") { event in
                Text(event.category ?? "Uncategorized")
                    .font(.caption2)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(.quaternary))
            }
            .width(min: 90, ideal: 110)

            TableColumn("Duration") { event in
                Text(DashFmt.duration(event.duration ?? 0))
                    .font(.caption.monospacedDigit())
            }
            .width(min: 70, ideal: 80)
        }
        .contextMenu(forSelectionType: FocusEvent.ID.self) { ids in
            Button("Edit Tags…") {
                if let id = ids.first, let e = filtered.first(where: { $0.id == id }) {
                    editingEvent = e
                }
            }
        } primaryAction: { ids in
            // Double-click opens the editor too — most discoverable interaction.
            if let id = ids.first, let e = filtered.first(where: { $0.id == id }) {
                editingEvent = e
            }
        }
    }

    private func openEditorForSelection() {
        if let id = selectedID, let e = filtered.first(where: { $0.id == id }) {
            editingEvent = e
        }
    }

    private func reload() async {
        let pool = DatabaseManager.shared.dbPool
        let filter = categoryFilter.isEmpty ? nil : categoryFilter
        do {
            let rows = try await Task.detached {
                try DashboardQuery.recentEvents(in: pool, limit: 500, categoryFilter: filter)
            }.value
            events = rows
            applyFilters()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func applyFilters() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if query.isEmpty {
            filtered = events
        } else {
            filtered = events.filter { event in
                if event.appName.lowercased().contains(query) { return true }
                if let t = event.windowTitle?.lowercased(), t.contains(query) { return true }
                if let p = event.project?.lowercased(), p.contains(query) { return true }
                if let pl = event.platform?.lowercased(), pl.contains(query) { return true }
                if let l = event.language?.lowercased(), l.contains(query) { return true }
                if let u = event.browserURL?.lowercased(), u.contains(query) { return true }
                return false
            }
        }
    }
}

// MARK: - Rules pane

struct RulesPane: View {
    @EnvironmentObject private var store: RulesStore
    @State private var editing: RuleEditorContext?
    @State private var backfillResult: String?
    @State private var lastError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                explainer

                userRulesSection
                Divider()
                defaultRulesSection

                if let backfillResult {
                    Text(backfillResult)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                if let lastError {
                    Text(lastError).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .navigationTitle("Rules")
        .toolbar {
            ToolbarItemGroup {
                Button {
                    editing = .new
                } label: { Label("New rule", systemImage: "plus") }

                Button { store.reload() } label: {
                    Label("Reload", systemImage: "arrow.triangle.2.circlepath")
                }

                Button {
                    Task { await replayHistory() }
                } label: { Label("Replay history", systemImage: "clock.arrow.circlepath") }
                    .help("Re-tag every historical event using the current rules.")

                Button { revealRulesFile() } label: {
                    Label("Show rules.json", systemImage: "folder")
                }
            }
        }
        .sheet(item: $editing) { ctx in
            RuleEditorSheet(initial: ctx.rule, onSave: { rule in
                do {
                    switch ctx {
                    case .new:                  try store.addRule(rule)
                    case .editing(let index, _): try store.updateRule(at: index, with: rule)
                    }
                    lastError = nil
                } catch { lastError = error.localizedDescription }
            })
        }
    }

    private var explainer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Rules engine").font(.title2.bold())
            Text("Each rule matches incoming focus events on bundle id, app name, browser domain, URL regex, or window-title regex — and tags them with a category, project, platform, and language. Your rules are evaluated first and always win over the built-in defaults.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Captures from the regex are interpolated into `then.project`, `then.platform`, `then.language` as `$0`…`$9` (where `$0` is the full match).")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var userRulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Your rules").font(.headline)
                Spacer()
                Text("\(store.userRules.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if store.userRules.isEmpty {
                Text("You haven't added any custom rules yet. Click ＋ to add one — e.g. tag pull requests under a specific GitHub org as 'Code Review'.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(store.userRules.enumerated()), id: \.offset) { index, rule in
                    ruleCard(rule, isUser: true, index: index)
                }
            }
        }
    }

    private var defaultRulesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Built-in rules").font(.headline)
                Spacer()
                Text("\(store.defaultRules.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(store.defaultRules.enumerated()), id: \.offset) { _, rule in
                ruleCard(rule, isUser: false, index: -1)
            }
        }
    }

    @ViewBuilder
    private func ruleCard(_ rule: CategoryRule, isUser: Bool, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: isUser ? "person.crop.circle" : "gear")
                    .foregroundStyle(isUser ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                Text(rule.name ?? "Untitled rule").font(.headline)
                Spacer()
                if isUser {
                    Button {
                        editing = .editing(index: index, rule: rule)
                    } label: { Label("Edit", systemImage: "pencil") }
                        .buttonStyle(.borderless).controlSize(.small)
                    Button(role: .destructive) {
                        do { try store.removeRule(at: index) } catch {
                            lastError = error.localizedDescription
                        }
                    } label: { Label("Delete", systemImage: "trash") }
                        .buttonStyle(.borderless).controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                whenLine(rule.when)
                thenLine(rule.then)
            }
            .padding(.leading, 24)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(.quaternary.opacity(isUser ? 0.5 : 0.2)))
    }

    private func whenLine(_ w: CategoryRule.When) -> some View {
        var parts: [String] = []
        if let v = w.bundleId    { parts.append("bundleId = \(v)") }
        if let v = w.appName     { parts.append("appName = \(v)") }
        if let v = w.domain      { parts.append("domain = \(v)") }
        if let v = w.urlRegex    { parts.append("url ~ /\(v)/") }
        if let v = w.titleRegex  { parts.append("title ~ /\(v)/") }
        return Text(parts.isEmpty ? "when: anything" : "when: " + parts.joined(separator: ", "))
            .font(.caption.monospaced()).foregroundStyle(.secondary)
            .lineLimit(2).truncationMode(.tail)
    }

    private func thenLine(_ t: CategoryRule.Then) -> some View {
        var parts: [String] = []
        if let v = t.category { parts.append("category = \(v)") }
        if let v = t.project  { parts.append("project = \(v)") }
        if let v = t.platform { parts.append("platform = \(v)") }
        if let v = t.language { parts.append("language = \(v)") }
        return Text("then: " + parts.joined(separator: ", "))
            .font(.caption.monospaced()).foregroundStyle(.primary)
    }

    private func revealRulesFile() {
        if let url = try? RulesStore.rulesFileURL() {
            // Create the file if it doesn't exist so Finder can reveal it.
            if !FileManager.default.fileExists(atPath: url.path) {
                try? "[]".data(using: .utf8)?.write(to: url, options: .atomic)
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    private func replayHistory() async {
        let ruleSet = store.current
        do {
            let changed = try await Task.detached {
                try DatabaseManager.shared.replayRulesOverHistory(ruleSet)
            }.value
            backfillResult = "Re-tagged \(changed) historical events using the current rules."
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}

enum RuleEditorContext: Identifiable {
    case new
    case editing(index: Int, rule: CategoryRule)

    var id: String {
        switch self {
        case .new: return "new"
        case .editing(let i, _): return "edit-\(i)"
        }
    }

    var rule: CategoryRule? {
        if case .editing(_, let r) = self { return r }
        return nil
    }
}

// MARK: - Rule editor sheet

struct RuleEditorSheet: View {
    let initial: CategoryRule?
    let onSave: (CategoryRule) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var bundleId: String
    @State private var appName: String
    @State private var domain: String
    @State private var urlRegex: String
    @State private var titleRegex: String
    @State private var category: String
    @State private var project: String
    @State private var platform: String
    @State private var language: String

    @State private var previewBundle: String = ""
    @State private var previewApp: String = ""
    @State private var previewTitle: String = ""
    @State private var previewURL: String = ""
    @State private var previewBaseDomain: String = ""

    init(initial: CategoryRule?, onSave: @escaping (CategoryRule) -> Void) {
        self.initial = initial
        self.onSave = onSave
        _name        = State(initialValue: initial?.name ?? "")
        _bundleId    = State(initialValue: initial?.when.bundleId ?? "")
        _appName     = State(initialValue: initial?.when.appName ?? "")
        _domain      = State(initialValue: initial?.when.domain ?? "")
        _urlRegex    = State(initialValue: initial?.when.urlRegex ?? "")
        _titleRegex  = State(initialValue: initial?.when.titleRegex ?? "")
        _category    = State(initialValue: initial?.then.category ?? "")
        _project     = State(initialValue: initial?.then.project ?? "")
        _platform    = State(initialValue: initial?.then.platform ?? "")
        _language    = State(initialValue: initial?.then.language ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(initial == nil ? "New rule" : "Edit rule").font(.title3.bold())
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            Form {
                Section {
                    TextField("Name (optional)", text: $name)
                }
                Section("When (all populated fields must match)") {
                    TextField("Bundle id", text: $bundleId, prompt: Text("e.g. com.apple.dt.Xcode"))
                    TextField("App name (case-insensitive)", text: $appName, prompt: Text("e.g. Cursor"))
                    TextField("Domain (exact base)", text: $domain, prompt: Text("e.g. github.com"))
                    TextField("URL regex", text: $urlRegex, prompt: Text(#"e.g. github\.com/([^/]+)/([^/]+)"#))
                        .font(.body.monospaced())
                    TextField("Window-title regex", text: $titleRegex, prompt: Text(#"e.g. — (.+?) — Visual Studio Code"#))
                        .font(.body.monospaced())
                }
                Section("Then (set these tags when matched; $1, $2… reference captures)") {
                    TextField("Category", text: $category, prompt: Text("Coding"))
                    TextField("Project", text: $project, prompt: Text(#"$1/$2"#))
                    TextField("Platform", text: $platform, prompt: Text("Xcode"))
                    TextField("Language", text: $language, prompt: Text("Swift"))
                }
                Section("Preview (try the rule against fake telemetry)") {
                    TextField("bundleId", text: $previewBundle)
                    TextField("appName",  text: $previewApp)
                    TextField("title",    text: $previewTitle)
                    TextField("url",      text: $previewURL)
                    TextField("baseDomain (auto-derived from url if blank)", text: $previewBaseDomain)
                    previewOutcome
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(minWidth: 560, idealWidth: 600, minHeight: 600)
    }

    @ViewBuilder
    private var previewOutcome: some View {
        let baseDomain = previewBaseDomain.isEmpty
            ? URLNormalizer.baseDomain(from: previewURL)
            : previewBaseDomain
        let rule = build()
        if let outcome = rule.evaluate(
            bundleIdentifier: previewBundle,
            appName: previewApp,
            windowTitle: previewTitle.isEmpty ? nil : previewTitle,
            url: previewURL.isEmpty ? nil : previewURL,
            baseDomain: baseDomain
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Match", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("category = \(outcome.category ?? "—")").font(.caption.monospaced())
                Text("project  = \(outcome.project  ?? "—")").font(.caption.monospaced())
                Text("platform = \(outcome.platform ?? "—")").font(.caption.monospaced())
                Text("language = \(outcome.language ?? "—")").font(.caption.monospaced())
            }
        } else {
            Label("No match", systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }

    private func build() -> CategoryRule {
        CategoryRule(
            name: name.isEmpty ? nil : name,
            when: .init(
                bundleId:   bundleId.isEmpty   ? nil : bundleId,
                appName:    appName.isEmpty    ? nil : appName,
                domain:     domain.isEmpty     ? nil : domain,
                urlRegex:   urlRegex.isEmpty   ? nil : urlRegex,
                titleRegex: titleRegex.isEmpty ? nil : titleRegex
            ),
            then: .init(
                category: category.isEmpty ? nil : category,
                project:  project.isEmpty  ? nil : project,
                platform: platform.isEmpty ? nil : platform,
                language: language.isEmpty ? nil : language
            )
        )
    }

    private func save() {
        onSave(build())
        dismiss()
    }
}

// MARK: - Insights pane

struct InsightsPane: View {
    @State private var insights: Insights?
    @State private var heatmap: [HeatmapCell] = []
    @State private var lastError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let insights {
                    statsGrid(insights)
                }
                goalsSection
                Text("Heatmap (last 7 days)").font(.headline)
                heatmapChart
                if let lastError {
                    Text(lastError).font(.caption).foregroundStyle(.red)
                }
            }
            .padding(20)
        }
        .navigationTitle("Insights")
        .toolbar {
            ToolbarItem {
                Button { Task { await refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
            }
        }
        .onAppear { Task { await refresh() } }
    }

    @State private var goals: [GoalProgress] = []

    @ViewBuilder
    private var goalsSection: some View {
        if !goals.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Goals & streaks").font(.headline)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2),
                          spacing: 10) {
                    ForEach(goals) { g in
                        goalCard(g)
                    }
                }
            }
        }
    }

    private func goalCard(_ g: GoalProgress) -> some View {
        let progressColor: Color = {
            if g.metToday { return .green }
            return g.direction == .target ? .blue : .red
        }()
        let iconName = g.direction == .target ? "target" : "exclamationmark.shield"
        let iconColor: Color = g.metToday ? .green : .orange
        let labelText = "of \(String(format: "%.1f", g.targetHours))h " +
                        (g.direction == .target ? "target" : "cap")
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: iconName).foregroundStyle(iconColor)
                Text(g.category).font(.headline)
                Spacer()
                if g.streakDays > 0 {
                    Text("🔥 \(g.streakDays)d")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }
            ProgressView(value: g.percentToday.clamped(to: 0...1))
                .tint(progressColor)
            HStack {
                Text(DashFmt.duration(g.secondsToday))
                    .font(.caption.monospacedDigit())
                Text(labelText)
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary))
    }

    @ViewBuilder
    private func statsGrid(_ i: Insights) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3),
                  spacing: 14) {
            stat("Today",
                 value: DashFmt.duration(i.totalSecondsToday),
                 sub: i.topCategoryToday.map { "Top: \($0)" } ?? "—",
                 delta: DashFmt.deltaLabel(current: i.totalSecondsToday, baseline: i.totalSecondsYesterday),
                 deltaSuffix: "vs yesterday")

            stat("This Week",
                 value: DashFmt.duration(i.totalSecondsThisWeek),
                 sub: "across 7 days",
                 delta: DashFmt.deltaLabel(current: i.totalSecondsThisWeek, baseline: i.totalSecondsPreviousWeek),
                 deltaSuffix: "vs last week")

            stat("Top project",
                 value: i.mostUsedProject ?? "—",
                 sub: i.mostUsedProject != nil ? DashFmt.duration(i.mostUsedProjectSeconds) : "no project tags yet",
                 delta: nil)

            stat("Focus blocks",
                 value: "\(i.focusBlocksThisWeek)",
                 sub: "≥ 25 min uninterrupted, this week",
                 delta: nil)

            stat("Peak hour",
                 value: i.peakHourOfDay.map { String(format: "%02d:00", $0) } ?? "—",
                 sub: i.peakHourOfDay != nil ? DashFmt.duration(i.peakHourSeconds) + " this week" : "—",
                 delta: nil)

            stat("Most productive day",
                 value: i.mostProductiveDayThisWeek.map { DashFmt.shortDate($0) } ?? "—",
                 sub: i.mostProductiveDayThisWeek != nil ? DashFmt.duration(i.mostProductiveDaySeconds) : "—",
                 delta: nil)
        }
    }

    private func stat(_ title: String,
                      value: String,
                      sub: String,
                      delta: (text: String, color: Color)? = nil,
                      deltaSuffix: String = "") -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased()).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if let delta {
                    Text(delta.text).font(.caption2.monospacedDigit()).foregroundStyle(delta.color)
                }
            }
            Text(value).font(.system(.title2, design: .rounded).bold())
                .lineLimit(1).truncationMode(.tail)
            HStack(spacing: 4) {
                Text(sub).font(.caption2).foregroundStyle(.secondary)
                if let _ = delta, !deltaSuffix.isEmpty {
                    Text("• \(deltaSuffix)").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.quaternary))
    }

    @ViewBuilder
    private var heatmapChart: some View {
        if heatmap.isEmpty {
            Text("No data yet for the heatmap.").font(.caption).foregroundStyle(.secondary)
        } else {
            Chart(heatmap) { cell in
                RectangleMark(
                    x: .value("Hour", cell.hour),
                    y: .value("Weekday", Self.weekdayLabel(cell.weekday))
                )
                .foregroundStyle(by: .value("Seconds", cell.seconds))
            }
            .chartXScale(domain: 0...23)
            .chartXAxis {
                AxisMarks(values: stride(from: 0, to: 24, by: 3).map { Int($0) }) { v in
                    AxisGridLine()
                    AxisValueLabel {
                        if let h = v.as(Int.self) {
                            Text(String(format: "%02d", h)).font(.caption2.monospacedDigit())
                        }
                    }
                }
            }
            .chartForegroundStyleScale(range: Gradient(colors: [.blue.opacity(0.1), .blue]))
            .frame(height: 220)
        }
    }

    private static func weekdayLabel(_ w: Int) -> String {
        let symbols = Calendar.current.shortStandaloneWeekdaySymbols
        let idx = max(0, min(symbols.count - 1, w - 1))
        return symbols[idx]
    }

    private func refresh() async {
        let pool = DatabaseManager.shared.dbPool
        // Snapshot @MainActor settings up here so the detached task only
        // sees Sendable values.
        let codingHours = SettingsStore.shared.goalCodingHours
        let commHours = SettingsStore.shared.goalCommunicationHours
        let browsingMax = SettingsStore.shared.goalBrowsingHoursMax
        do {
            let (i, h, g): (Insights, [HeatmapCell], [GoalProgress]) = try await Task.detached {
                let i = try DashboardQuery.insights(in: pool)
                let h = try DashboardQuery.heatmap(in: pool, days: 7)
                var goals: [GoalProgress] = []
                if codingHours > 0 {
                    goals.append(try DashboardQuery.goalProgress(
                        in: pool, category: "Coding",
                        direction: .target, targetHours: codingHours))
                }
                if commHours > 0 {
                    goals.append(try DashboardQuery.goalProgress(
                        in: pool, category: "Communication",
                        direction: .target, targetHours: commHours))
                }
                if browsingMax > 0 {
                    goals.append(try DashboardQuery.goalProgress(
                        in: pool, category: "Browsing",
                        direction: .cap, targetHours: browsingMax))
                }
                return (i, h, goals)
            }.value
            insights = i; heatmap = h; goals = g
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

// MARK: - Event editor sheet

struct EventEditorSheet: View {
    let event: FocusEvent
    var onSave: () -> Void = {}

    @Environment(\.dismiss) private var dismiss

    @State private var category: String
    @State private var project: String
    @State private var platform: String
    @State private var language: String
    @State private var error: String?

    init(event: FocusEvent, onSave: @escaping () -> Void = {}) {
        self.event = event
        self.onSave = onSave
        _category = State(initialValue: event.category ?? "")
        _project  = State(initialValue: event.project  ?? "")
        _platform = State(initialValue: event.platform ?? "")
        _language = State(initialValue: event.language ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Edit event").font(.title3.bold())
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(event.appName).font(.title3.bold())
                if let title = event.windowTitle, !title.isEmpty {
                    Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                }
                if let url = event.browserURL {
                    Text(url).font(.caption2.monospaced()).foregroundStyle(.blue)
                }
                Text(event.timestamp, format: .dateTime.day().month().year().hour().minute().second())
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider()

            Form {
                Picker("Category", selection: $category) {
                    ForEach(["Coding", "Communication", "Browsing", "Uncategorized"], id: \.self) { c in
                        Text(c).tag(c)
                    }
                }
                TextField("Project", text: $project, prompt: Text("e.g. anurag5398/mcTracker"))
                TextField("Platform", text: $platform, prompt: Text("e.g. Xcode"))
                TextField("Language", text: $language, prompt: Text("e.g. Swift"))
            }
            .formStyle(.grouped)

            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func save() {
        guard let id = event.id else { dismiss(); return }
        do {
            try DatabaseManager.shared.updateEventTags(
                id: id,
                category: category.isEmpty ? nil : category,
                project: project.isEmpty ? nil : project,
                platform: platform.isEmpty ? nil : platform,
                language: language.isEmpty ? nil : language
            )
            onSave()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
