import Foundation
import GRDB
@testable import WorkFlowCore

let runner = TestRunner()

// MARK: - Helpers

func makeTempDB() throws -> (DatabaseManager, URL) {
    let dir = FileManager.default.temporaryDirectory
        .appendingPathComponent("WorkFlowTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("test.sqlite")
    let mgr = try DatabaseManager(databaseURL: url)
    return (mgr, dir)
}

func cleanup(_ dir: URL) {
    try? FileManager.default.removeItem(at: dir)
}

struct TreeNode {
    let id: String
    let children: [TreeNode]
}

// MARK: - FocusEvent struct

runner.suite("FocusEvent struct") { t in
    let now = Date()
    let e = FocusEvent(
        id: nil,
        timestamp: now,
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "WorkFlow.xcodeproj",
        browserURL: nil,
        duration: nil,
        category: nil
    )
    t.isNil("id is nil before insert", e.id)
    t.equal("bundleIdentifier", e.bundleIdentifier, "com.apple.dt.Xcode")
    t.equal("appName", e.appName, "Xcode")
    t.equal("timestamp roundtrips", e.timestamp, now)
    t.equal("table name", FocusEvent.databaseTableName, "focusEvent")
}

// MARK: - DatabaseManager schema + persistence

runner.suite("DatabaseManager schema") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }

    let tableExists = try mgr.dbPool.read { db in try db.tableExists("focusEvent") }
    t.expect("focusEvent table exists", tableExists)

    let journalMode = try mgr.dbPool.read { db in
        try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? ""
    }
    t.equal("journal mode is WAL", journalMode.lowercased(), "wal")

    let synchronous = try mgr.dbPool.read { db in
        try Int.fetchOne(db, sql: "PRAGMA synchronous") ?? -1
    }
    t.equal("synchronous = NORMAL", synchronous, 1)

    let indexes = try mgr.dbPool.read { db in try db.indexes(on: "focusEvent") }
    t.expect("timestamp is indexed", indexes.contains { $0.columns.contains("timestamp") })
}

runner.suite("DatabaseManager persistence") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }

    var event = FocusEvent(
        id: nil,
        timestamp: Date(),
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "GitHub",
        browserURL: "github.com",
        duration: nil,
        category: nil
    )
    try mgr.dbPool.write { db in try event.insert(db) }
    t.notNil("id assigned after insert", event.id)

    let fetched = try mgr.dbPool.read { db in try FocusEvent.fetchAll(db) }
    t.equal("row count after one insert", fetched.count, 1)
    t.equal("fetched bundleIdentifier", fetched.first?.bundleIdentifier, "com.apple.Safari")
    t.equal("fetched browserURL", fetched.first?.browserURL, "github.com")

    if var stored = fetched.first {
        stored.duration = 12.5
        try mgr.dbPool.write { db in try stored.update(db) }
        let reloaded = try mgr.dbPool.read { db in try FocusEvent.fetchOne(db, key: stored.id) }
        t.equal("duration updated", reloaded?.duration, 12.5)
    }
}

// MARK: - AXTraversal

runner.suite("AXTraversal.findFirst") { t in
    let tree = TreeNode(id: "root", children: [
        TreeNode(id: "a", children: [
            TreeNode(id: "a1", children: []),
            TreeNode(id: "a2", children: [
                TreeNode(id: "a2a", children: []),
            ]),
        ]),
        TreeNode(id: "b", children: []),
    ])

    // Root match.
    let rootHit = AXTraversal.findFirst(
        root: tree, maxDepth: 0,
        children: { $0.children },
        value: { $0.id == "root" ? $0.id : nil }
    )
    t.equal("finds value at root with depth 0", rootHit, "root")

    // Depth-0 cannot reach children.
    let noHit = AXTraversal.findFirst(
        root: tree, maxDepth: 0,
        children: { $0.children },
        value: { $0.id == "a" ? $0.id : nil }
    )
    t.isNil("depth 0 cannot reach children", noHit)

    // DFS order — first child first.
    let dfs = AXTraversal.findFirst(
        root: tree, maxDepth: 3,
        children: { $0.children },
        value: { ["a1", "b"].contains($0.id) ? $0.id : nil }
    )
    t.equal("DFS visits 'a1' before 'b'", dfs, "a1")

    // Depth limit prevents reaching grandchild.
    let reachable = AXTraversal.findFirst(
        root: tree, maxDepth: 2,
        children: { $0.children },
        value: { $0.id == "a2a" ? $0.id : nil }
    )
    t.isNil("depth limit excludes deeper grandchildren", reachable)

    let reachableAtThree = AXTraversal.findFirst(
        root: tree, maxDepth: 3,
        children: { $0.children },
        value: { $0.id == "a2a" ? $0.id : nil }
    )
    t.equal("depth 3 reaches grandchild a2a", reachableAtThree, "a2a")

    // No match anywhere.
    let none = AXTraversal.findFirst(
        root: tree, maxDepth: 100,
        children: { $0.children },
        value: { $0.id == "missing" ? $0.id : nil }
    )
    t.isNil("returns nil when no node matches", none)

    // Negative depth → nil immediately.
    let negative = AXTraversal.findFirst(
        root: tree, maxDepth: -1,
        children: { $0.children },
        value: { _ in "x" }
    )
    t.isNil("negative depth returns nil", negative)
}

// MARK: - AccessibilityExtractor (static config sanity)

runner.suite("AccessibilityExtractor browser set") { t in
    let set = AccessibilityExtractor.browserBundleIdentifiers
    t.expect("contains Safari", set.contains("com.apple.Safari"))
    t.expect("contains Chrome", set.contains("com.google.Chrome"))
    t.expect("contains Edge", set.contains("com.microsoft.edgemac"))
    t.expect("contains Arc", set.contains("company.thebrowser.Browser"))
    t.equal("urlSearchMaxDepth is 10", AccessibilityExtractor.urlSearchMaxDepth, 10)
}

// MARK: - FocusTracker state machine

runner.suite("FocusTracker single event") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let tracker = FocusTracker(database: mgr)

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "Foo.swift",
        browserURL: nil,
        timestamp: t0
    ))

    let rows = try mgr.dbPool.read { db in try FocusEvent.fetchAll(db) }
    t.equal("one row written", rows.count, 1)
    t.equal("appName persisted", rows.first?.appName, "Xcode")
    t.isNil("first event has nil duration", rows.first?.duration)
}

