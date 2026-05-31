import AppKit
import Combine
import Foundation
import os

/// Ties the OS-level event sources (`WorkspaceMonitor`, `WindowObserver`)
/// to the extractor and the `FocusTracker`. Owns the only background queue
/// on which AX calls run; never blocks the main thread.
///
/// Published `currentTelemetry` is updated on the main actor so dashboard
/// views can bind to it directly.
@MainActor
public final class TelemetryEngine: ObservableObject {
    @Published public private(set) var currentTelemetry: Telemetry?
    @Published public private(set) var isRunning: Bool = false

    private let extractor: AccessibilityExtractor
    private let tracker: FocusTracker
    private let extractionQueue = DispatchQueue(
        label: "com.workflow.telemetry-extract",
        qos: .utility
    )

    private var workspaceMonitor: WorkspaceMonitor?
    private var windowObserver: WindowObserver?

    private static let logger = Logger(subsystem: "com.workflow.app", category: "TelemetryEngine")

    public convenience init() {
        self.init(database: .shared)
    }

    init(database: DatabaseManager) {
        self.extractor = AccessibilityExtractor()
        self.tracker = FocusTracker(database: database)

        // Phase 4+6 pipeline:
        //   1. `enrich`         normalises browserURL down to its base domain
        //                       so the schema's `browserURL` column stays
        //                       aggregation-friendly.
        //   2. `deriveCategory` runs the regex `RuleSet` first; if no rule
        //                       supplies a category we fall back to the
        //                       static `Categorizer` map.
        //   3. `deriveProject`  runs the same `RuleSet` and emits a
        //                       free-form project label like
        //                       `anurag5398/mcTracker` when the regex
        //                       captured one.
        //
        // The original (pre-normalisation) URL is preserved in
        // `originalURL` because `urlRegex` rules want to see the full path,
        // not just the host.
        //
        // RulesStore is read on every event so user edits to rules.json
        // (or via the Rules pane) take effect immediately, no app restart.
        let originalURLByTimestamp = NSCache<NSDate, NSString>()

        self.tracker.enrich = { telemetry in
            if let raw = telemetry.browserURL, !raw.isEmpty {
                originalURLByTimestamp.setObject(raw as NSString, forKey: telemetry.timestamp as NSDate)
            }
            return Telemetry(
                bundleIdentifier: telemetry.bundleIdentifier,
                appName: telemetry.appName,
                windowTitle: telemetry.windowTitle,
                browserURL: URLNormalizer.baseDomain(from: telemetry.browserURL),
                timestamp: telemetry.timestamp
            )
        }
        self.tracker.deriveCategory = { telemetry in
            let originalURL = originalURLByTimestamp.object(forKey: telemetry.timestamp as NSDate) as String?
            if let outcome = RulesStore.shared.current.evaluate(
                bundleIdentifier: telemetry.bundleIdentifier,
                appName: telemetry.appName,
                windowTitle: telemetry.windowTitle,
                url: originalURL,
                baseDomain: telemetry.browserURL
            ), let cat = outcome.category {
                return cat
            }
            return Categorizer.categorize(
                bundleIdentifier: telemetry.bundleIdentifier,
                appName: telemetry.appName,
                browserDomain: telemetry.browserURL
            )
        }
        self.tracker.deriveProject = { telemetry in
            let originalURL = originalURLByTimestamp.object(forKey: telemetry.timestamp as NSDate) as String?
            let outcome = RulesStore.shared.current.evaluate(
                bundleIdentifier: telemetry.bundleIdentifier,
                appName: telemetry.appName,
                windowTitle: telemetry.windowTitle,
                url: originalURL,
                baseDomain: telemetry.browserURL
            )
            return outcome?.project
        }
        self.tracker.derivePlatform = { telemetry in
            let originalURL = originalURLByTimestamp.object(forKey: telemetry.timestamp as NSDate) as String?
            let outcome = RulesStore.shared.current.evaluate(
                bundleIdentifier: telemetry.bundleIdentifier,
                appName: telemetry.appName,
                windowTitle: telemetry.windowTitle,
                url: originalURL,
                baseDomain: telemetry.browserURL
            )
            // Fall back to the app's display name when no rule supplies a
            // platform — that way every event has *some* platform value.
            return outcome?.platform ?? telemetry.appName
        }
        self.tracker.deriveLanguage = { telemetry in
            let originalURL = originalURLByTimestamp.object(forKey: telemetry.timestamp as NSDate) as String?
            let outcome = RulesStore.shared.current.evaluate(
                bundleIdentifier: telemetry.bundleIdentifier,
                appName: telemetry.appName,
                windowTitle: telemetry.windowTitle,
                url: originalURL,
                baseDomain: telemetry.browserURL
            )
            // Evict the URL cache here — this hook fires last in the chain.
            originalURLByTimestamp.removeObject(forKey: telemetry.timestamp as NSDate)
            // Prefer rule-supplied language; otherwise fall back to the
            // file-extension scanner on the window title. Normalize the
            // result so raw extension captures ("swift", "kt") become the
            // display name ("Swift", "Kotlin").
            let raw = outcome?.language ?? LanguageInferencer.language(from: telemetry.windowTitle)
            return LanguageInferencer.normalize(raw)
        }
    }

    public func start() {
        guard !isRunning else { return }
        isRunning = true

        // Snapshot the currently active app so we don't miss the first interval.
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            handle(app: frontmost)
            attachWindowObserver(for: frontmost)
        }

        let monitor = WorkspaceMonitor { [weak self] app in
            Task { @MainActor in
                self?.handle(app: app)
                self?.attachWindowObserver(for: app)
            }
        }
        monitor.start()
        workspaceMonitor = monitor

        // Idle detection: clamp duration of the currently-focused event if
        // the user goes AFK so meetings / lunch don't get attributed to
        // whatever window happened to be frontmost.
        let detector = IdleDetector.shared
        detector.onIdleStart = { [weak self] startedAt in
            self?.tracker.markIdle(at: startedAt)
        }
        detector.start()

        Self.logger.info("TelemetryEngine started")
    }

    public func stop() {
        guard isRunning else { return }
        workspaceMonitor?.stop()
        workspaceMonitor = nil
        windowObserver?.stop()
        windowObserver = nil
        IdleDetector.shared.stop()
        isRunning = false
        Self.logger.info("TelemetryEngine stopped")
    }

    // MARK: - Internals

    private func handle(app: NSRunningApplication) {
        // Snapshot Sendable primitives on main; cross the queue hop with them.
        let pid = app.processIdentifier
        let bundleId = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? bundleId

        extractionQueue.async { [weak self] in
            guard let self else { return }
            let telemetry = self.extractor.extract(
                pid: pid,
                bundleIdentifier: bundleId,
                appName: appName
            )
            self.tracker.record(telemetry)
            Task { @MainActor [weak self] in
                self?.currentTelemetry = telemetry
            }
        }
    }

    private func attachWindowObserver(for app: NSRunningApplication) {
        windowObserver?.stop()
        let pid = app.processIdentifier
        let observer = WindowObserver(pid: pid) { [weak self] in
            // Callback fires on the main run loop; bounce work off it.
            guard let runningApp = NSRunningApplication(processIdentifier: pid) else { return }
            Task { @MainActor in
                self?.handle(app: runningApp)
            }
        }
        do {
            try observer.start()
            windowObserver = observer
        } catch {
            Self.logger.notice("WindowObserver attach failed for pid \(pid): \(String(describing: error), privacy: .public)")
            windowObserver = nil
        }
    }
}
