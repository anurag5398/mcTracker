import ApplicationServices
import Foundation

/// Observes micro-level window focus shifts inside a single application
/// via `AXObserverCreate` + `kAXFocusedWindowChangedNotification`.
///
/// Lifecycle: create → call `start()` → callback closure fires on the main
/// run loop until `stop()` is called or the observer is deallocated.
final class WindowObserver {
    enum WindowObserverError: Error {
        case observerCreationFailed(AXError)
        case notificationAttachFailed(AXError)
    }

    private let pid: pid_t
    private let onFocusChange: () -> Void

    private var observer: AXObserver?

    init(pid: pid_t, onFocusChange: @escaping () -> Void) {
        self.pid = pid
        self.onFocusChange = onFocusChange
    }

    func start() throws {
        var observerRef: AXObserver?
        let createStatus = AXObserverCreate(pid, Self.callback, &observerRef)
        guard createStatus == .success, let observer = observerRef else {
            throw WindowObserverError.observerCreationFailed(createStatus)
        }

        let appElement = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let attachStatus = AXObserverAddNotification(
            observer,
            appElement,
            kAXFocusedWindowChangedNotification as CFString,
            refcon
        )
        guard attachStatus == .success else {
            throw WindowObserverError.notificationAttachFailed(attachStatus)
        }

        CFRunLoopAddSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(observer),
            .defaultMode
        )

        self.observer = observer
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(
                CFRunLoopGetMain(),
                AXObserverGetRunLoopSource(observer),
                .defaultMode
            )
        }
        observer = nil
    }

    deinit { stop() }

    // MARK: - C trampoline

    private static let callback: AXObserverCallback = { _, _, _, refcon in
        guard let refcon else { return }
        let observer = Unmanaged<WindowObserver>.fromOpaque(refcon).takeUnretainedValue()
        observer.onFocusChange()
    }
}
