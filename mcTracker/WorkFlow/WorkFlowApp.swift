import SwiftUI
import AppKit
import WorkFlowCore

@main
struct WorkFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var securityManager = SecurityManager()
    @StateObject private var settings = SettingsStore.shared

    var body: some Scene {
        MenuBarExtra("WorkFlow", systemImage: "chart.bar.xaxis") {
            ContentView()
                .environmentObject(securityManager)
                .environmentObject(appDelegate.engine)
        }
        .menuBarExtraStyle(.window)

        Window("WorkFlow", id: "dashboard") {
            FullDashboardWindow()
                .environmentObject(securityManager)
                .environmentObject(appDelegate.engine)
                .frame(minWidth: 1040, minHeight: 640)
                .sheet(isPresented: Binding(
                    get: { !settings.hasCompletedOnboarding },
                    set: { settings.hasCompletedOnboarding = !$0 }
                )) {
                    OnboardingView().environmentObject(securityManager)
                }
        }
        .defaultSize(width: 1100, height: 720)
        .windowResizability(.contentMinSize)

        // Native macOS Settings window (⌘,)
        Settings {
            SettingsWindowView()
        }
    }
}

/// Hooks app lifecycle so the telemetry engine starts when the menu bar
/// extra finishes launching and stops cleanly on quit. `@MainActor` because
/// `TelemetryEngine` is main-actor-isolated; `NSApplicationDelegate` methods
/// are all dispatched on the main thread, so this matches reality.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let engine = TelemetryEngine()

    func applicationDidFinishLaunching(_ notification: Notification) {
        engine.start()

        // Live-react to Settings changes — no app restart needed.
        SettingsStore.shared.onIdleSettingsChanged = {
            // IdleDetector reads `thresholdSeconds` lazily on every tick,
            // so this hook is just an extension point for future bookkeeping.
        }
        SettingsStore.shared.onNotificationSettingsChanged = {
            NotificationManager.shared.applyDailySummarySchedule()
        }
        NotificationManager.shared.applyDailySummarySchedule()
    }

    func applicationWillTerminate(_ notification: Notification) {
        engine.stop()
    }
}