runner.suite("FocusTracker computes previous duration on next event") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let tracker = FocusTracker(database: mgr)

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let t1 = t0.addingTimeInterval(7.5)
    let t2 = t1.addingTimeInterval(3.0)

    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "A",
        browserURL: nil,
        timestamp: t0
    ))
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.tinyspeck.slackmacgap",
        appName: "Slack",
        windowTitle: "B",
        browserURL: nil,
        timestamp: t1
    ))
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "C",
        browserURL: "github.com",
        timestamp: t2
    ))

    let rows = try mgr.dbPool.read { db in
        try FocusEvent.order(FocusEvent.Columns.timestamp).fetchAll(db)
    }
    t.equal("three rows written", rows.count, 3)
    t.equal("first duration = 7.5", rows[safe: 0]?.duration, 7.5)
    t.equal("second duration = 3.0", rows[safe: 1]?.duration, 3.0)
    t.isNil("last event still has nil duration", rows[safe: 2]?.duration)
    t.equal("third event app is Safari", rows[safe: 2]?.appName, "Safari")
    t.equal("third event URL is github.com", rows[safe: 2]?.browserURL, "github.com")
}

runner.suite("FocusTracker async record + drain") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let tracker = FocusTracker(database: mgr)

    let base = Date(timeIntervalSince1970: 1_700_000_000)
    for i in 0..<5 {
        tracker.record(Telemetry(
            bundleIdentifier: "com.app.\(i)",
            appName: "App\(i)",
            windowTitle: nil,
            browserURL: nil,
            timestamp: base.addingTimeInterval(Double(i))
        ))
    }
    tracker.drain()

    let rows = try mgr.dbPool.read { db in
        try FocusEvent.order(FocusEvent.Columns.timestamp).fetchAll(db)
    }
    t.equal("5 events persisted after drain", rows.count, 5)
    t.equal("first four durations all == 1.0", rows.prefix(4).compactMap(\.duration), [1.0, 1.0, 1.0, 1.0])
    t.isNil("final event duration nil", rows.last?.duration)
}

// MARK: - URLNormalizer

runner.suite("URLNormalizer.baseDomain") { t in
    t.equal("strips scheme + path + query + fragment",
            URLNormalizer.baseDomain(from: "https://www.github.com/foo/bar?x=1#y"),
            "github.com")
    t.equal("strips www prefix on bare host",
            URLNormalizer.baseDomain(from: "www.github.com"),
            "github.com")
    t.equal("preserves already-base 2-part host",
            URLNormalizer.baseDomain(from: "github.com"),
            "github.com")
    t.equal("collapses subdomain to last two parts",
            URLNormalizer.baseDomain(from: "https://docs.github.com/page"),
            "github.com")
    t.equal("youtube watch URL → youtube.com",
            URLNormalizer.baseDomain(from: "https://www.youtube.com/watch?v=abc"),
            "youtube.com")
    t.equal("lowercases mixed-case host",
            URLNormalizer.baseDomain(from: "HTTPS://WWW.StackOverflow.COM/questions"),
            "stackoverflow.com")
    t.isNil("nil for nil input", URLNormalizer.baseDomain(from: nil))
    t.isNil("nil for empty string", URLNormalizer.baseDomain(from: ""))
    t.isNil("nil for whitespace", URLNormalizer.baseDomain(from: "   "))
    t.isNil("nil for malformed",
            URLNormalizer.baseDomain(from: "::::not a url::::"))
}

// MARK: - Categorizer

runner.suite("Categorizer category labels") { t in
    t.equal("Coding raw", Category.coding.rawValue, "Coding")
    t.equal("Communication raw", Category.communication.rawValue, "Communication")
    t.equal("Browsing raw", Category.browsing.rawValue, "Browsing")
    t.equal("Uncategorized raw", Category.uncategorized.rawValue, "Uncategorized")
}

runner.suite("Categorizer bundle-id matching") { t in
    t.equal("Xcode → Coding",
            Categorizer.categorize(bundleIdentifier: "com.apple.dt.Xcode", appName: "Xcode", browserDomain: nil),
            "Coding")
    t.equal("VSCode → Coding",
            Categorizer.categorize(bundleIdentifier: "com.microsoft.VSCode", appName: "Code", browserDomain: nil),
            "Coding")
    t.equal("Cursor bundle → Coding",
            Categorizer.categorize(bundleIdentifier: "com.todesktop.230313mzl4w4u92", appName: "Cursor", browserDomain: nil),
            "Coding")
    t.equal("Terminal → Coding",
            Categorizer.categorize(bundleIdentifier: "com.apple.Terminal", appName: "Terminal", browserDomain: nil),
            "Coding")
    t.equal("iTerm → Coding",
            Categorizer.categorize(bundleIdentifier: "com.googlecode.iterm2", appName: "iTerm2", browserDomain: nil),
            "Coding")

    t.equal("Slack → Communication",
            Categorizer.categorize(bundleIdentifier: "com.tinyspeck.slackmacgap", appName: "Slack", browserDomain: nil),
            "Communication")
    t.equal("Zoom → Communication",
            Categorizer.categorize(bundleIdentifier: "us.zoom.xos", appName: "Zoom", browserDomain: nil),
            "Communication")
    t.equal("Teams → Communication",
            Categorizer.categorize(bundleIdentifier: "com.microsoft.teams2", appName: "Microsoft Teams", browserDomain: nil),
            "Communication")
    t.equal("Mail → Communication",
            Categorizer.categorize(bundleIdentifier: "com.apple.mail", appName: "Mail", browserDomain: nil),
            "Communication")

    t.equal("unknown app → Uncategorized",
            Categorizer.categorize(bundleIdentifier: "com.example.unknown", appName: "WeirdApp", browserDomain: nil),
            "Uncategorized")
}

