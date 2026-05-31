import Foundation
import os

// MARK: - Public types

/// Outcome of a successful rule match.
public struct RuleOutcome: Equatable {
    public let category: String?
    /// Free-form project / context label, e.g. "anurag5398/mcTracker",
    /// "WorkFlow.xcworkspace", "Stack Overflow".
    public let project: String?
    /// IDE / tool / shell name, e.g. "Xcode", "IntelliJ IDEA", "VS Code".
    public let platform: String?
    /// Programming language, e.g. "Swift", "Kotlin", "TypeScript".
    public let language: String?

    public init(category: String? = nil,
                project: String? = nil,
                platform: String? = nil,
                language: String? = nil) {
        self.category = category
        self.project = project
        self.platform = platform
        self.language = language
    }
}

/// One categorisation rule. The first rule in a `RuleSet` whose `when`
/// matches wins. Captured groups from `urlRegex` / `titleRegex` can be
/// referenced as `$0…$9` inside `then.project`.
public struct CategoryRule: Codable, Equatable {
    public var name: String?
    public var when: When
    public var then: Then

    public struct When: Codable, Equatable {
        public var bundleId: String?
        public var appName: String?      // case-insensitive exact match
        public var domain: String?       // exact-match base domain
        public var urlRegex: String?     // applied to the original (pre-normalisation) URL
        public var titleRegex: String?   // applied to the window title

        public init(bundleId: String? = nil,
                    appName: String? = nil,
                    domain: String? = nil,
                    urlRegex: String? = nil,
                    titleRegex: String? = nil) {
            self.bundleId = bundleId
            self.appName = appName
            self.domain = domain
            self.urlRegex = urlRegex
            self.titleRegex = titleRegex
        }
    }

    public struct Then: Codable, Equatable {
        public var category: String?
        public var project: String?      // supports $0…$9 capture interpolation
        public var platform: String?     // supports $0…$9 capture interpolation
        public var language: String?     // supports $0…$9 capture interpolation

        public init(category: String? = nil,
                    project: String? = nil,
                    platform: String? = nil,
                    language: String? = nil) {
            self.category = category
            self.project = project
            self.platform = platform
            self.language = language
        }
    }

    public init(name: String? = nil, when: When, then: Then) {
        self.name = name
        self.when = when
        self.then = then
    }

    /// Returns `RuleOutcome` if every populated `when` field matches the
    /// input, else nil. URL captures take precedence over title captures
    /// when both regexes are set.
    public func evaluate(bundleIdentifier: String,
                         appName: String,
                         windowTitle: String?,
                         url: String?,
                         baseDomain: String?) -> RuleOutcome? {
        if let bid = when.bundleId, bid != bundleIdentifier { return nil }
        if let appN = when.appName, appN.lowercased() != appName.lowercased() { return nil }
        if let dom = when.domain {
            guard let bd = baseDomain, bd.lowercased() == dom.lowercased() else { return nil }
        }

        var captures: [String] = []
        if let pat = when.urlRegex {
            guard let url, let m = Self.match(pat, in: url) else { return nil }
            captures = m
        }
        if let pat = when.titleRegex {
            guard let title = windowTitle, let m = Self.match(pat, in: title) else { return nil }
            if captures.isEmpty { captures = m }
        }

        let project  = then.project.map  { Self.interpolate($0, captures: captures) }
        let platform = then.platform.map { Self.interpolate($0, captures: captures) }
        let language = then.language.map { Self.interpolate($0, captures: captures) }
        return RuleOutcome(
            category: then.category,
            project: project,
            platform: platform,
            language: language
        )
    }

    // MARK: - Regex helpers (internal so tests can exercise them)

    static func match(_ pattern: String, in input: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(input.startIndex..., in: input)
        guard let m = regex.firstMatch(in: input, range: range) else { return nil }
        var out: [String] = []
        for i in 0..<m.numberOfRanges {
            if let r = Range(m.range(at: i), in: input) {
                out.append(String(input[r]))
            } else {
                out.append("")
            }
        }
        return out
    }

