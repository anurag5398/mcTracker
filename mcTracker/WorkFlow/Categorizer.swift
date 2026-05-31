import Foundation

/// Static category labels persisted in `FocusEvent.category`.
enum Category: String, CaseIterable {
    case coding = "Coding"
    case communication = "Communication"
    case browsing = "Browsing"
    case uncategorized = "Uncategorized"
}

/// Pure mapping from `(bundleIdentifier, appName, browserDomain)` to a
/// `Category` label. Stateless; safe to call from any thread.
///
/// Resolution order:
///   1. **Browser domain** wins when set, because the user's actual
///      activity (e.g., reading GitHub) is more informative than the
///      browser shell rendering it.
///   2. **Bundle identifier** match against the curated sets below.
///   3. **App name** (case-insensitive) fallback, for cases where the
///      design doc lists app names without canonical bundle IDs.
///   4. **Uncategorized** otherwise.
enum Categorizer {
    static let codingBundleIdentifiers: Set<String> = [
        "com.apple.dt.Xcode",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.apple.Terminal",
        "com.googlecode.iterm2",
    ]

    static let communicationBundleIdentifiers: Set<String> = [
        "com.tinyspeck.slackmacgap",
        "us.zoom.xos",
        "com.microsoft.teams",
        "com.microsoft.teams2",
        "com.apple.mail",
    ]

    static let codingAppNamesLowercased: Set<String> = [
        "xcode", "visual studio code", "code", "cursor",
        "terminal", "iterm", "iterm2",
    ]

    static let communicationAppNamesLowercased: Set<String> = [
        "slack", "zoom", "zoom.us",
        "microsoft teams", "teams", "mail",
    ]

    static let codingDomains: Set<String> = [
        "github.com",
        "stackoverflow.com",
    ]

    static let browsingDomains: Set<String> = [
        "reddit.com",
        "youtube.com",
        "twitter.com",
        "x.com",
    ]

    static func categorize(bundleIdentifier: String,
                           appName: String,
                           browserDomain: String?) -> String {
        if let d = browserDomain?.lowercased(), !d.isEmpty {
            if codingDomains.contains(d) { return Category.coding.rawValue }
            if browsingDomains.contains(d) { return Category.browsing.rawValue }
        }

        if codingBundleIdentifiers.contains(bundleIdentifier) {
            return Category.coding.rawValue
        }
        if communicationBundleIdentifiers.contains(bundleIdentifier) {
            return Category.communication.rawValue
        }

        let nameLower = appName.lowercased()
        if codingAppNamesLowercased.contains(nameLower) {
            return Category.coding.rawValue
        }
        if communicationAppNamesLowercased.contains(nameLower) {
            return Category.communication.rawValue
        }

        return Category.uncategorized.rawValue
    }
}