runner.suite("Categorizer domain takes precedence over bundle") { t in
    // User is in Safari (which alone would be Uncategorized) reading GitHub:
    // category must reflect the *content* (Coding), not the browser shell.
    t.equal("Safari + github.com → Coding",
            Categorizer.categorize(bundleIdentifier: "com.apple.Safari", appName: "Safari", browserDomain: "github.com"),
            "Coding")
    t.equal("Chrome + stackoverflow.com → Coding",
            Categorizer.categorize(bundleIdentifier: "com.google.Chrome", appName: "Google Chrome", browserDomain: "stackoverflow.com"),
            "Coding")
    t.equal("Safari + reddit.com → Browsing",
            Categorizer.categorize(bundleIdentifier: "com.apple.Safari", appName: "Safari", browserDomain: "reddit.com"),
            "Browsing")
    t.equal("Safari + youtube.com → Browsing",
            Categorizer.categorize(bundleIdentifier: "com.apple.Safari", appName: "Safari", browserDomain: "youtube.com"),
            "Browsing")
    t.equal("Safari + twitter.com → Browsing",
            Categorizer.categorize(bundleIdentifier: "com.apple.Safari", appName: "Safari", browserDomain: "twitter.com"),
            "Browsing")
    t.equal("Safari + unknown domain → Uncategorized",
            Categorizer.categorize(bundleIdentifier: "com.apple.Safari", appName: "Safari", browserDomain: "weather.com"),
            "Uncategorized")
}

runner.suite("Categorizer app-name fallback") { t in
    // If the bundle id isn't in our set (e.g., Cursor's id changes), the
    // localized app name should still resolve.
    t.equal("Cursor by name → Coding",
            Categorizer.categorize(bundleIdentifier: "com.unknown.something", appName: "Cursor", browserDomain: nil),
            "Coding")
    t.equal("Slack by name → Communication",
            Categorizer.categorize(bundleIdentifier: "com.unknown.alt", appName: "Slack", browserDomain: nil),
            "Communication")
    t.equal("name is case-insensitive",
            Categorizer.categorize(bundleIdentifier: "com.unknown.alt", appName: "VISUAL STUDIO CODE", browserDomain: nil),
            "Coding")
}

// MARK: - FocusTracker integration with Categorizer wiring

runner.suite("FocusTracker stores category and base domain when wired") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let tracker = FocusTracker(database: mgr)

    // Mirror the wiring used by TelemetryEngine in production.
    tracker.enrich = { tel in
        Telemetry(
            bundleIdentifier: tel.bundleIdentifier,
            appName: tel.appName,
            windowTitle: tel.windowTitle,
            browserURL: URLNormalizer.baseDomain(from: tel.browserURL),
            timestamp: tel.timestamp
        )
    }
    tracker.deriveCategory = { tel in
        Categorizer.categorize(
            bundleIdentifier: tel.bundleIdentifier,
            appName: tel.appName,
            browserDomain: tel.browserURL
        )
    }

    let base = Date(timeIntervalSince1970: 1_700_000_000)

    // Xcode → Coding, no URL.
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "Foo.swift",
        browserURL: nil,
        timestamp: base
    ))

    // Safari on github.com → Coding, URL truncated to github.com.
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "PR #42",
        browserURL: "https://www.github.com/foo/bar/pulls/42",
        timestamp: base.addingTimeInterval(5)
    ))

    // Safari on reddit.com → Browsing.
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "front page",
        browserURL: "https://www.reddit.com/r/swift/",
        timestamp: base.addingTimeInterval(8)
    ))

    // Slack → Communication.
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.tinyspeck.slackmacgap",
        appName: "Slack",
        windowTitle: "#general",
        browserURL: nil,
        timestamp: base.addingTimeInterval(13)
    ))

    let rows = try mgr.dbPool.read { db in
        try FocusEvent.order(FocusEvent.Columns.timestamp).fetchAll(db)
    }
    t.equal("4 events persisted", rows.count, 4)

    t.equal("Xcode row → Coding",         rows[safe: 0]?.category, "Coding")
    t.equal("Xcode row URL is nil",       rows[safe: 0]?.browserURL, nil)

    t.equal("GitHub row → Coding",        rows[safe: 1]?.category, "Coding")
    t.equal("GitHub row URL truncated",   rows[safe: 1]?.browserURL, "github.com")

    t.equal("Reddit row → Browsing",      rows[safe: 2]?.category, "Browsing")
    t.equal("Reddit row URL truncated",   rows[safe: 2]?.browserURL, "reddit.com")

    t.equal("Slack row → Communication",  rows[safe: 3]?.category, "Communication")
    t.isNil("Slack row URL is nil",       rows[safe: 3]?.browserURL)

    // Duration propagation across mixed categories.
    t.equal("first duration 5.0",  rows[safe: 0]?.duration, 5.0)
    t.equal("second duration 3.0", rows[safe: 1]?.duration, 3.0)
    t.equal("third duration 5.0",  rows[safe: 2]?.duration, 5.0)
    t.isNil("last has nil duration", rows[safe: 3]?.duration)
}

// MARK: - DashboardQuery

func seedDashboardFixture(_ mgr: DatabaseManager, dayStart: Date) throws {
    // 6 events spanning today across 3 categories + a few apps:
    //   Xcode             Coding         600s
    //   Cursor            Coding         300s
    //   Safari (GitHub)   Coding         180s   (browserURL=github.com)
    //   Safari (Reddit)   Browsing       120s   (browserURL=reddit.com)
    //   Safari (GitHub2)  Coding         60s    (browserURL=github.com)  // dedupe sum w/ row 3
    //   Slack             Communication  90s
    //   one stale event from "yesterday" that should NOT appear in totals.
    let rows: [(String, String, String?, String, Double)] = [
        ("com.apple.dt.Xcode",            "Xcode",  nil,           "Coding",        600),
        ("com.todesktop.230313mzl4w4u92", "Cursor", nil,           "Coding",        300),
        ("com.apple.Safari",              "Safari", "github.com",  "Coding",        180),
        ("com.apple.Safari",              "Safari", "reddit.com",  "Browsing",      120),
        ("com.apple.Safari",              "Safari", "github.com",  "Coding",         60),
        ("com.tinyspeck.slackmacgap",     "Slack",  nil,           "Communication",  90),
    ]
    try mgr.dbPool.write { db in
        for (i, r) in rows.enumerated() {
            var e = FocusEvent(
                id: nil,
                timestamp: dayStart.addingTimeInterval(Double(i) * 60),
                bundleIdentifier: r.0,
                appName: r.1,
                windowTitle: nil,
                browserURL: r.2,
                duration: r.4,
                category: r.3
            )
            try e.insert(db)
        }
        // Yesterday — must be excluded from today's totals.
        var stale = FocusEvent(
            id: nil,
            timestamp: dayStart.addingTimeInterval(-3600),
            bundleIdentifier: "com.apple.dt.Xcode",
            appName: "Xcode",
            windowTitle: nil,
            browserURL: nil,
            duration: 9999,
            category: "Coding"
        )
        try stale.insert(db)
        // Today, but nil duration (currently-focused) — must be excluded.
        var current = FocusEvent(
            id: nil,
            timestamp: dayStart.addingTimeInterval(3600),
            bundleIdentifier: "com.apple.dt.Xcode",
            appName: "Xcode",
            windowTitle: nil,
            browserURL: nil,
            duration: nil,
            category: "Coding"
        )
        try current.insert(db)
    }
}

