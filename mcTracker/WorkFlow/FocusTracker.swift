import Foundation
import GRDB
import os

/// Owns the "what's currently focused" state machine.
///
/// On every incoming `Telemetry`:
///   1. If a previous event exists, compute its `duration` as
///      `telemetry.timestamp - previous.timestamp` and write it back.
///   2. Insert the new telemetry as a fresh `focusEvent` row.
///   3. Remember the new row as "previous" for the next call.
///
/// All mutation runs on a single serial queue so the previous-event
/// reference is race-free even under bursts of focus-change events.
final class FocusTracker {
    private let database: DatabaseManager
    private let queue: DispatchQueue
    private static let logger = Logger(subsystem: "com.workflow.app", category: "FocusTracker")

    /// Optional normalisation of the inbound `Telemetry` (URL → base domain,
    /// etc.) before persistence. Defaults to identity so Phase 3 tests can
    /// ignore it.
    var enrich: (Telemetry) -> Telemetry = { $0 }
    /// Derives the `category` column from the enriched telemetry.
    /// Returns nil if no category should be set.
    var deriveCategory: (Telemetry) -> String? = { _ in nil }
    /// Derives the `project` column from the enriched telemetry
    /// (typically via `RuleSet.evaluate`). Returns nil for events without a
    /// recognised project context.
    var deriveProject: (Telemetry) -> String? = { _ in nil }
    /// Derives the `platform` column (e.g. "Xcode", "IntelliJ IDEA", "VS Code")
    /// from the enriched telemetry. Typically rule-based.
    var derivePlatform: (Telemetry) -> String? = { _ in nil }
    /// Derives the `language` column (e.g. "Swift", "Kotlin"). Rules first,
    /// then file-extension inference as fallback.
    var deriveLanguage: (Telemetry) -> String? = { _ in nil }

    private var lastEventID: Int64?
    private var lastTimestamp: Date?
    /// Set by `markIdle` when the IdleDetector decides the user has been
    /// AFK long enough. The very next `_record` call clamps the
    /// previous event's `duration` to end at this moment instead of `now`,
    /// then clears the deadline. This prevents lunch / sleep / meetings
    /// from inflating whichever app happened to be focused at the time.
    private var idleDeadline: Date?

    init(database: DatabaseManager,
         queue: DispatchQueue = DispatchQueue(label: "com.workflow.focus-tracker")) {
        self.database = database
        self.queue = queue
    }

    /// Production entry point. Hands off to the serial queue and returns.
    func record(_ telemetry: Telemetry) {
        queue.async { [weak self] in
            self?._record(telemetry)
        }
    }

    /// Block the caller until pending `record` work has been processed.
    /// Tests use this to make assertions deterministic.
    func drain() {
        queue.sync {}
    }

    /// Marks the current event's "end" as `time`, so the next focus shift
    /// will compute the previous duration up to `time` rather than wall-clock
    /// now. Called by `IdleDetector` when the user goes AFK.
    func markIdle(at time: Date) {
        queue.async { [weak self] in
            self?.idleDeadline = time
        }
    }

    /// Synchronous variant used by tests. **Must not** be called concurrently
    /// with `record(_:)` on the same instance.
    func recordSync(_ telemetry: Telemetry) {
        _record(telemetry)
    }

    private func _record(_ telemetry: Telemetry) {
        let enriched = enrich(telemetry)
        let category = deriveCategory(enriched)
        let project = deriveProject(enriched)
        let platform = derivePlatform(enriched)
        let language = deriveLanguage(enriched)
        let now = enriched.timestamp
        let previousID = lastEventID
        let previousTimestamp = lastTimestamp

        var event = FocusEvent(
            id: nil,
            timestamp: now,
            bundleIdentifier: enriched.bundleIdentifier,
            appName: enriched.appName,
            windowTitle: enriched.windowTitle,
            browserURL: enriched.browserURL,
            duration: nil,
            category: category,
            project: project,
            platform: platform,
            language: language
        )

        // Cap the previous event's duration at `idleDeadline` when we have one,
        // then clear it so the next record uses wall-clock time again.
        let priorIdleDeadline = idleDeadline
        idleDeadline = nil

        do {
            try database.dbPool.write { db in
                if let prevID = previousID, let prevTs = previousTimestamp {
                    let endTime = priorIdleDeadline ?? now
                    let duration = max(0, endTime.timeIntervalSince(prevTs))
                    try db.execute(
                        sql: "UPDATE focusEvent SET duration = ? WHERE id = ?",
                        arguments: [duration, prevID]
                    )
                }
                try event.insert(db)
            }
            lastEventID = event.id
            lastTimestamp = now
        } catch {
            Self.logger.error("FocusTracker write failed: \(error.localizedDescription, privacy: .public)")
        }
    }
}
