import AppKit
import ApplicationServices
import Foundation

/// Pulls window-title and (for browsers) URL telemetry from a running
/// application using the C-level Accessibility API.
///
/// AX calls cross a Mach boundary into the target process and can be slow
/// or hang on an unresponsive app; callers must dispatch from a background
/// queue (see `TelemetryEngine`).
final class AccessibilityExtractor {
    /// Maximum AX-tree depth searched when looking for `kAXURLAttribute`
    /// inside a browser window. 10 reliably covers Safari/Chrome/Edge/Arc
    /// in practice without risking pathological traversal cost on apps
    /// that expose deep accessibility trees.
    static let urlSearchMaxDepth = 10

    static let browserBundleIdentifiers: Set<String> = [
        "com.apple.Safari",
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser", // Arc
        "org.mozilla.firefox",
        "com.brave.Browser",
        "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi",
    ]

    /// Primitive-typed entry point — Sendable so it crosses queue hops cleanly.
    /// Callers snapshot pid / bundleId / appName from the (non-Sendable)
    /// `NSRunningApplication` on the main actor first.
    func extract(pid: pid_t, bundleIdentifier: String, appName: String) -> Telemetry {
        let appElement = AXUIElementCreateApplication(pid)
        let focusedWindow = Self.focusedWindow(of: appElement)
        let windowTitle = focusedWindow.flatMap { Self.title(of: $0) }
        let url: String? = {
            guard
                Self.browserBundleIdentifiers.contains(bundleIdentifier),
                let window = focusedWindow
            else { return nil }
            return Self.url(in: window)
        }()

        return Telemetry(
            bundleIdentifier: bundleIdentifier,
            appName: appName,
            windowTitle: windowTitle,
            browserURL: url,
            timestamp: Date()
        )
    }

    func extract(for app: NSRunningApplication) -> Telemetry {
        let pid = app.processIdentifier
        let bundleId = app.bundleIdentifier ?? ""
        let appName = app.localizedName ?? bundleId
        return extract(pid: pid, bundleIdentifier: bundleId, appName: appName)
    }

    // MARK: - AX primitives

    static func focusedWindow(of appElement: AXUIElement) -> AXUIElement? {
        guard let raw = copyAttribute(appElement, kAXFocusedWindowAttribute) else {
            return nil
        }
        guard CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    static func title(of element: AXUIElement) -> String? {
        copyAttribute(element, kAXTitleAttribute) as? String
    }

    static func url(in window: AXUIElement) -> String? {
        AXTraversal.findFirst(
            root: window,
            maxDepth: urlSearchMaxDepth,
            children: Self.children(of:),
            value: Self.urlValue(of:)
        )
    }

    static func children(of element: AXUIElement) -> [AXUIElement] {
        guard let raw = copyAttribute(element, kAXChildrenAttribute),
              let array = raw as? [AXUIElement] else {
            return []
        }
        return array
    }

    static func urlValue(of element: AXUIElement) -> String? {
        guard let raw = copyAttribute(element, kAXURLAttribute) else { return nil }
        if let url = raw as? URL { return url.absoluteString }
        if let str = raw as? String { return str }
        return nil
    }

    private static func copyAttribute(_ element: AXUIElement, _ attr: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(element, attr as CFString, &value)
        return status == .success ? value : nil
    }
}