    static func interpolate(_ template: String, captures: [String]) -> String {
        var result = template
        // Largest indices first so `$10` etc. wouldn't shadow `$1` if we ever extend.
        for i in stride(from: 9, through: 0, by: -1) where i < captures.count {
            result = result.replacingOccurrences(of: "$\(i)", with: captures[i])
        }
        return result
    }
}

/// Ordered list of rules. First match wins. Use `.default` or compose your
/// own. User-supplied rules can be loaded with `RuleSet.loadCombined()`,
/// which prepends them so they take precedence over the bundled defaults.
public struct RuleSet: Codable, Equatable {
    public var rules: [CategoryRule]

    public init(rules: [CategoryRule]) { self.rules = rules }

    public func evaluate(bundleIdentifier: String,
                         appName: String,
                         windowTitle: String?,
                         url: String?,
                         baseDomain: String?) -> RuleOutcome? {
        for rule in rules {
            if let outcome = rule.evaluate(
                bundleIdentifier: bundleIdentifier,
                appName: appName,
                windowTitle: windowTitle,
                url: url,
                baseDomain: baseDomain
            ) {
                return outcome
            }
        }
        return nil
    }
}

// MARK: - Default rule set

public extension RuleSet {
    /// Built-in rule set covering common dev/comms/browsing patterns. Tries
    /// to extract a meaningful `project` whenever possible:
    /// - GitHub URLs → `org/repo`
    /// - Xcode window titles → workspace/project name
    /// - VSCode / Cursor / JetBrains window titles → workspace name
    /// - Terminal / iTerm window titles → trailing path component
    /// - Stack Overflow → "Stack Overflow"
    /// - YouTube / Reddit / Twitter / X → Browsing, no project
    static let `default` = RuleSet(rules: [
        // ─────────────────────────────────────────────────────────────────
        // SOURCE HOSTS (highest priority — extract org/repo as project)
        // ─────────────────────────────────────────────────────────────────
        // GitHub: extract org/repo
        CategoryRule(
            name: "GitHub repo",
            when: .init(urlRegex: #"^https?://(?:www\.)?github\.com/([^/]+)/([^/?#]+)"#),
            then: .init(category: "Coding", project: "$1/$2", platform: "GitHub")
        ),
        // GitHub Pull Request specifically
        CategoryRule(
            name: "GitHub PR (code review)",
            when: .init(urlRegex: #"^https?://(?:www\.)?github\.com/([^/]+)/([^/]+)/pull/(\d+)"#),
            then: .init(category: "Code Review", project: "$1/$2", platform: "GitHub")
        ),
        // Generic git host fallback (gitlab, bitbucket, codeberg)
        CategoryRule(
            name: "Git host repo",
            when: .init(urlRegex: #"^https?://(?:www\.)?(gitlab|bitbucket|codeberg)\.(?:com|org)/([^/]+)/([^/?#]+)"#),
            then: .init(category: "Coding", project: "$2/$3", platform: "$1")
        ),
        // Stack Overflow
        CategoryRule(
            name: "Stack Overflow",
            when: .init(domain: "stackoverflow.com"),
            then: .init(category: "Coding", project: "Stack Overflow", platform: "Stack Overflow")
        ),
        // ─────────────────────────────────────────────────────────────────
        // ATLASSIAN — Confluence wiki vs. Jira ticketing/planning
        // ─────────────────────────────────────────────────────────────────
        CategoryRule(
            name: "Atlassian Confluence (internal docs)",
            when: .init(urlRegex: #"^https?://[^/]*\.atlassian\.net/wiki(?:/|$|\?)"#),
            then: .init(category: "Reading docs", project: "Confluence", platform: "Confluence")
        ),
        CategoryRule(
            name: "Atlassian Confluence on .com",
            when: .init(urlRegex: #"^https?://[^/]*atlassian\.com/wiki(?:/|$|\?)"#),
            then: .init(category: "Reading docs", project: "Confluence", platform: "Confluence")
        ),
        CategoryRule(
            name: "Atlassian Jira ticket",
            when: .init(urlRegex: #"^https?://[^/]*\.atlassian\.net/browse/([A-Z]+-\d+)"#),
            then: .init(category: "Planning", project: "$1", platform: "Jira")
        ),
        CategoryRule(
            name: "Atlassian Jira project / board",
            when: .init(urlRegex: #"^https?://[^/]*\.atlassian\.net/jira/"#),
            then: .init(category: "Planning", project: "Jira", platform: "Jira")
        ),
        CategoryRule(
            name: "Atlassian Jira on .com",
            when: .init(urlRegex: #"^https?://[^/]*atlassian\.com/jira"#),
            then: .init(category: "Planning", project: "Jira", platform: "Jira")
        ),
        // ─────────────────────────────────────────────────────────────────
        // GOOGLE WORKSPACE — Docs / Sheets / Slides
        // ─────────────────────────────────────────────────────────────────
        CategoryRule(
            name: "Google Doc",
            when: .init(urlRegex: #"^https?://docs\.google\.com/document/"#),
            then: .init(category: "Writing", project: "Google Docs", platform: "Google Docs")
        ),
        CategoryRule(
            name: "Google Sheets",
            when: .init(urlRegex: #"^https?://docs\.google\.com/spreadsheets/"#),
            then: .init(category: "Planning", project: "Google Sheets", platform: "Google Sheets")
        ),
        CategoryRule(
            name: "Google Slides",
            when: .init(urlRegex: #"^https?://docs\.google\.com/presentation/"#),
            then: .init(category: "Writing", project: "Google Slides", platform: "Google Slides")
        ),
        CategoryRule(
            name: "Google Drive",
            when: .init(domain: "drive.google.com"),
            then: .init(category: "Writing", project: "Google Drive", platform: "Google Drive")
        ),
        // ─────────────────────────────────────────────────────────────────
        // AI ASSISTANTS — Gemini / ChatGPT / Claude / Perplexity
        // ─────────────────────────────────────────────────────────────────
        CategoryRule(
            name: "Gemini",
            when: .init(urlRegex: #"^https?://gemini\.google\.com"#),
            then: .init(category: "AI assistant", project: "Gemini", platform: "Gemini")
        ),
        CategoryRule(
            name: "AI Studio (Google)",
            when: .init(urlRegex: #"^https?://aistudio\.google\.com"#),
            then: .init(category: "AI assistant", project: "AI Studio", platform: "Gemini")
        ),
        CategoryRule(
            name: "ChatGPT",
            when: .init(domain: "chatgpt.com"),
            then: .init(category: "AI assistant", project: "ChatGPT", platform: "ChatGPT")
        ),
        CategoryRule(
            name: "ChatGPT (legacy domain)",
            when: .init(urlRegex: #"^https?://chat\.openai\.com"#),
            then: .init(category: "AI assistant", project: "ChatGPT", platform: "ChatGPT")
        ),
        CategoryRule(
            name: "Claude (web)",
            when: .init(domain: "claude.ai"),
            then: .init(category: "AI assistant", project: "Claude", platform: "Claude")
        ),
        CategoryRule(
            name: "Claude desktop app",
            when: .init(bundleId: "com.anthropic.claudefordesktop"),
            then: .init(category: "AI assistant", platform: "Claude")
        ),
        CategoryRule(
            name: "Perplexity",
            when: .init(domain: "perplexity.ai"),
            then: .init(category: "AI assistant", project: "Perplexity", platform: "Perplexity")
        ),
        CategoryRule(
            name: "v0 / Cursor / Lovable web",
            when: .init(urlRegex: #"^https?://(?:www\.)?(v0\.dev|lovable\.dev|cursor\.com)"#),
            then: .init(category: "AI assistant", platform: "$1")
        ),
        // ─────────────────────────────────────────────────────────────────
        // DEV DOCS — vendor docs that should count as coding
        // ─────────────────────────────────────────────────────────────────
        CategoryRule(
            name: "MDN web docs",
            when: .init(domain: "developer.mozilla.org"),
            then: .init(category: "Reading docs", project: "MDN", platform: "MDN")
        ),
        CategoryRule(
            name: "Apple developer",
            when: .init(domain: "developer.apple.com"),
            then: .init(category: "Reading docs", project: "Apple Developer", platform: "Apple Developer")
        ),
        CategoryRule(
            name: "Swift / Swift package index",
            when: .init(urlRegex: #"^https?://(?:www\.)?swift\.org|^https?://(?:www\.)?swiftpackageindex\.com"#),
            then: .init(category: "Reading docs", project: "Swift", platform: "Swift", language: "Swift")
        ),
        CategoryRule(
            name: "npm registry",
            when: .init(domain: "npmjs.com"),
            then: .init(category: "Reading docs", project: "npm", platform: "npm")
        ),
        CategoryRule(
            name: "PyPI",
            when: .init(domain: "pypi.org"),
            then: .init(category: "Reading docs", project: "PyPI", platform: "PyPI")
        ),
        CategoryRule(
            name: "Hugging Face",
            when: .init(domain: "huggingface.co"),
            then: .init(category: "AI assistant", project: "Hugging Face", platform: "Hugging Face")
        ),

        // Xcode: workspace + active filename. Two captures so we can extract
        // the language from the file extension when present.
        //   "WorkFlow — DashboardView.swift"
        //   "WorkFlow"  (no file open)
        CategoryRule(
            name: "Xcode workspace + language",
            when: .init(bundleId: "com.apple.dt.Xcode",
                        titleRegex: #"^([^—]+?)\s+—\s+.+?\.(\w+)\s*$"#),
            then: .init(category: "Coding", project: "$1", platform: "Xcode", language: "$2")
        ),
        // Xcode workspace fallback (no file extension visible)
        CategoryRule(
            name: "Xcode workspace",
            when: .init(bundleId: "com.apple.dt.Xcode",
                        titleRegex: #"^([^—]+?)\s*(?:—|$)"#),
            then: .init(category: "Coding", project: "$1", platform: "Xcode")
        ),
        // VSCode: "file.ext — workspace — Visual Studio Code"
        CategoryRule(
            name: "VSCode workspace + language",
            when: .init(titleRegex: #"\.(\w+)\s+—\s+(.+?)\s+—\s+Visual Studio Code"#),
            then: .init(category: "Coding", project: "$2", platform: "VS Code", language: "$1")
        ),
        CategoryRule(
            name: "VSCode workspace",
            when: .init(titleRegex: #"—\s*(.+?)\s*—\s*Visual Studio Code"#),
            then: .init(category: "Coding", project: "$1", platform: "VS Code")
        ),
        // Cursor: "file.ext — workspace — Cursor"
        CategoryRule(
            name: "Cursor workspace + language",
            when: .init(titleRegex: #"\.(\w+)\s+—\s+(.+?)\s+—\s+Cursor"#),
            then: .init(category: "Coding", project: "$2", platform: "Cursor", language: "$1")
        ),
        CategoryRule(
            name: "Cursor workspace",
            when: .init(titleRegex: #"—\s*(.+?)\s*—\s*Cursor"#),
            then: .init(category: "Coding", project: "$1", platform: "Cursor")
        ),

        // JetBrains family — "ProjectName – filename.ext – IntelliJ IDEA"
        // (note: JetBrains uses en-dash by default, but some configs use other separators)
        CategoryRule(
            name: "IntelliJ IDEA + language",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\.(\w+)\s+[–—-]\s+IntelliJ IDEA"#),
            then: .init(category: "Coding", project: "$1", platform: "IntelliJ IDEA", language: "$2")
        ),
        CategoryRule(
            name: "IntelliJ IDEA",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\s+[–—-]\s+IntelliJ IDEA"#),
            then: .init(category: "Coding", project: "$1", platform: "IntelliJ IDEA")
        ),
        CategoryRule(
            name: "Android Studio + language",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\.(\w+)\s+[–—-]\s+Android Studio"#),
            then: .init(category: "Coding", project: "$1", platform: "Android Studio", language: "$2")
        ),
        CategoryRule(
            name: "Android Studio",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\s+[–—-]\s+Android Studio"#),
            then: .init(category: "Coding", project: "$1", platform: "Android Studio")
        ),
        CategoryRule(
            name: "PyCharm + language",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\.(\w+)\s+[–—-]\s+PyCharm"#),
            then: .init(category: "Coding", project: "$1", platform: "PyCharm", language: "$2")
        ),
        CategoryRule(
            name: "GoLand + language",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\.(\w+)\s+[–—-]\s+GoLand"#),
            then: .init(category: "Coding", project: "$1", platform: "GoLand", language: "$2")
        ),
        CategoryRule(
            name: "WebStorm + language",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\.(\w+)\s+[–—-]\s+WebStorm"#),
            then: .init(category: "Coding", project: "$1", platform: "WebStorm", language: "$2")
        ),
        // Generic JetBrains catch-all (RubyMine, CLion, AppCode, Rider, DataGrip, PhpStorm)
        CategoryRule(
            name: "JetBrains IDE",
            when: .init(titleRegex: #"^(.+?)\s+[–—-]\s+.+?\s+[–—-]\s+(RubyMine|WebStorm|PhpStorm|CLion|AppCode|Rider|DataGrip|PyCharm|GoLand)\s*$"#),
            then: .init(category: "Coding", project: "$1", platform: "$2")
        ),

        // iTerm2 / Terminal — last path component as project, platform fixed
        CategoryRule(
            name: "iTerm2 cwd",
            when: .init(bundleId: "com.googlecode.iterm2",
                        titleRegex: #"[:/]([^/\s:]+)\s*$"#),
            then: .init(category: "Coding", project: "$1", platform: "iTerm2")
        ),
        CategoryRule(
            name: "Terminal cwd",
            when: .init(bundleId: "com.apple.Terminal",
                        titleRegex: #"[:/]([^/\s:]+)\s*$"#),
            then: .init(category: "Coding", project: "$1", platform: "Terminal")
        ),

        // Communication
        CategoryRule(
            name: "Slack workspace",
            when: .init(bundleId: "com.tinyspeck.slackmacgap",
                        titleRegex: #"-\s*(.+?)\s*-\s*Slack"#),
            then: .init(category: "Communication", project: "$1", platform: "Slack")
        ),
        CategoryRule(
            name: "Slack (no workspace match)",
            when: .init(bundleId: "com.tinyspeck.slackmacgap"),
            then: .init(category: "Communication", platform: "Slack")
        ),
        CategoryRule(
            name: "Zoom meeting",
            when: .init(bundleId: "us.zoom.xos"),
            then: .init(category: "Communication", platform: "Zoom")
        ),
        CategoryRule(
            name: "Microsoft Teams",
            when: .init(titleRegex: #"Microsoft Teams"#),
            then: .init(category: "Communication", platform: "Microsoft Teams")
        ),
        CategoryRule(
            name: "Mail.app",
            when: .init(bundleId: "com.apple.mail"),
            then: .init(category: "Communication", platform: "Mail")
        ),

        // Browsing — major social / video
        CategoryRule(name: "Reddit",       when: .init(domain: "reddit.com"),    then: .init(category: "Browsing", platform: "Reddit")),
        CategoryRule(name: "YouTube",      when: .init(domain: "youtube.com"),   then: .init(category: "Browsing", platform: "YouTube")),
        CategoryRule(name: "Twitter",      when: .init(domain: "twitter.com"),   then: .init(category: "Browsing", platform: "Twitter")),
        CategoryRule(name: "X",            when: .init(domain: "x.com"),         then: .init(category: "Browsing", platform: "X")),
        CategoryRule(name: "Hacker News",  when: .init(urlRegex: #"^https?://news\.ycombinator\.com"#), then: .init(category: "Browsing", platform: "Hacker News")),
        CategoryRule(name: "Instagram",    when: .init(domain: "instagram.com"), then: .init(category: "Browsing", platform: "Instagram")),
        CategoryRule(name: "LinkedIn",     when: .init(domain: "linkedin.com"),  then: .init(category: "Browsing", platform: "LinkedIn")),
        CategoryRule(name: "Netflix",      when: .init(domain: "netflix.com"),   then: .init(category: "Browsing", platform: "Netflix")),
        CategoryRule(name: "Spotify (web)",when: .init(domain: "spotify.com"),   then: .init(category: "Browsing", platform: "Spotify")),
        CategoryRule(name: "Spotify (app)",when: .init(bundleId: "com.spotify.client"), then: .init(category: "Browsing", platform: "Spotify")),
    ])
}

// MARK: - User-supplied rules file

/// Live, observable owner of the active rule set. Single source of truth
/// for the categoriser: the dashboard reads from it to display, the
/// telemetry engine reads from it on every event for fresh evaluation,
/// and the Rules UI mutates it through `addRule` / `updateRule` /
/// `removeRule`. All mutations are persisted to `rules.json` atomically.
@MainActor
public final class RulesStore: ObservableObject {
    public static let shared = RulesStore()

    /// Merged, evaluation-ready rule set (`userRules + defaultRules`).
    @Published public private(set) var current: RuleSet
    /// User rules only — what's written to `rules.json`.
    @Published public private(set) var userRules: [CategoryRule] = []
    /// Read-only built-in defaults.
    public let defaultRules: [CategoryRule] = RuleSet.default.rules

    private let logger = Logger(subsystem: "com.workflow.app", category: "RulesStore")

    private init() {
        self.current = .default
        // `reload` may publish before observers exist; safe.
        self.reload()
    }

    /// Re-reads `rules.json` from disk and republishes. Called automatically
    /// on app launch; user can also trigger via the Rules pane.
    public func reload() {
        let loaded = (try? Self.loadUserRulesFromDisk()) ?? []
        self.userRules = loaded
        self.current = RuleSet(rules: loaded + defaultRules)
        logger.info("RulesStore reloaded with \(loaded.count, privacy: .public) user rule(s)")
    }

    public func addRule(_ rule: CategoryRule) throws {
        try saveUserRules(userRules + [rule])
    }

    public func updateRule(at index: Int, with rule: CategoryRule) throws {
        guard userRules.indices.contains(index) else { return }
        var copy = userRules
        copy[index] = rule
        try saveUserRules(copy)
    }

    public func removeRule(at index: Int) throws {
        guard userRules.indices.contains(index) else { return }
        var copy = userRules
        copy.remove(at: index)
        try saveUserRules(copy)
    }

    public func moveRule(from offsets: IndexSet, to destination: Int) throws {
        var copy = userRules
        copy.move(fromOffsets: offsets, toOffset: destination)
        try saveUserRules(copy)
    }

    /// Returns the on-disk path of `rules.json`, creating the parent
    /// directory if necessary.
    public static func rulesFileURL() throws -> URL {
        let appSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = appSupport.appendingPathComponent("WorkFlow", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir.appendingPathComponent("rules.json")
    }

    // MARK: - Persistence

    private func saveUserRules(_ rules: [CategoryRule]) throws {
        let url = try Self.rulesFileURL()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(rules)
        try data.write(to: url, options: [.atomic])
        userRules = rules
        current = RuleSet(rules: rules + defaultRules)
        logger.info("Saved \(rules.count, privacy: .public) user rule(s) to \(url.path, privacy: .public)")
    }

    private static func loadUserRulesFromDisk() throws -> [CategoryRule] {
        let url = try rulesFileURL()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([CategoryRule].self, from: data)
    }
}

public extension RuleSet {
    /// Loads `~/Library/Application Support/WorkFlow/rules.json` if present
    /// and prepends those rules to the built-in defaults, so user rules
    /// always take precedence. Returns the defaults alone if the file is
    /// missing or malformed.
    ///
    /// File format is a top-level JSON array of `CategoryRule`. Example:
    ///
    ///     [
    ///       {
    ///         "name": "Work project",
    ///         "when": { "urlRegex": "github\\.com/myorg/(work-app)" },
    ///         "then": { "category": "Coding", "project": "$1" }
    ///       }
    ///     ]
    static func loadCombined() -> RuleSet {
        let logger = Logger(subsystem: "com.workflow.app", category: "Rules")
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) else {
            return .default
        }
        let url = appSupport
            .appendingPathComponent("WorkFlow", isDirectory: true)
            .appendingPathComponent("rules.json")

        guard FileManager.default.fileExists(atPath: url.path) else {
            return .default
        }
        do {
            let data = try Data(contentsOf: url)
            let userRules = try JSONDecoder().decode([CategoryRule].self, from: data)
            logger.info("Loaded \(userRules.count, privacy: .public) user rule(s) from \(url.path, privacy: .public)")
            return RuleSet(rules: userRules + RuleSet.default.rules)
        } catch {
            logger.error("Failed to load user rules from \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public). Falling back to defaults.")
            return .default
        }
    }
}
