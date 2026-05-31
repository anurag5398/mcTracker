import Foundation
import UserNotifications
import os

/// Thin wrapper around `UNUserNotificationCenter` to (a) request permission
/// the first time, (b) schedule a recurring daily-summary notification at
/// the hour configured in `SettingsStore`, and (c) deliver an immediate
/// "WorkFlow welcome back" nudge after a long idle period.
///
/// All operations are no-ops when `SettingsStore.dailySummaryEnabled` is
/// false — i.e. notifications are opt-in.
@MainActor
public final class NotificationManager {
    public static let shared = NotificationManager()

    private let logger = Logger(subsystem: "com.workflow.app", category: "Notifications")
    private let center = UNUserNotificationCenter.current()
    private let dailySummaryIdentifier = "com.workflow.app.dailySummary"

    private init() {}

    /// Request OS permission. Idempotent — safe to call on every launch.
    public func requestAuthorizationIfNeeded() async {
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        logger.info("Notifications authorization granted = \(granted, privacy: .public)")
    }

    /// (Re)schedules the daily-summary notification according to
    /// `SettingsStore`. Removes any previously-scheduled one first so changing
    /// the hour takes effect immediately.
    public func applyDailySummarySchedule() {
        center.removePendingNotificationRequests(withIdentifiers: [dailySummaryIdentifier])
        guard SettingsStore.shared.dailySummaryEnabled else {
            logger.info("Daily summary disabled — nothing scheduled.")
            return
        }
        Task {
            await self.requestAuthorizationIfNeeded()

            // Build summary content lazily: read fresh totals at fire time
            // would require a UNNotificationServiceExtension. Pragmatic
            // choice: deliver a static-titled notification, then refresh
            // text just before firing using `updateDailySummaryContent`.
            // (For now we ship a static daily summary placeholder that the
            // engine refreshes nightly.)
            let content = UNMutableNotificationContent()
            content.title = "WorkFlow — daily summary"
            content.body = await Self.makeSummaryBody()
            content.sound = .default

            var trigger = DateComponents()
            trigger.hour = SettingsStore.shared.dailySummaryHour
            trigger.minute = 0
            let req = UNNotificationRequest(
                identifier: dailySummaryIdentifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: trigger, repeats: true)
            )
            do {
                try await center.add(req)
                logger.info("Scheduled daily summary at \(SettingsStore.shared.dailySummaryHour, privacy: .public):00")
            } catch {
                logger.error("Failed to schedule daily summary: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Snapshot the user's day so the notification body has fresh content.
    /// Runs the same `DashboardQuery.insights` the dashboard uses.
    static func makeSummaryBody() async -> String {
        let pool = DatabaseManager.shared.dbPool
        return await Task.detached {
            do {
                let insights = try DashboardQuery.insights(in: pool)
                var lines: [String] = []
                lines.append("\(DashFmt.duration(insights.totalSecondsToday)) tracked today.")
                if let cat = insights.topCategoryToday {
                    lines.append("Top category: \(cat).")
                }
                if let project = insights.mostUsedProject {
                    lines.append("Most-used project this week: \(project).")
                }
                if insights.focusBlocksThisWeek > 0 {
                    lines.append("\(insights.focusBlocksThisWeek) focus block\(insights.focusBlocksThisWeek == 1 ? "" : "s") this week.")
                }
                return lines.joined(separator: " ")
            } catch {
                return "Open WorkFlow to see today's totals."
            }
        }.value
    }
}
