import Foundation

/// One row of the dashboard's stacked-bar chart: total seconds spent in
/// `category` since the day's start.
struct CategorySlice: Identifiable, Equatable, Hashable {
    let category: String
    let seconds: Double
    var id: String { category }
}

/// One row of the dashboard's "top apps / domains" list.
///
/// `key` is the aggregation key actually used in SQL — the browser domain
/// when present, otherwise the app's bundle identifier — so that time
/// spent on `github.com` is summed across Safari, Chrome, Arc, etc.
struct AppUsage: Identifiable, Equatable, Hashable {
    let key: String
    let displayName: String
    let category: String
    let seconds: Double
    var id: String { key }
}

/// One bar in the dashboard's chronological timeline view — a single
/// finalized focus interval `[start, end)`.
struct TimelineEvent: Identifiable, Equatable, Hashable {
    let id: Int64
    let appName: String
    let category: String
    let start: Date
    let end: Date
}

/// One row of the dashboard's "Top projects" list — time spent in a
/// specific project / context, summed across all apps that surfaced that
/// project (e.g., `anurag5398/mcTracker` accumulates time from both
/// Xcode and the GitHub web UI in Chrome).
struct ProjectUsage: Identifiable, Equatable, Hashable {
    let project: String
    let category: String
    let seconds: Double
    var id: String { project }
}

/// One row of the dashboard's "Top platforms" list — IDE / browser / tool
/// rollup (e.g., 3h on Xcode, 1h on IntelliJ IDEA, 30m on iTerm2).
struct PlatformUsage: Identifiable, Equatable, Hashable {
    let platform: String
    let category: String
    let seconds: Double
    var id: String { platform }
}

/// One row of the dashboard's "Top languages" list (Swift, Kotlin, …).
struct LanguageUsage: Identifiable, Equatable, Hashable {
    let language: String
    let seconds: Double
    var id: String { language }
}

/// Time-bucketed totals by day, used by the Week tab's stacked-bar chart.
/// Each (day, category) cell is one bar segment.
struct DailyCategoryTotal: Identifiable, Equatable, Hashable {
    let day: Date
    let category: String
    let seconds: Double
    var id: String { "\(day.timeIntervalSince1970)/\(category)" }
}

/// Hour-of-day × day-of-week heatmap cell. `weekday` follows `Calendar`
/// conventions (1 = Sunday … 7 = Saturday).
struct HeatmapCell: Identifiable, Equatable, Hashable {
    let weekday: Int
    let hour: Int
    let seconds: Double
    var id: String { "\(weekday)/\(hour)" }
}

/// Computed dashboard insights — quick-glance facts for the Insights pane.
struct Insights: Equatable {
    let totalSecondsToday: Double
    let totalSecondsThisWeek: Double
    let mostUsedProject: String?
    let mostUsedProjectSeconds: Double
    let topCategoryToday: String?
    let topCategoryTodaySeconds: Double
    let peakHourOfDay: Int?              // 0..23
    let peakHourSeconds: Double
    let mostProductiveDayThisWeek: Date?
    let mostProductiveDaySeconds: Double
    let codingVsBrowsingRatioThisWeek: Double?  // coding / browsing
    /// Number of contiguous focus stretches ≥ 25 min on the same project
    /// in the last 7 days.
    let focusBlocksThisWeek: Int
    /// Total seconds tracked yesterday (for "vs yesterday" deltas).
    let totalSecondsYesterday: Double
    /// Total seconds in the previous 7-day window (8..14 days ago) for
    /// week-over-week comparisons.
    let totalSecondsPreviousWeek: Double
}

/// Progress against a category-level daily goal.
///
/// `direction = .target` means we WANT to hit `targetHours` (Coding,
/// Communication). `direction = .cap` means we want to STAY UNDER
/// `targetHours` (Browsing). `streakDays` is the consecutive run of days
/// ending yesterday (today is not finished yet) where the rule held.
struct GoalProgress: Identifiable, Equatable, Hashable {
    enum Direction: String, Codable { case target, cap }
    let category: String
    let direction: Direction
    let targetHours: Double
    let secondsToday: Double
    let streakDays: Int
    var id: String { category }

    var percentToday: Double {
        guard targetHours > 0 else { return 0 }
        let goalSeconds = targetHours * 3600
        return min(1.5, secondsToday / goalSeconds)   // allow over-100% for "exceeded" badge
    }
    var metToday: Bool {
        let goalSeconds = targetHours * 3600
        switch direction {
        case .target: return secondsToday >= goalSeconds
        case .cap:    return secondsToday <= goalSeconds
        }
    }
}
