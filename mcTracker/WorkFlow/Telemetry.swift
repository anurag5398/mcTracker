import Foundation

/// One immutable snapshot of "what app and window the user is looking at,
/// right now". Produced by `AccessibilityExtractor`, consumed by
/// `FocusTracker`. Keeping this a plain value type means the tracker
/// has no AppKit / ApplicationServices dependency and is fully unit-testable.
public struct Telemetry: Equatable, Hashable {
    public let bundleIdentifier: String
    public let appName: String
    public let windowTitle: String?
    public let browserURL: String?
    public let timestamp: Date

    public init(bundleIdentifier: String,
                appName: String,
                windowTitle: String?,
                browserURL: String?,
                timestamp: Date) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.windowTitle = windowTitle
        self.browserURL = browserURL
        self.timestamp = timestamp
    }
}
