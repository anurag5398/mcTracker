import Combine
import Foundation

/// Cross-pane filter routing.
///
/// Any view (Today, Week, Insights) can publish a `drillDown(...)` call;
/// the Explorer pane observes and pre-applies the filter, and the sidebar
/// snaps to `.explorer`.
///
/// This is what powers "click any project / platform / language /
/// category anywhere → see the matching events filtered down".
@MainActor
public final class ExplorerCoordinator: ObservableObject {
    public static let shared = ExplorerCoordinator()

    public enum Facet: String, Codable, Hashable, CaseIterable, Identifiable {
        case category, project, platform, language
        public var id: String { rawValue }
    }

    /// Active filter chips. Multiple values per facet behave as OR within
    /// the facet, AND across facets.
    @Published public var filters: [Facet: Set<String>] = [:]
    @Published public var timeRange: TimeRange = .today
    @Published public var pendingSidebarSwitch: Bool = false

    public func drillDown(_ facet: Facet, _ value: String, timeRange: TimeRange? = nil) {
        var set = filters[facet] ?? []
        set.insert(value)
        filters[facet] = set
        if let timeRange { self.timeRange = timeRange }
        pendingSidebarSwitch = true
    }

    public func toggle(_ facet: Facet, _ value: String) {
        var set = filters[facet] ?? []
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
        filters[facet] = set
    }

    public func clearAll() {
        filters = [:]
    }

    public func consumeSidebarSwitch() -> Bool {
        let v = pendingSidebarSwitch
        pendingSidebarSwitch = false
        return v
    }

    public var isEmpty: Bool { filters.values.allSatisfy { $0.isEmpty } }

    /// All chips flattened for the "Active filters" pill bar.
    public var allActive: [(facet: Facet, value: String)] {
        var rows: [(Facet, String)] = []
        for facet in Facet.allCases {
            for v in (filters[facet] ?? []).sorted() { rows.append((facet, v)) }
        }
        return rows
    }
}

/// Time window for Explorer (and shared with other panes).
public enum TimeRange: String, CaseIterable, Identifiable {
    case today
    case yesterday
    case last7
    case last30
    case thisMonth

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .today:     return "Today"
        case .yesterday: return "Yesterday"
        case .last7:     return "Last 7 days"
        case .last30:    return "Last 30 days"
        case .thisMonth: return "This month"
        }
    }

    public func bounds(now: Date = Date(), calendar: Calendar = .current) -> (start: Date, end: Date) {
        let startOfToday = calendar.startOfDay(for: now)
        switch self {
        case .today:
            return (startOfToday, startOfToday.addingTimeInterval(86400))
        case .yesterday:
            let y = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
            return (y, startOfToday)
        case .last7:
            let s = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
            return (s, startOfToday.addingTimeInterval(86400))
        case .last30:
            let s = calendar.date(byAdding: .day, value: -29, to: startOfToday) ?? startOfToday
            return (s, startOfToday.addingTimeInterval(86400))
        case .thisMonth:
            let comps = calendar.dateComponents([.year, .month], from: now)
            let s = calendar.date(from: comps) ?? startOfToday
            return (s, startOfToday.addingTimeInterval(86400))
        }
    }
}
