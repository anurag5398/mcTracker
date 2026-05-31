import Foundation
import GRDB

/// Read-only aggregation queries that power the dashboard.
///
/// Only events whose `duration` is non-nil are summed — the currently-focused
/// event (whose duration the `FocusTracker` will write when focus next
/// shifts) and any session-crash orphans are intentionally excluded so the
/// totals are bounded and defensible.
enum DashboardQuery {
    /// Calendar-aware "start of today" for the current locale/time zone.
    static func startOfToday(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: now)
    }

    /// Total seconds spent per category since `dayStart`, sorted descending.
    static func categoryTotals(in pool: DatabasePool, dayStart: Date) throws -> [CategorySlice] {
        try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT IFNULL(category, 'Uncategorized') AS category,
                       SUM(duration)                     AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                GROUP BY category
                ORDER BY total DESC
                """,
                arguments: [dayStart]
            )
            return rows.map { row in
                CategorySlice(
                    category: row["category"] as String,
                    seconds: row["total"] as Double
                )
            }
        }
    }

    /// Every finalized focus event inside `[dayStart, dayEnd)` in chronological
    /// order, materialized as `[start, end)` intervals ready to feed a
    /// Gantt-style timeline chart.
    static func timelineEvents(in pool: DatabasePool,
                               dayStart: Date,
                               dayEnd: Date? = nil) throws -> [TimelineEvent] {
        let upperBound = dayEnd ?? dayStart.addingTimeInterval(24 * 3600)
        return try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT id, timestamp, appName, category, duration
                FROM focusEvent
                WHERE timestamp >= ?
                  AND timestamp <  ?
                  AND duration IS NOT NULL
                  AND duration > 0
                ORDER BY timestamp ASC
                """,
                arguments: [dayStart, upperBound]
            )
            return rows.map { row in
                let start: Date = row["timestamp"]
                let duration: Double = row["duration"]
                let cat = (row["category"] as String?) ?? "Uncategorized"
                return TimelineEvent(
                    id: row["id"],
                    appName: row["appName"],
                    category: cat,
                    start: start,
                    end: start.addingTimeInterval(duration)
                )
            }
        }
    }

    /// Top N projects since `dayStart`, sorted descending. Only events with
    /// a non-null, non-empty `project` are considered. Time is summed across
    /// every app that surfaced the project (so e.g. time on
    /// `anurag5398/mcTracker` rolls Xcode + GitHub.com together).
    static func topProjects(in pool: DatabasePool,
                            dayStart: Date,
                            limit: Int = 5) throws -> [ProjectUsage] {
        try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT project,
                       IFNULL(category, 'Uncategorized') AS category,
                       SUM(duration)                     AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                  AND project IS NOT NULL
                  AND project != ''
                GROUP BY project
                ORDER BY total DESC
                LIMIT ?
                """,
                arguments: [dayStart, limit]
            )
            return rows.map { row in
                ProjectUsage(
                    project: row["project"] as String,
                    category: row["category"] as String,
                    seconds: row["total"] as Double
                )
            }
        }
    }

    /// Top N platforms (IDE / browser / tool) since `dayStart`.
    static func topPlatforms(in pool: DatabasePool,
                             dayStart: Date,
                             limit: Int = 8) throws -> [PlatformUsage] {
        try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT platform,
                       IFNULL(category, 'Uncategorized') AS category,
                       SUM(duration)                     AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                  AND platform IS NOT NULL
                  AND platform != ''
                GROUP BY platform
                ORDER BY total DESC
                LIMIT ?
                """,
                arguments: [dayStart, limit]
            )
            return rows.map { row in
                PlatformUsage(
                    platform: row["platform"] as String,
                    category: row["category"] as String,
                    seconds: row["total"] as Double
                )
            }
        }
    }

    /// Top N programming languages since `dayStart`.
    static func topLanguages(in pool: DatabasePool,
                             dayStart: Date,
                             limit: Int = 8) throws -> [LanguageUsage] {
        try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT language, SUM(duration) AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                  AND language IS NOT NULL
                  AND language != ''
                GROUP BY language
                ORDER BY total DESC
                LIMIT ?
                """,
                arguments: [dayStart, limit]
            )
            return rows.map { row in
                LanguageUsage(
                    language: row["language"] as String,
                    seconds: row["total"] as Double
                )
            }
        }
    }

    /// Per-day per-category totals across the last `numberOfDays` calendar
    /// days, ending at the current day. Used by the Week tab's stacked-bar
    /// trend chart. Days with no activity are still represented as bucket
    /// `Date` entries so the chart's x-axis stays continuous.
    static func dailyCategoryTotals(in pool: DatabasePool,
                                    days: Int,
                                    now: Date = Date(),
                                    calendar: Calendar = .current) throws -> [DailyCategoryTotal] {
        let startOfToday = calendar.startOfDay(for: now)
        guard let rangeStart = calendar.date(byAdding: .day, value: -(days - 1), to: startOfToday) else {
            return []
        }
        return try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT timestamp,
                       IFNULL(category, 'Uncategorized') AS category,
                       duration
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                """,
                arguments: [rangeStart]
            )
            // Bucket in Swift to leverage Calendar / TZ correctness.
            var buckets: [String: DailyCategoryTotal] = [:]
            for row in rows {
                let ts: Date = row["timestamp"]
                let cat: String = row["category"]
                let dur: Double = row["duration"]
                let day = calendar.startOfDay(for: ts)
                let key = "\(day.timeIntervalSince1970)/\(cat)"
                if let existing = buckets[key] {
                    buckets[key] = DailyCategoryTotal(
                        day: existing.day,
                        category: existing.category,
                        seconds: existing.seconds + dur
                    )
                } else {
                    buckets[key] = DailyCategoryTotal(day: day, category: cat, seconds: dur)
                }
            }
            return buckets.values.sorted { lhs, rhs in
                if lhs.day != rhs.day { return lhs.day < rhs.day }
                return lhs.category < rhs.category
            }
        }
    }

    /// Hour-of-day × day-of-week heatmap totals across the last
    /// `numberOfDays` days. Used by the Insights pane.
    static func heatmap(in pool: DatabasePool,
                        days: Int,
                        now: Date = Date(),
                        calendar: Calendar = .current) throws -> [HeatmapCell] {
        let startOfToday = calendar.startOfDay(for: now)
        guard let rangeStart = calendar.date(byAdding: .day, value: -(days - 1), to: startOfToday) else {
            return []
        }
        return try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT timestamp, duration
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                """,
                arguments: [rangeStart]
            )
            var buckets: [String: HeatmapCell] = [:]
            for row in rows {
                let ts: Date = row["timestamp"]
                let dur: Double = row["duration"]
                let comps = calendar.dateComponents([.weekday, .hour], from: ts)
                guard let wd = comps.weekday, let hr = comps.hour else { continue }
                let key = "\(wd)/\(hr)"
                if let existing = buckets[key] {
                    buckets[key] = HeatmapCell(weekday: wd, hour: hr,
                                               seconds: existing.seconds + dur)
                } else {
                    buckets[key] = HeatmapCell(weekday: wd, hour: hr, seconds: dur)
                }
            }
            return buckets.values.sorted { lhs, rhs in
                if lhs.weekday != rhs.weekday { return lhs.weekday < rhs.weekday }
                return lhs.hour < rhs.hour
            }
        }
    }

    /// Most recent N events, optionally filtered. Used by the Events tab.
    static func recentEvents(in pool: DatabasePool,
                             limit: Int = 200,
                             categoryFilter: String? = nil) throws -> [FocusEvent] {
        try pool.read { db in
            var sql = """
                SELECT * FROM focusEvent
                WHERE duration IS NOT NULL
                """
            var args: [DatabaseValueConvertible] = []
            if let cat = categoryFilter, !cat.isEmpty {
                sql += " AND IFNULL(category, 'Uncategorized') = ?"
                args.append(cat)
            }
            sql += " ORDER BY timestamp DESC LIMIT ?"
            args.append(limit)
            return try FocusEvent.fetchAll(db, sql: sql, arguments: StatementArguments(args))
        }
    }

    /// Computed Insights — fast roll-ups for the Insights pane.
    static func insights(in pool: DatabasePool,
                         now: Date = Date(),
                         calendar: Calendar = .current) throws -> Insights {
        let startOfToday = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday

        let todayCats = try categoryTotals(in: pool, dayStart: startOfToday)
        let weekDaily = try dailyCategoryTotals(in: pool, days: 7, now: now, calendar: calendar)
        let weekProjects = try topProjects(in: pool, dayStart: weekStart, limit: 1)

        let totalToday = todayCats.reduce(0.0) { $0 + $1.seconds }
        let totalWeek = weekDaily.reduce(0.0) { $0 + $1.seconds }
        let topToday = todayCats.first
        let topProject = weekProjects.first

        // Peak hour
        let heat = try heatmap(in: pool, days: 7, now: now, calendar: calendar)
        var hourTotals: [Int: Double] = [:]
        for cell in heat {
            hourTotals[cell.hour, default: 0] += cell.seconds
        }
        let peakHourEntry = hourTotals.max(by: { $0.value < $1.value })

        // Most productive day this week
        var dayTotals: [Date: Double] = [:]
        for row in weekDaily {
            dayTotals[row.day, default: 0] += row.seconds
        }
        let topDayEntry = dayTotals.max(by: { $0.value < $1.value })

        // Coding vs Browsing ratio this week
        let codingSecs = weekDaily.filter { $0.category == "Coding" }.reduce(0.0) { $0 + $1.seconds }
        let browsingSecs = weekDaily.filter { $0.category == "Browsing" }.reduce(0.0) { $0 + $1.seconds }
        let ratio: Double? = browsingSecs > 0 ? (codingSecs / browsingSecs) : nil

        // Yesterday total
        let yesterdayStart = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        let yesterdayCats = try pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT SUM(duration) AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND timestamp <  ?
                  AND duration IS NOT NULL
                  AND duration > 0
                """,
                arguments: [yesterdayStart, startOfToday]
            )
        }
        let totalYesterday = (yesterdayCats.first?["total"] as Double?) ?? 0

        // Previous 7-day window (days 8..14 ago)
        let prevWeekStart = calendar.date(byAdding: .day, value: -13, to: startOfToday) ?? startOfToday
        let prevWeekRows = try pool.read { db in
            try Row.fetchAll(db, sql: """
                SELECT SUM(duration) AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND timestamp <  ?
                  AND duration IS NOT NULL
                  AND duration > 0
                """,
                arguments: [prevWeekStart, weekStart]
            )
        }
        let totalPrevWeek = (prevWeekRows.first?["total"] as Double?) ?? 0

        // Focus blocks — contiguous runs of ≥25min on the same project this week
        let focusBlocks = try countFocusBlocks(
            in: pool,
            dayStart: weekStart,
            minimumSeconds: 25 * 60
        )

        return Insights(
            totalSecondsToday: totalToday,
            totalSecondsThisWeek: totalWeek,
            mostUsedProject: topProject?.project,
            mostUsedProjectSeconds: topProject?.seconds ?? 0,
            topCategoryToday: topToday?.category,
            topCategoryTodaySeconds: topToday?.seconds ?? 0,
            peakHourOfDay: peakHourEntry?.key,
            peakHourSeconds: peakHourEntry?.value ?? 0,
            mostProductiveDayThisWeek: topDayEntry?.key,
            mostProductiveDaySeconds: topDayEntry?.value ?? 0,
            codingVsBrowsingRatioThisWeek: ratio,
            focusBlocksThisWeek: focusBlocks,
            totalSecondsYesterday: totalYesterday,
            totalSecondsPreviousWeek: totalPrevWeek
        )
    }

    /// Computes goal progress for a single category. Streak is the number
    /// of *complete* prior days that met the goal (today is excluded since
    /// it's still in progress).
    static func goalProgress(in pool: DatabasePool,
                             category: String,
                             direction: GoalProgress.Direction,
                             targetHours: Double,
                             now: Date = Date(),
                             calendar: Calendar = .current) throws -> GoalProgress {
        let startOfToday = calendar.startOfDay(for: now)
        // Today's seconds for this category
        let todaySeconds = try pool.read { db -> Double in
            try Double.fetchOne(db, sql: """
                SELECT IFNULL(SUM(duration), 0)
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                  AND IFNULL(category, 'Uncategorized') = ?
                """,
                arguments: [startOfToday, category]
            ) ?? 0
        }

        // Streak: walk back from yesterday until a day fails the goal.
        let goalSeconds = targetHours * 3600
        var streak = 0
        var cursor = calendar.date(byAdding: .day, value: -1, to: startOfToday) ?? startOfToday
        for _ in 0..<365 { // cap to a year for safety
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: cursor) ?? cursor
            let sec = try pool.read { db in
                try Double.fetchOne(db, sql: """
                    SELECT IFNULL(SUM(duration), 0)
                    FROM focusEvent
                    WHERE timestamp >= ?
                      AND timestamp <  ?
                      AND duration IS NOT NULL
                      AND duration > 0
                      AND IFNULL(category, 'Uncategorized') = ?
                    """,
                    arguments: [cursor, dayEnd, category]
                ) ?? 0
            }
            let met: Bool = (direction == .target) ? (sec >= goalSeconds) : (sec <= goalSeconds)
            if met {
                streak += 1
                cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
            } else {
                break
            }
        }

        return GoalProgress(
            category: category,
            direction: direction,
            targetHours: targetHours,
            secondsToday: todaySeconds,
            streakDays: streak
        )
    }

    /// Counts contiguous sequences of events whose `project` (or, if null,
    /// `appName`) repeats with no foreign event between them, where the
    /// sum of `duration` in the run is at least `minimumSeconds`. Used as a
    /// proxy for "deep work" sessions.
    static func countFocusBlocks(in pool: DatabasePool,
                                 dayStart: Date,
                                 minimumSeconds: Double = 25 * 60) throws -> Int {
        try pool.read { db in
            let events = try Row.fetchAll(db, sql: """
                SELECT IFNULL(project, '__app:' || appName) AS context, duration
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                ORDER BY timestamp ASC
                """,
                arguments: [dayStart]
            )
            var blocks = 0
            var currentContext: String?
            var currentRunSeconds = 0.0
            for row in events {
                let ctx: String = row["context"]
                let dur: Double = row["duration"]
                if ctx == currentContext {
                    currentRunSeconds += dur
                } else {
                    if currentRunSeconds >= minimumSeconds { blocks += 1 }
                    currentContext = ctx
                    currentRunSeconds = dur
                }
            }
            if currentRunSeconds >= minimumSeconds { blocks += 1 }
            return blocks
        }
    }

    /// Top N most-used app/domain rollups since `dayStart`, sorted descending.
    /// Aggregation key prefers `browserURL` (already normalized to base
    /// domain by `URLNormalizer` at write-time) over `bundleIdentifier`, so
    /// time on `github.com` sums across all browsers used.
    static func topApps(in pool: DatabasePool,
                        dayStart: Date,
                        limit: Int = 10) throws -> [AppUsage] {
        try pool.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT
                    COALESCE(browserURL, bundleIdentifier) AS key,
                    COALESCE(browserURL, appName)          AS displayName,
                    IFNULL(category, 'Uncategorized')      AS category,
                    SUM(duration)                          AS total
                FROM focusEvent
                WHERE timestamp >= ?
                  AND duration IS NOT NULL
                  AND duration > 0
                GROUP BY key
                ORDER BY total DESC
                LIMIT ?
                """,
                arguments: [dayStart, limit]
            )
            return rows.map { row in
                AppUsage(
                    key: row["key"] as String,
                    displayName: row["displayName"] as String,
                    category: row["category"] as String,
                    seconds: row["total"] as Double
                )
            }
        }
    }
}