runner.suite("DashboardQuery.startOfToday") { t in
    let now = Date()
    let start = DashboardQuery.startOfToday(now: now)
    t.expect("start of today is <= now", start <= now)
    let components = Calendar.current.dateComponents([.hour, .minute, .second], from: start)
    t.equal("hour is 0", components.hour, 0)
    t.equal("minute is 0", components.minute, 0)
    t.equal("second is 0", components.second, 0)
}

runner.suite("DashboardQuery.categoryTotals") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)
    try seedDashboardFixture(mgr, dayStart: dayStart)

    let totals = try DashboardQuery.categoryTotals(in: mgr.dbPool, dayStart: dayStart)

    t.equal("three categories present", totals.count, 3)
    let byCat = Dictionary(uniqueKeysWithValues: totals.map { ($0.category, $0.seconds) })
    t.equal("Coding total = 600+300+180+60 = 1140", byCat["Coding"], 1140)
    t.equal("Browsing total = 120", byCat["Browsing"], 120)
    t.equal("Communication total = 90", byCat["Communication"], 90)
    t.equal("sorted descending (Coding first)", totals.first?.category, "Coding")
    t.expect("stale yesterday row excluded",
             (byCat["Coding"] ?? 0) < 9999)
}

runner.suite("DashboardQuery.topApps") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)
    try seedDashboardFixture(mgr, dayStart: dayStart)

    let top = try DashboardQuery.topApps(in: mgr.dbPool, dayStart: dayStart, limit: 10)

    // Expected aggregation keys + totals:
    //   com.apple.dt.Xcode              600
    //   com.todesktop.230313mzl4w4u92   300
    //   github.com                      180+60 = 240
    //   reddit.com                      120
    //   com.tinyspeck.slackmacgap        90
    let byKey = Dictionary(uniqueKeysWithValues: top.map { ($0.key, $0.seconds) })
    t.equal("5 distinct rollup keys", top.count, 5)
    t.equal("Xcode bundle total",    byKey["com.apple.dt.Xcode"], 600)
    t.equal("Cursor bundle total",   byKey["com.todesktop.230313mzl4w4u92"], 300)
    t.equal("github.com rolled up across 2 rows", byKey["github.com"], 240)
    t.equal("reddit.com total",      byKey["reddit.com"], 120)
    t.equal("slack bundle total",    byKey["com.tinyspeck.slackmacgap"], 90)
    t.equal("ordering: Xcode is #1 at 600s", top.first?.key, "com.apple.dt.Xcode")

    let github = top.first { $0.key == "github.com" }
    t.equal("github.com display name is the domain", github?.displayName, "github.com")
    t.equal("github.com tagged Coding via domain rule", github?.category, "Coding")
}

runner.suite("DashboardQuery limit honored") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)
    try seedDashboardFixture(mgr, dayStart: dayStart)

    let top2 = try DashboardQuery.topApps(in: mgr.dbPool, dayStart: dayStart, limit: 2)
    t.equal("limit clips to 2 rows", top2.count, 2)
}

runner.suite("DashboardQuery on empty DB") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }

    let cats = try DashboardQuery.categoryTotals(in: mgr.dbPool, dayStart: Date())
    t.equal("no categories on empty DB", cats.count, 0)
    let apps = try DashboardQuery.topApps(in: mgr.dbPool, dayStart: Date())
    t.equal("no apps on empty DB", apps.count, 0)
    let line = try DashboardQuery.timelineEvents(in: mgr.dbPool, dayStart: Date())
    t.equal("no timeline on empty DB", line.count, 0)
}

runner.suite("DashboardQuery.timelineEvents") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)
    try seedDashboardFixture(mgr, dayStart: dayStart)

    let line = try DashboardQuery.timelineEvents(in: mgr.dbPool, dayStart: dayStart)
    t.equal("six finalized events make up today's timeline", line.count, 6)
    t.expect("strictly ascending start time",
             zip(line, line.dropFirst()).allSatisfy { $0.start <= $1.start })

    if let first = line.first {
        t.equal("first row app", first.appName, "Xcode")
        t.equal("first row category", first.category, "Coding")
        t.equal("first row start = dayStart", first.start, dayStart)
        t.equal("first row end = start + 600s", first.end, dayStart.addingTimeInterval(600))
    }

    // dayEnd window narrows the result.
    let firstHour = try DashboardQuery.timelineEvents(
        in: mgr.dbPool,
        dayStart: dayStart,
        dayEnd: dayStart.addingTimeInterval(3 * 60) // only events at +0s, +60s, +120s
    )
    t.equal("dayEnd window clips to 3 events", firstHour.count, 3)

    // Stale-yesterday row is excluded (timestamp < dayStart).
    t.expect("stale 'yesterday' row excluded from timeline",
             line.allSatisfy { $0.start >= dayStart })

    // Nil-duration current event is excluded.
    t.expect("nil-duration current event not in timeline",
             line.allSatisfy { $0.end > $0.start })
}

// MARK: - Rules engine

runner.suite("CategoryRule capture interpolation") { t in
    t.equal("$1 only", CategoryRule.interpolate("hello $1", captures: ["full", "world"]), "hello world")
    t.equal("$0 = full match", CategoryRule.interpolate("[$0]", captures: ["github.com/a/b", "a", "b"]), "[github.com/a/b]")
    t.equal("$1/$2", CategoryRule.interpolate("$1/$2", captures: ["full", "anurag5398", "mcTracker"]), "anurag5398/mcTracker")
    t.equal("unused placeholders survive when captures missing",
            CategoryRule.interpolate("$1-$2", captures: ["full", "only-one"]),
            "only-one-$2")
}

