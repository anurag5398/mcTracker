import Foundation
import GRDB
import os

/// Singleton owner of the on-disk SQLite store.
///
/// Uses a `DatabasePool` (WAL-mode by construction in GRDB) and pins
/// `PRAGMA synchronous = NORMAL` so high-frequency focus-event inserts
/// from the telemetry engine never block reads from the dashboard.
///
/// `init(databaseURL:)` is exposed for tests so they can point at a
/// temporary directory and exercise migrations + persistence end-to-end.
final class DatabaseManager {
    /// Lazily-constructed production instance pointed at
    /// `~/Library/Application Support/WorkFlow/workflow.sqlite`.
    static let shared: DatabaseManager = {
        do {
            let url = try DatabaseManager.defaultDatabaseURL()
            return try DatabaseManager(databaseURL: url)
        } catch {
            fatalError("DatabaseManager.shared failed to initialize: \(error)")
        }
    }()

    let dbPool: DatabasePool

    private static let logger = Logger(subsystem: "com.workflow.app", category: "Database")

    init(databaseURL: URL) throws {
        var config = Configuration()
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA synchronous = NORMAL")
        }

        let pool = try DatabasePool(path: databaseURL.path, configuration: config)
        self.dbPool = pool

        try Self.migrator.migrate(pool)

        Self.logger.info("Database ready at \(databaseURL.path, privacy: .public)")
    }

    // MARK: - File location

    static func defaultDatabaseURL() throws -> URL {
        let fm = FileManager.default
        let appSupport = try fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("WorkFlow", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("workflow.sqlite")
    }

    // MARK: - Migrations

    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()

        #if DEBUG
        m.eraseDatabaseOnSchemaChange = true
        #endif

        m.registerMigration("v1_focusEvent") { db in
            try db.create(table: "focusEvent") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("timestamp", .datetime).notNull().indexed()
                t.column("bundleIdentifier", .text).notNull()
                t.column("appName", .text).notNull()
                t.column("windowTitle", .text)
                t.column("browserURL", .text)
                t.column("duration", .double)
                t.column("category", .text)
            }
        }

        // Phase 6: per-event project / context label populated by the
        // `RuleSet` regex engine ("anurag5398/mcTracker", "Xcode workspace",
        // "Stack Overflow", …). Nullable; existing rows get NULL.
        m.registerMigration("v2_addProject") { db in
            try db.alter(table: "focusEvent") { t in
                t.add(column: "project", .text)
            }
        }

        // Phase 7: multi-dimensional tagging — `platform` (IDE / tool /
        // browser) and `language` (programming language inferred from file
        // extension or rule capture). Both nullable; existing rows get NULL.
        m.registerMigration("v3_addPlatformLanguage") { db in
            try db.alter(table: "focusEvent") { t in
                t.add(column: "platform", .text)
                t.add(column: "language", .text)
            }
        }

        return m
    }

    // MARK: - User edits

    /// Updates the editable fields of a single event. Used by the in-app
    /// event editor to let users hand-correct a wrong tag. Only the four
    /// human-meaningful columns are exposed; immutable provenance fields
    /// (timestamp, bundleIdentifier, …) are intentionally not editable.
    func updateEventTags(id: Int64,
                         category: String?,
                         project: String?,
                         platform: String?,
                         language: String?) throws {
        try dbPool.write { db in
            try db.execute(
                sql: """
                UPDATE focusEvent
                   SET category = ?, project = ?, platform = ?, language = ?
                 WHERE id = ?
                """,
                arguments: [category, project, platform, language, id]
            )
        }
    }

    /// Re-applies the current `RuleSet` to every event in the database.
    /// Used by the "Replay rules over history" button in the Rules pane —
    /// after the user adds a new rule, this backfills historical events so
    /// charts reflect the new tagging immediately.
    ///
    /// Returns the number of events whose tags actually changed.
    ///
    /// Limitation: only the *base domain* is stored in `browserURL`, so
    /// rules that depend on URL path / query won't fire for historical
    /// data. They still apply to all future events.
    func replayRulesOverHistory(_ ruleSet: RuleSet) throws -> Int {
        var changed = 0
        try dbPool.write { db in
            let events = try FocusEvent.fetchAll(db)
            for var event in events {
                let outcome = ruleSet.evaluate(
                    bundleIdentifier: event.bundleIdentifier,
                    appName: event.appName,
                    windowTitle: event.windowTitle,
                    url: event.browserURL,        // already normalised to base domain
                    baseDomain: event.browserURL
                )
                var dirty = false
                if let cat = outcome?.category, cat != event.category {
                    event.category = cat; dirty = true
                }
                if let proj = outcome?.project, proj != event.project {
                    event.project = proj; dirty = true
                }
                if let plat = outcome?.platform, plat != event.platform {
                    event.platform = plat; dirty = true
                }
                if let rawLang = outcome?.language,
                   let lang = LanguageInferencer.normalize(rawLang),
                   lang != event.language {
                    event.language = lang; dirty = true
                }
                // Inference fallbacks for events that still have empty fields.
                if event.language == nil,
                   let lang = LanguageInferencer.language(from: event.windowTitle) {
                    event.language = lang; dirty = true
                }
                if event.platform == nil {
                    event.platform = event.appName; dirty = true
                }
                if dirty {
                    try event.update(db)
                    changed += 1
                }
            }
        }
        return changed
    }
}
