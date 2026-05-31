import AppKit
import ApplicationServices
import Combine
import Foundation

@MainActor
public final class SecurityManager: ObservableObject {
    @Published public private(set) var isTrusted: Bool

    public init() {
        self.isTrusted = AXIsProcessTrusted()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive(_:)),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    /// Prompts the user for Accessibility permissions via the standard
    /// TCC dialog. Returns immediately; the dialog itself is non-blocking.
    public func requestAccessibilityPermissions() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [promptKey: true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        self.isTrusted = trusted
    }

    /// Re-reads the current trust status without prompting. The TCC system
    /// does not deliver a notification when access is granted, so callers
    /// invoke this on user-driven events (popover open, app activation).
    public func refreshStatus() {
        self.isTrusted = AXIsProcessTrusted()
    }

    /// Deep-links to the Accessibility pane in System Settings.
    public func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func applicationDidBecomeActive(_ notification: Notification) {
        refreshStatus()
    }
}
