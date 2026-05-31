import Combine
import Foundation
import SwiftUI

/// Persisted user preferences. Backed by `UserDefaults` so changes are
/// instant across views (any `@AppStorage` reader updates), and survive
/// app restarts.
///
/// Other layers read these values via `SettingsStore.shared` and react to
/// `objectWillChange` if they need to re-arm timers (e.g. `IdleDetector`
/// re-arms when `idleThresholdMinutes` changes).
public final class SettingsStore: ObservableObject, @unchecked Sendable {
    public static let shared = SettingsStore()

    // MARK: - Idle / focus tuning

    @AppStorage("idleThresholdMinutes") public var idleThresholdMinutes: Int = 5 {
        didSet { objectWillChange.send(); applyIdleSettings() }
    }
    @AppStorage("focusBlockMinMinutes") public var focusBlockMinMinutes: Int = 25 {
        didSet { objectWillChange.send() }
    }

    // MARK: - Daily goals (in hours; 0 = no goal)

    @AppStorage("goalCodingHours")        public var goalCodingHours: Double = 4 {
        didSet { objectWillChange.send() }
    }
    @AppStorage("goalCommunicationHours") public var goalCommunicationHours: Double = 2 {
        didSet { objectWillChange.send() }
    }
    @AppStorage("goalBrowsingHoursMax")   public var goalBrowsingHoursMax: Double = 1 {
        didSet { objectWillChange.send() }
    }

    // MARK: - Workday window (for "peak hour"–style insights)

    @AppStorage("workdayStartHour") public var workdayStartHour: Int = 9 {
        didSet { objectWillChange.send() }
    }
    @AppStorage("workdayEndHour")   public var workdayEndHour: Int   = 19 {
        didSet { objectWillChange.send() }
    }

    // MARK: - Notifications

    @AppStorage("dailySummaryEnabled") public var dailySummaryEnabled: Bool = false {
        didSet { objectWillChange.send(); applyNotificationSettings() }
    }
    @AppStorage("dailySummaryHour")    public var dailySummaryHour: Int = 18 {
        didSet { objectWillChange.send(); applyNotificationSettings() }
    }

    // MARK: - First launch / onboarding

    @AppStorage("hasCompletedOnboarding") public var hasCompletedOnboarding: Bool = false {
        didSet { objectWillChange.send() }
    }

    // MARK: - Live hooks (set by app layer on launch)

    /// Called whenever idle settings change — used by `IdleDetector` to
    /// re-arm its threshold without an app restart.
    public var onIdleSettingsChanged: (() -> Void)?
    /// Called whenever notification settings change — used by
    /// `NotificationManager` to schedule / unschedule.
    public var onNotificationSettingsChanged: (() -> Void)?

    private init() {}

    private func applyIdleSettings() {
        onIdleSettingsChanged?()
    }
    private func applyNotificationSettings() {
        onNotificationSettingsChanged?()
    }

    // MARK: - Derived seconds for downstream use

    public var idleThresholdSeconds: TimeInterval { TimeInterval(idleThresholdMinutes * 60) }
    public var focusBlockMinSeconds: TimeInterval { TimeInterval(focusBlockMinMinutes * 60) }
}