runner.suite("CategoryRule single-condition matching") { t in
    let bundleRule = CategoryRule(
        when: .init(bundleId: "com.apple.dt.Xcode"),
        then: .init(category: "Coding")
    )
    t.notNil("matches bundle id",
             bundleRule.evaluate(bundleIdentifier: "com.apple.dt.Xcode",
                                 appName: "Xcode",
                                 windowTitle: nil, url: nil, baseDomain: nil))
    t.isNil("rejects other bundles",
            bundleRule.evaluate(bundleIdentifier: "com.apple.Safari",
                                appName: "Safari",
                                windowTitle: nil, url: nil, baseDomain: nil))

    let nameRule = CategoryRule(
        when: .init(appName: "Cursor"),
        then: .init(category: "Coding")
    )
    t.notNil("appName is case-insensitive",
             nameRule.evaluate(bundleIdentifier: "com.weird",
                               appName: "CURSOR",
                               windowTitle: nil, url: nil, baseDomain: nil))

    let domainRule = CategoryRule(
        when: .init(domain: "github.com"),
        then: .init(category: "Coding")
    )
    t.notNil("matches exact base domain",
             domainRule.evaluate(bundleIdentifier: "any",
                                 appName: "any",
                                 windowTitle: nil, url: nil,
                                 baseDomain: "github.com"))
    t.isNil("rejects different domain",
            domainRule.evaluate(bundleIdentifier: "any",
                                appName: "any",
                                windowTitle: nil, url: nil,
                                baseDomain: "youtube.com"))
}

