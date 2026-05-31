import AppKit
import Foundation

/// Observes macro-level app switches via `NSWorkspace.didActivateApplicationNotification`.
/// Event-driven only — no polling.
final class WorkspaceMonitor {
    private let onChange: (NSRunningApplication) -> Void
    private var token: NSObjectProtocol?

    init(onChange: @escaping (NSRunningApplication) -> Void) {
        self.onChange = onChange
    }

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        token = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                    as? NSRunningApplication else { return }
            self?.onChange(app)
        }
    }

    func stop() {
        if let token {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
        }
        token = nil
    }

    deinit { stop() }
}
