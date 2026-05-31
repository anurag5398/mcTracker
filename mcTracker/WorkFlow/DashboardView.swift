import Charts
import SwiftUI

/// The popover dashboard shown inside the MenuBarExtra once Accessibility
/// access has been granted. Re-queries SQLite on appear and whenever the
/// telemetry engine reports a new focus change (event-driven, no polling).
struct DashboardView: View {
    @EnvironmentObject private var engine: TelemetryEngine

    @State private var categories: [CategorySlice] = []
    @State private var timeline: [TimelineEvent] = []
    @State private var projects: [ProjectUsage] = []
    @State private var topApps: [AppUsage] = []
    @State private var loadError: String?

    private let dayStart = DashboardQuery.startOfToday()
    private var dayEnd: Date { dayStart.addingTimeInterval(24 * 3600) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            currentlyFocusedHeader
            Divider()
            chartSection
            Divider()
            timelineSection
            Divider()
            projectsSection
            Divider()
            topAppsSection
        }
        .onAppear {
            Task { await refresh() }
        }
        .onChange(of: engine.currentTelemetry) { _ in
            Task { await refresh() }
        }
    }

    // MARK: - Sections

    private var currentlyFocusedHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Currently Active")
                .font(.caption.smallCaps())
                .foregroundStyle(.secondary)
            if let t = engine.currentTelemetry {
                Text(t.appName)
                    .font(.headline)
                if let title = t.windowTitle, !title.isEmpty {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let url = t.browserURL {
                    Text(url)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.blue)
                        .lineLimit(1)
                }
            } else {
                Text("Idle")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Today")
                    .font(.subheadline.bold())
                Spacer()
                Text(totalLabel)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if categories.isEmpty {
                Text("No tracked activity yet today.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                Chart(categories) { slice in
                    BarMark(
                        x: .value("Seconds", slice.seconds),
                        y: .value("Day", "Today")
                    )
                    .foregroundStyle(by: .value("Category", slice.category))
                }
                .chartLegend(position: .bottom, alignment: .leading, spacing: 4)
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 70)
            }
        }
    }

    @ViewBuilder
    private var timelineSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Timeline")
                    .font(.subheadline.bold())
                Spacer()
                Text("\(timeline.count) events")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if timeline.isEmpty {
                Text("No timeline data yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                Chart(timeline) { event in
                    BarMark(
                        xStart: .value("Start", event.start),
                        xEnd:   .value("End",   event.end),
                        y:      .value("Day",   "Today")
                    )
                    .foregroundStyle(by: .value("Category", event.category))
                }
                .chartLegend(.hidden) // shared with the stacked-bar chart above
                .chartXScale(domain: dayStart...dayEnd)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour())
                    }
                }
                .chartYAxis(.hidden)
                .frame(height: 36)
            }
        }
    }

    @ViewBuilder
    private var projectsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Top projects")
                .font(.subheadline.bold())

            if projects.isEmpty {
                Text("No project context recognised yet today. Browse a GitHub repo, open Xcode, or work in VSCode/Cursor to populate this.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(projects) { p in
                    HStack(spacing: 8) {
                        Image(systemName: "folder.fill")
                            .font(.caption2)
                            .foregroundStyle(.tint)
                        Text(p.project)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(p.category)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(.quaternary)
                            )
                        Text(Self.formatDuration(p.seconds))
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var topAppsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Top apps & sites")
                .font(.subheadline.bold())

            if topApps.isEmpty {
                Text("Nothing yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(topApps) { row in
                    HStack(spacing: 8) {
                        Text(row.displayName)
                            .font(.caption)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Text(row.category)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(.quaternary)
                            )
                        Text(Self.formatDuration(row.seconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.primary)
                    }
                }
            }

            if let err = loadError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
            }
        }
    }

    // MARK: - Helpers

    private var totalLabel: String {
        let total = categories.reduce(0) { $0 + $1.seconds }
        return Self.formatDuration(total)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        let h = s / 3600
        let m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m" }
        return "\(s)s"
    }

    // MARK: - Data loading

    private func refresh() async {
        let pool = DatabaseManager.shared.dbPool
        let start = dayStart
        let end = dayEnd

        let result: Result<([CategorySlice], [TimelineEvent], [ProjectUsage], [AppUsage]), Error> = await Task.detached {
            do {
                let cats = try DashboardQuery.categoryTotals(in: pool, dayStart: start)
                let line = try DashboardQuery.timelineEvents(in: pool, dayStart: start, dayEnd: end)
                let projs = try DashboardQuery.topProjects(in: pool, dayStart: start, limit: 5)
                let apps = try DashboardQuery.topApps(in: pool, dayStart: start, limit: 6)
                return .success((cats, line, projs, apps))
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let (cats, line, projs, apps)):
            self.categories = cats
            self.timeline = line
            self.projects = projs
            self.topApps = apps
            self.loadError = nil
        case .failure(let error):
            self.loadError = "Dashboard load failed: \(error.localizedDescription)"
        }
    }
}