runner.suite("CategoryRule URL regex + capture") { t in
    let githubRule = CategoryRule(
        when: .init(urlRegex: #"^https?://(?:www\.)?github\.com/([^/]+)/([^/?#]+)"#),
        then: .init(category: "Coding", project: "$1/$2")
    )

    let outcome = githubRule.evaluate(
        bundleIdentifier: "com.google.Chrome",
        appName: "Google Chrome",
        windowTitle: nil,
        url: "https://www.github.com/anurag5398/mcTracker/pulls",
        baseDomain: "github.com"
    )
    t.notNil("matched", outcome)
    t.equal("category", outcome?.category, "Coding")
    t.equal("project = $1/$2", outcome?.project, "anurag5398/mcTracker")

    let miss = githubRule.evaluate(
        bundleIdentifier: "com.google.Chrome",
        appName: "Google Chrome",
        windowTitle: nil,
        url: "https://example.com/foo/bar",
        baseDomain: "example.com"
    )
    t.isNil("non-github url misses", miss)
}

runner.suite("CategoryRule title regex (Xcode / VSCode / Cursor)") { t in
    let xcode = CategoryRule(
        when: .init(bundleId: "com.apple.dt.Xcode",
                    titleRegex: #"^([^—]+?)\s*(?:—|$)"#),
        then: .init(category: "Coding", project: "$1")
    )
    let xc = xcode.evaluate(bundleIdentifier: "com.apple.dt.Xcode",
                            appName: "Xcode",
                            windowTitle: "WorkFlow — DashboardView.swift",
                            url: nil, baseDomain: nil)
    t.equal("Xcode workspace extracted", xc?.project, "WorkFlow")

    let vscode = CategoryRule(
        when: .init(titleRegex: #"—\s*(.+?)\s*—\s*Visual Studio Code"#),
        then: .init(category: "Coding", project: "$1")
    )
    let v = vscode.evaluate(bundleIdentifier: "com.microsoft.VSCode",
                            appName: "Code",
                            windowTitle: "main.ts — my-app — Visual Studio Code",
                            url: nil, baseDomain: nil)
    t.equal("VSCode workspace extracted", v?.project, "my-app")

    let cursor = CategoryRule(
        when: .init(titleRegex: #"—\s*(.+?)\s*—\s*Cursor"#),
        then: .init(category: "Coding", project: "$1")
    )
    let c = cursor.evaluate(bundleIdentifier: "com.todesktop.x",
                            appName: "Cursor",
                            windowTitle: "App.swift — workflow — Cursor",
                            url: nil, baseDomain: nil)
    t.equal("Cursor workspace extracted", c?.project, "workflow")
}

runner.suite("RuleSet.default end-to-end") { t in
    let rs = RuleSet.default

    // GitHub URL
    let gh = rs.evaluate(
        bundleIdentifier: "com.google.Chrome",
        appName: "Google Chrome",
        windowTitle: "Upload files · anurag5398/mcTracker - Google Chrome",
        url: "https://github.com/anurag5398/mcTracker/pull/42",
        baseDomain: "github.com"
    )
    t.equal("github → Coding", gh?.category, "Coding")
    t.equal("github → project = anurag5398/mcTracker", gh?.project, "anurag5398/mcTracker")

    // Xcode
    let xc = rs.evaluate(
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "WorkFlow — DatabaseManager.swift",
        url: nil, baseDomain: nil
    )
    t.equal("xcode → Coding", xc?.category, "Coding")
    t.equal("xcode → project = WorkFlow", xc?.project, "WorkFlow")

    // Reddit (no project, just category)
    let rd = rs.evaluate(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "/r/swift",
        url: "https://reddit.com/r/swift",
        baseDomain: "reddit.com"
    )
    t.equal("reddit → Browsing", rd?.category, "Browsing")
    t.isNil("reddit → no project", rd?.project)

    // Stack Overflow
    let so = rs.evaluate(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "how to escape regex",
        url: "https://stackoverflow.com/q/123",
        baseDomain: "stackoverflow.com"
    )
    t.equal("stackoverflow → Coding", so?.category, "Coding")
    t.equal("stackoverflow → project = Stack Overflow", so?.project, "Stack Overflow")

    // Unknown
    t.isNil("unknown → no outcome",
            rs.evaluate(bundleIdentifier: "com.weird.app", appName: "Weird",
                        windowTitle: "x", url: nil, baseDomain: nil))
}

runner.suite("CategoryRule platform + language") { t in
    let intellij = CategoryRule(
        when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\.(\w+)\s+[–—-]\s+IntelliJ IDEA"#),
        then: .init(category: "Coding",
                    project: "$1",
                    platform: "IntelliJ IDEA",
                    language: "$2")
    )
    let outcome = intellij.evaluate(
        bundleIdentifier: "com.jetbrains.intellij",
        appName: "IntelliJ IDEA",
        windowTitle: "my-service – UserService.kt – IntelliJ IDEA",
        url: nil,
        baseDomain: nil
    )
    t.equal("category", outcome?.category, "Coding")
    t.equal("project = $1", outcome?.project, "my-service")
    t.equal("platform literal", outcome?.platform, "IntelliJ IDEA")
    t.equal("language captured from extension", outcome?.language, "kt")
}

runner.suite("RuleSet.default IntelliJ + Xcode + VSCode multi-dim") { t in
    let rs = RuleSet.default

    let ij = rs.evaluate(
        bundleIdentifier: "com.jetbrains.intellij",
        appName: "IntelliJ IDEA",
        windowTitle: "my-service – UserService.kt – IntelliJ IDEA",
        url: nil, baseDomain: nil
    )
    t.equal("IntelliJ → Coding", ij?.category, "Coding")
    t.equal("IntelliJ → project", ij?.project, "my-service")
    t.equal("IntelliJ → platform", ij?.platform, "IntelliJ IDEA")
    t.equal("IntelliJ → kt language", ij?.language, "kt")

    let xc = rs.evaluate(
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "WorkFlow — DashboardView.swift",
        url: nil, baseDomain: nil
    )
    t.equal("Xcode → platform", xc?.platform, "Xcode")
    t.equal("Xcode → language swift", xc?.language, "swift")
    t.equal("Xcode → project", xc?.project, "WorkFlow")

    let vs = rs.evaluate(
        bundleIdentifier: "com.microsoft.VSCode",
        appName: "Code",
        windowTitle: "App.tsx — frontend — Visual Studio Code",
        url: nil, baseDomain: nil
    )
    t.equal("VSCode → platform", vs?.platform, "VS Code")
    t.equal("VSCode → language tsx", vs?.language, "tsx")
    t.equal("VSCode → project", vs?.project, "frontend")

    let gh = rs.evaluate(
        bundleIdentifier: "com.google.Chrome",
        appName: "Chrome",
        windowTitle: nil,
        url: "https://github.com/anurag5398/mcTracker/pulls",
        baseDomain: "github.com"
    )
    t.equal("github → platform GitHub", gh?.platform, "GitHub")
    t.equal("github → project owner/repo", gh?.project, "anurag5398/mcTracker")
}

runner.suite("LanguageInferencer file extension → language") { t in
    t.equal("Swift", LanguageInferencer.language(from: "WorkFlow — App.swift"), "Swift")
    t.equal("Kotlin", LanguageInferencer.language(from: "service – UserService.kt – IntelliJ IDEA"), "Kotlin")
    t.equal("TypeScript", LanguageInferencer.language(from: "App.tsx — frontend — Visual Studio Code"), "TypeScript")
    t.equal("Python", LanguageInferencer.language(from: "main.py - PyCharm"), "Python")
    t.equal("Go", LanguageInferencer.language(from: "service.go - GoLand"), "Go")
    t.equal("Rust", LanguageInferencer.language(from: "lib.rs - Cargo"), "Rust")
    t.equal("Markdown", LanguageInferencer.language(from: "README.md"), "Markdown")
    t.isNil("unrecognised extension → nil", LanguageInferencer.language(from: "something.xyz123"))
    t.isNil("no extension at all → nil", LanguageInferencer.language(from: "Slack — #general"))
    t.isNil("empty input", LanguageInferencer.language(from: ""))
    t.isNil("nil input", LanguageInferencer.language(from: nil))
    t.equal("picks the last hit when multiple",
            LanguageInferencer.language(from: "a.swift then b.kt"),
            "Kotlin")
}

runner.suite("RuleSet ordering (first match wins)") { t in
    let rs = RuleSet(rules: [
        CategoryRule(when: .init(domain: "github.com"),
                     then: .init(category: "FIRST")),
        CategoryRule(when: .init(domain: "github.com"),
                     then: .init(category: "SECOND")),
    ])
    let outcome = rs.evaluate(bundleIdentifier: "x", appName: "x",
                              windowTitle: nil, url: nil, baseDomain: "github.com")
    t.equal("first rule wins", outcome?.category, "FIRST")
}

// MARK: - DashboardQuery.topProjects

runner.suite("DashboardQuery.topProjects") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)

    // Seed events directly with `project` populated.
    let seed: [(bundleId: String, appName: String, category: String, project: String?, seconds: Double)] = [
        ("com.google.Chrome", "Chrome", "Coding",   "anurag5398/mcTracker", 300),
        ("com.apple.dt.Xcode", "Xcode", "Coding",   "WorkFlow",              420),
        ("com.google.Chrome", "Chrome", "Coding",   "anurag5398/mcTracker", 120),
        ("com.apple.Safari",  "Safari", "Coding",   "Stack Overflow",         60),
        ("com.apple.Safari",  "Safari", "Browsing", nil,                      30),
    ]
    try mgr.dbPool.write { db in
        for (i, row) in seed.enumerated() {
            var e = FocusEvent(
                id: nil,
                timestamp: dayStart.addingTimeInterval(Double(i) * 60),
                bundleIdentifier: row.bundleId,
                appName: row.appName,
                windowTitle: nil,
                browserURL: nil,
                duration: row.seconds,
                category: row.category,
                project: row.project
            )
            try e.insert(db)
        }
    }

    let projects = try DashboardQuery.topProjects(in: mgr.dbPool, dayStart: dayStart)
    t.equal("3 distinct projects (nil project row excluded)", projects.count, 3)

    let byProject = Dictionary(uniqueKeysWithValues: projects.map { ($0.project, $0.seconds) })
    t.equal("repo rolled up across rows", byProject["anurag5398/mcTracker"], 420)
    t.equal("WorkFlow project = 420s",    byProject["WorkFlow"], 420)
    t.equal("Stack Overflow = 60s",       byProject["Stack Overflow"], 60)
    t.expect("nil project not present",   byProject.keys.allSatisfy { $0 != nil && $0 != "" })

    // Order: ties allowed; just confirm sorted descending.
    t.expect("descending ordering",
             zip(projects, projects.dropFirst()).allSatisfy { $0.seconds >= $1.seconds })
}

runner.suite("DashboardQuery.topPlatforms + topLanguages") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)

    let seed: [(bundleId: String, appName: String, cat: String,
                project: String?, platform: String?, language: String?, secs: Double)] = [
        ("com.apple.dt.Xcode",  "Xcode",  "Coding", "WorkFlow", "Xcode",          "Swift",  300),
        ("com.jetbrains.x",     "IDEA",   "Coding", "service",  "IntelliJ IDEA",  "Kotlin", 600),
        ("com.apple.dt.Xcode",  "Xcode",  "Coding", "WorkFlow", "Xcode",          "Swift",  120),
        ("com.microsoft.VSCode","Code",   "Coding", "frontend", "VS Code",        "TypeScript", 240),
    ]
    try mgr.dbPool.write { db in
        for (i, row) in seed.enumerated() {
            var e = FocusEvent(
                id: nil,
                timestamp: dayStart.addingTimeInterval(Double(i) * 60),
                bundleIdentifier: row.bundleId, appName: row.appName,
                windowTitle: nil, browserURL: nil,
                duration: row.secs, category: row.cat,
                project: row.project, platform: row.platform, language: row.language
            )
            try e.insert(db)
        }
    }

    let platforms = try DashboardQuery.topPlatforms(in: mgr.dbPool, dayStart: dayStart, limit: 10)
    let byPlatform = Dictionary(uniqueKeysWithValues: platforms.map { ($0.platform, $0.seconds) })
    t.equal("Xcode summed (300+120)",      byPlatform["Xcode"], 420)
    t.equal("IntelliJ IDEA total",         byPlatform["IntelliJ IDEA"], 600)
    t.equal("VS Code total",               byPlatform["VS Code"], 240)
    t.equal("IntelliJ ranks #1",           platforms.first?.platform, "IntelliJ IDEA")

    let languages = try DashboardQuery.topLanguages(in: mgr.dbPool, dayStart: dayStart, limit: 10)
    let byLanguage = Dictionary(uniqueKeysWithValues: languages.map { ($0.language, $0.seconds) })
    t.equal("Swift rolled up",  byLanguage["Swift"], 420)
    t.equal("Kotlin total",     byLanguage["Kotlin"], 600)
    t.equal("TypeScript total", byLanguage["TypeScript"], 240)
}

