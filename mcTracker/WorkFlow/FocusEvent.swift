import Foundation
import GRDB

struct FocusEvent: Codable, Identifiable, Hashable, Equatable {
    var id: Int64?
    var timestamp: Date
    var bundleIdentifier: String
    var appName: String
    var windowTitle: String?
    var browserURL: String?
    var duration: Double?
    var category: String?
    /// Extracted free-form project identifier (e.g. `anurag5398/mcTracker`,
    /// `WorkFlow.xcworkspace`). Populated by the `RuleSet` regex engine
    /// during write. Null when no rule yields a project.
    var project: String?
    /// Tool / IDE / shell the event happened in, normalised from bundle
    /// identifier or app name (e.g. `Xcode`, `IntelliJ IDEA`, `VS Code`,
    /// `Cursor`, `iTerm2`, `Google Chrome`). Pre-computed so the dashboard
    /// can aggregate "time per IDE".
    var platform: String?
    /// Programming language inferred from the window title's file
    /// extension (e.g. `Swift`, `Kotlin`, `TypeScript`). Null when no
    /// recognisable extension is found or when the app isn't a code editor.
    var language: String?
}

extension FocusEvent: FetchableRecord, MutablePersistableRecord {
    static let databaseTableName = "focusEvent"

    enum Columns {
        static let id = Column(CodingKeys.id)
        static let timestamp = Column(CodingKeys.timestamp)
        static let bundleIdentifier = Column(CodingKeys.bundleIdentifier)
        static let appName = Column(CodingKeys.appName)
        static let windowTitle = Column(CodingKeys.windowTitle)
        static let browserURL = Column(CodingKeys.browserURL)
        static let duration = Column(CodingKeys.duration)
        static let category = Column(CodingKeys.category)
        static let project = Column(CodingKeys.project)
        static let platform = Column(CodingKeys.platform)
        static let language = Column(CodingKeys.language)
    }

    mutating func didInsert(_ inserted: InsertionSuccess) {
        id = inserted.rowID
    }
}