runner.suite("DashboardQuery.dailyCategoryTotals") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let cal = Calendar.current
    let now = cal.startOfDay(for: Date()).addingTimeInterval(12 * 3600) // noon today
    let twoDaysAgo = cal.date(byAdding: .day, value: -2, to: now)!

    try mgr.dbPool.write { db in
        // 2 days ago — Coding 300s
        var a = FocusEvent(
            id: nil, timestamp: twoDaysAgo, bundleIdentifier: "x",
            appName: "x", windowTitle: nil, browserURL: nil,
            duration: 300, category: "Coding", project: nil,
            platform: nil, language: nil
        )
        try a.insert(db)
        // Today — Coding 600s, Browsing 60s
        var b = FocusEvent(
            id: nil, timestamp: now, bundleIdentifier: "x",
            appName: "x", windowTitle: nil, browserURL: nil,
            duration: 600, category: "Coding", project: nil,
            platform: nil, language: nil
        )
        try b.insert(db)
        var c = FocusEvent(
            id: nil, timestamp: now.addingTimeInterval(60), bundleIdentifier: "x",
            appName: "x", windowTitle: nil, browserURL: nil,
            duration: 60, category: "Browsing", project: nil,
            platform: nil, language: nil
        )
        try c.insert(db)
    }

    let daily = try DashboardQuery.dailyCategoryTotals(in: mgr.dbPool, days: 7, now: now, calendar: cal)
    t.equal("three (day,category) rows", daily.count, 3)
    let todayCoding = daily.first { $0.day == cal.startOfDay(for: now) && $0.category == "Coding" }
    let todayBrowse = daily.first { $0.day == cal.startOfDay(for: now) && $0.category == "Browsing" }
    let twoDayCoding = daily.first { $0.day == cal.startOfDay(for: twoDaysAgo) && $0.category == "Coding" }
    t.equal("today coding", todayCoding?.seconds, 600)
    t.equal("today browsing", todayBrowse?.seconds, 60)
    t.equal("two days ago coding", twoDayCoding?.seconds, 300)
}

runner.suite("DatabaseManager.updateEventTags") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }

    var e = FocusEvent(
        id: nil, timestamp: Date(),
        bundleIdentifier: "com.weird", appName: "Weird",
        windowTitle: "wat", browserURL: nil,
        duration: 60, category: "Uncategorized",
        project: nil, platform: nil, language: nil
    )
    try mgr.dbPool.write { db in try e.insert(db) }
    let id = e.id!

    try mgr.updateEventTags(
        id: id,
        category: "Coding",
        project: "anurag5398/mcTracker",
        platform: "Xcode",
        language: "Swift"
    )

    let reloaded = try mgr.dbPool.read { db in
        try FocusEvent.fetchOne(db, key: id)
    }
    t.equal("category updated", reloaded?.category, "Coding")
    t.equal("project updated",  reloaded?.project,  "anurag5398/mcTracker")
    t.equal("platform updated", reloaded?.platform, "Xcode")
    t.equal("language updated", reloaded?.language, "Swift")
}

runner.suite("DashboardQuery.recentEvents + categoryFilter") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let now = Date()
    try mgr.dbPool.write { db in
        for i in 0..<6 {
            var e = FocusEvent(
                id: nil,
                timestamp: now.addingTimeInterval(Double(i)),
                bundleIdentifier: "x", appName: "x",
                windowTitle: nil, browserURL: nil,
                duration: 5,
                category: i.isMultiple(of: 2) ? "Coding" : "Browsing",
                project: nil, platform: nil, language: nil
            )
            try e.insert(db)
        }
    }
    let all = try DashboardQuery.recentEvents(in: mgr.dbPool, limit: 100)
    t.equal("returns all 6",  all.count, 6)

    let coding = try DashboardQuery.recentEvents(in: mgr.dbPool, limit: 100, categoryFilter: "Coding")
    t.equal("filtered to Coding", coding.count, 3)
    t.expect("all rows are Coding",
             coding.allSatisfy { $0.category == "Coding" })
}

runner.suite("FocusTracker idle clamping") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let tracker = FocusTracker(database: mgr)

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let idleStart = t0.addingTimeInterval(60)   // user goes idle after 1 min
    let t1 = t0.addingTimeInterval(60 * 60)     // returns one hour later

    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.dt.Xcode",
        appName: "Xcode",
        windowTitle: "A",
        browserURL: nil,
        timestamp: t0
    ))
    // While user is idle, mark the tracker. We call the same path the
    // IdleDetector would, then drive the next event manually.
    tracker.markIdle(at: idleStart)
    tracker.drain()
    tracker.recordSync(Telemetry(
        bundleIdentifier: "com.apple.Safari",
        appName: "Safari",
        windowTitle: "B",
        browserURL: nil,
        timestamp: t1
    ))

    let rows = try mgr.dbPool.read { db in
        try FocusEvent.order(FocusEvent.Columns.timestamp).fetchAll(db)
    }
    t.equal("two events written", rows.count, 2)
    // First event's duration must be capped at idleStart, NOT wall-clock t1.
    t.equal("first event duration = 60 (capped)", rows.first?.duration, 60)
}

runner.suite("DatabaseManager.replayRulesOverHistory") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }

    // Seed two raw events with no tags
    let now = Date()
    let untagged: [(bundle: String, app: String, title: String?, url: String?, secs: Double)] = [
        ("com.apple.dt.Xcode", "Xcode", "WorkFlow — DatabaseManager.swift", nil, 100),
        ("com.google.Chrome",  "Chrome", "PR · anurag5398/mcTracker · GitHub", "github.com", 50),
    ]
    try mgr.dbPool.write { db in
        for (i, row) in untagged.enumerated() {
            var e = FocusEvent(
                id: nil,
                timestamp: now.addingTimeInterval(Double(i)),
                bundleIdentifier: row.bundle,
                appName: row.app,
                windowTitle: row.title,
                browserURL: row.url,
                duration: row.secs,
                category: nil, project: nil, platform: nil, language: nil
            )
            try e.insert(db)
        }
    }

    let changed = try mgr.replayRulesOverHistory(.default)
    t.equal("both events re-tagged", changed, 2)

    let rows = try mgr.dbPool.read { db in
        try FocusEvent.order(FocusEvent.Columns.timestamp).fetchAll(db)
    }
    let xc = rows.first
    t.equal("Xcode → Coding",        xc?.category, "Coding")
    t.equal("Xcode → project",       xc?.project,  "WorkFlow")
    t.equal("Xcode → platform",      xc?.platform, "Xcode")
    t.equal("Xcode → language Swift via extension", xc?.language, "Swift")

    let gh = rows.last
    // Backfill uses only the stored base-domain ("github.com"), so the
    // urlRegex GitHub rule (which expects a path) doesn't fire; the
    // platform fallback to appName kicks in, and category stays nil from
    // rules but the categorizer-free path leaves it null.
    t.equal("Chrome → platform = Chrome (appName fallback)", gh?.platform, "Chrome")
}

runner.suite("DashboardQuery.countFocusBlocks") { t in
    let (mgr, dir) = try makeTempDB()
    defer { cleanup(dir) }
    let dayStart = Date(timeIntervalSince1970: 1_700_000_000)

    // Three events on project "alpha", totalling 30min, then one event on
    // "beta" for 10min, then five more events on "alpha" for 25min.
    let seed: [(project: String, secs: Double)] = [
        ("alpha", 10*60), ("alpha", 10*60), ("alpha", 10*60),
        ("beta",  10*60),
        ("alpha",  5*60), ("alpha", 5*60), ("alpha", 5*60), ("alpha", 5*60), ("alpha", 5*60),
    ]
    try mgr.dbPool.write { db in
        for (i, row) in seed.enumerated() {
            var e = FocusEvent(
                id: nil,
                timestamp: dayStart.addingTimeInterval(Double(i) * 60),
                bundleIdentifier: "x", appName: "x",
                windowTitle: nil, browserURL: nil,
                duration: row.secs,
                category: "Coding",
                project: row.project, platform: nil, language: nil
            )
            try e.insert(db)
        }
    }

    let blocks = try DashboardQuery.countFocusBlocks(
        in: mgr.dbPool, dayStart: dayStart, minimumSeconds: 25 * 60
    )
    // Run 1: alpha×3 = 30 min → counts.
    // Run 2: beta×1   = 10 min → doesn't count.
    // Run 3: alpha×5 = 25 min → counts.
    t.equal("two ≥ 25-min runs", blocks, 2)
}

runner.suite("RulesStore round-trip user rules") { t in
    let fm = FileManager.default
    let tmpAppSupport = fm.temporaryDirectory
        .appendingPathComponent("WorkFlowTest-\(UUID().uuidString)", isDirectory: true)
    try fm.createDirectory(at: tmpAppSupport, withIntermediateDirectories: true)
    let workflowDir = tmpAppSupport.appendingPathComponent("WorkFlow", isDirectory: true)
    try fm.createDirectory(at: workflowDir, withIntermediateDirectories: true)
    let rulesFile = workflowDir.appendingPathComponent("rules.json")
    defer { try? fm.removeItem(at: tmpAppSupport) }

    // Verify JSON encode/decode round-trip directly (doesn't depend on
    // RulesStore's app-support path).
    let rule = CategoryRule(
        name: "Test rule",
        when: .init(domain: "example.com"),
        then: .init(category: "Writing", project: "Personal")
    )
    let encoded = try JSONEncoder().encode([rule])
    try encoded.write(to: rulesFile)
    let decoded = try JSONDecoder().decode([CategoryRule].self, from: Data(contentsOf: rulesFile))
    t.equal("roundtrip length", decoded.count, 1)
    t.equal("roundtrip name", decoded.first?.name, "Test rule")
    t.equal("roundtrip when domain", decoded.first?.when.domain, "example.com")
    t.equal("roundtrip then category", decoded.first?.then.category, "Writing")
}

runner.suite("DashboardView.formatDuration") { t in
    t.equal("0s",      DashboardView.formatDuration(0),    "0s")
    t.equal("45s",     DashboardView.formatDuration(45),   "45s")
    t.equal("1m",      DashboardView.formatDuration(60),   "1m")
    t.equal("59m",     DashboardView.formatDuration(3540), "59m")
    t.equal("1h 0m",   DashboardView.formatDuration(3600), "1h 0m")
    t.equal("2h 30m",  DashboardView.formatDuration(2 * 3600 + 30 * 60), "2h 30m")
    t.equal("rounds nearest second", DashboardView.formatDuration(58.7), "59s")
    t.equal("negative clamps to 0s", DashboardView.formatDuration(-100), "0s")
}

// MARK: - Array safe-subscript helper

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

runner.finish()
