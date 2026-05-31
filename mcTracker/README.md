# WorkFlow

> **A high-frequency, local-first macOS focus tracker.**
> 100 % event-driven. Zero cloud. WAL-backed. Lives in your menu bar.

<p align="center">
  <img src="docs/hero.png" alt="WorkFlow dashboard" width="720"/>
</p>

<p align="center">
  <em>“Know your day. Own your data.”</em><br/>
  <em>“Every focus shift, logged. Every byte, local.”</em><br/>
  <em>“The flow you forgot you had.”</em>
</p>

<p align="center">
  <img alt="platform" src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple"/>
  <img alt="language" src="https://img.shields.io/badge/Swift-5.10-orange?logo=swift"/>
  <img alt="storage" src="https://img.shields.io/badge/SQLite-WAL-blue?logo=sqlite"/>
  <img alt="tests" src="https://img.shields.io/badge/tests-215%20checks-brightgreen"/>
  <img alt="license" src="https://img.shields.io/badge/license-MIT-lightgrey"/>
</p>

---

## What is WorkFlow?

WorkFlow is a native macOS menu-bar app that silently logs **every app and window you switch to**, all day, into a local SQLite database. It surfaces that log back to you as a categorised, filterable dashboard so you can answer the only question that matters at the end of a workday:

> *Where did my hours actually go?*

It uses native macOS Accessibility APIs to capture window titles and (in browsers) the active URL. **No network code in the binary.** Your data never leaves your laptop.

---

## ✨ Features

| | |
|---|---|
| 🪶 **Menu-bar resident** | `LSUIElement=YES` — no Dock icon. |
| ⚡ **Event-driven, zero polling** | `NSWorkspace.didActivateApplication` + `AXObserver(kAXFocusedWindowChanged)`. |
| 🌐 **Browser-aware** | Pulls active URL from Safari / Chrome / Arc / Edge / Firefox / Brave / Opera / Vivaldi via depth-limited AX traversal. |
| 🏷️ **Multi-dim auto-tagging** | Every event gets **category + project + platform + language** at write-time via the regex `RuleSet`. |
| 🧠 **Editable from the UI** | Wrong tag? Open Events tab → double-click any row → fix it. Persists immediately. |
| 🛠️ **User-extensible rules** | Add custom regex rules from the Rules tab (or edit `~/Library/Application Support/WorkFlow/rules.json` directly). User rules always win over the 50+ built-in defaults. |
| ⏸️ **Idle-aware** | After 5 min of no input, the currently-focused event's duration is clamped to the moment you went AFK. Lunch never gets attributed to whichever app was frontmost. |
| 🎯 **Goals & streaks** | Set daily targets (Coding 4h, Communication 2h) and caps (Browsing 1h max). The Insights pane shows progress + 🔥 streak count of consecutive days you hit the goal. |
| 🔔 **Daily summary notifications** | Opt-in. macOS notification at your chosen hour with today's totals + top project. |
| 📤 **CSV export** | One click in the Explorer toolbar. Save panel writes the filtered subset. |
| 💾 **WAL SQLite** | `DatabasePool` + `synchronous=NORMAL`. Writes never block reads — recorder and dashboard never wait on each other. |
| 🔒 **Local-only** | No network. No accounts. No analytics. |
| 🧪 **Tested** | 215 dynamic checks across AX traversal, focus state machine, rules engine, dashboard queries, idle clamping, replay backfill. |

---

## 🖥️ The dashboard

Click the **📊 chart icon** in the right side of your menu bar → popover. From the popover, click **"Dashboard"** to open the full window.

The full dashboard has a sidebar with five panes:

### Explorer *(headline view)*
A single filterable view that consolidates everything. Time-range picker at the top (Today / Yesterday / Last 7 / Last 30 / This Month) + a chip bar of active filters + a Gantt timeline + four facet panels (Category / Project / Platform / Language) where every row is a click-to-toggle filter chip + an events table at the bottom. CSV export from the toolbar.

### Today
Live "Currently Active" header, today's stacked-bar by category, hour-bucketed timeline, top projects/platforms/languages/apps.

### This Week
7-day stacked column chart segmented by category + top projects/platforms/languages across the rolling week.

### Events
Sortable table of every event — `Time, App, Window/URL, Project, Platform, Language, Category, Duration`. **Four ways to edit a row**: double-click, toolbar Edit button, right-click → "Edit Tags…", or select + ⌘E. Search bar matches across app/title/project/platform/language/url.

### Insights
Six stat cards with deltas: **Today / This Week** (with `+12% vs yesterday`, `−8% vs last week`), **Top project, Focus blocks (≥25 min uninterrupted on one project), Peak hour, Most productive day**. A **Goals & streaks** section under that, then a 7-day **hour × weekday heatmap**.

### Rules
Lists your user rules + all 50+ built-in rules. ＋ **New rule** opens a live-preview editor (type the regex, see what it would match against fake telemetry, as-you-type). **Replay history** re-tags every historical event with the current rule set in one click. **Show rules.json** reveals the file in Finder. Rule changes are live — the next focus event uses the new rule, no app restart.

---

## 🏷️ The 50+ built-in rules

Categories: **Coding**, **Code Review**, **Reading docs**, **Planning**, **Writing**, **AI assistant**, **Communication**, **Browsing**, **Uncategorized**.

| Source | Tags emitted |
|---|---|
| `github.com/{org}/{repo}` | `Coding · org/repo · GitHub` |
| `github.com/.../pull/{N}` | `Code Review · org/repo · GitHub` |
| `gitlab\|bitbucket\|codeberg/{org}/{repo}` | `Coding · org/repo · <host>` |
| `stackoverflow.com` | `Coding · Stack Overflow` |
| `*.atlassian.net/wiki/...` | `Reading docs · Confluence` |
| `*.atlassian.net/browse/{KEY-123}` | `Planning · KEY-123 · Jira` |
| `*.atlassian.net/jira/...` | `Planning · Jira` |
| `docs.google.com/document/...` | `Writing · Google Docs` |
| `docs.google.com/spreadsheets/...` | `Planning · Google Sheets` |
| `docs.google.com/presentation/...` | `Writing · Google Slides` |
| `gemini.google.com` / `aistudio.google.com` | `AI assistant · Gemini` |
| `chatgpt.com` / `chat.openai.com` | `AI assistant · ChatGPT` |
| `claude.ai` / Claude desktop | `AI assistant · Claude` |
| `perplexity.ai` | `AI assistant · Perplexity` |
| `developer.mozilla.org` | `Reading docs · MDN` |
| `developer.apple.com` | `Reading docs · Apple Developer` |
| Xcode title `WorkFlow — Foo.swift` | `Coding · WorkFlow · Xcode · Swift` |
| VS Code title `App.tsx — frontend — Visual Studio Code` | `Coding · frontend · VS Code · TypeScript` |
| Cursor title (same shape) | `Coding · X · Cursor · …` |
| IntelliJ `my-svc – UserService.kt – IntelliJ IDEA` | `Coding · my-svc · IntelliJ IDEA · Kotlin` |
| Android Studio / PyCharm / GoLand / WebStorm | platform + language extracted |
| RubyMine / CLion / Rider / DataGrip / PhpStorm | platform captured from title |
| iTerm2 / Terminal (cwd in prompt) | `Coding · <cwd> · iTerm2/Terminal` |
| Slack title `#general - Workspace - Slack` | `Communication · Workspace · Slack` |
| Zoom / Microsoft Teams / Mail.app | `Communication · …` |
| Reddit / YouTube / Twitter / X / Hacker News / Instagram / LinkedIn / Netflix / Spotify | `Browsing · …` |

### Custom rules (user-defined)

Add your own from the **Rules** tab or edit `~/Library/Application Support/WorkFlow/rules.json` directly:

```json
[
  {
    "name": "Flipkart code review",
    "when": {
      "bundleId": "com.google.Chrome",
      "urlRegex": "github\\.com/flipkart-incubator/([^/]+)/pull"
    },
    "then": { "category": "Code Review", "project": "flipkart/$1", "platform": "GitHub" }
  },
  {
    "name": "Customer ticket",
    "when": { "titleRegex": "JIRA-(\\d+):" },
    "then": { "category": "Support", "project": "JIRA-$1" }
  }
]
```

`when` fields: `bundleId` · `appName` (case-insensitive) · `domain` (exact base) · `urlRegex` (full URL) · `titleRegex` (window title).
`then` fields: `category` · `project` · `platform` · `language` (all support `$0`…`$9` capture interpolation).

---

## 🏗️ Architecture

```mermaid
flowchart LR
  subgraph "OS event sources (zero polling)"
    NSW[NSWorkspace<br/>didActivateApplication]
    AXO[AXObserver<br/>kAXFocusedWindowChanged]
    IDL[IdleDetector<br/>CGEventSource]
  end

  subgraph "Telemetry pipeline"
    Eng[TelemetryEngine<br/>@MainActor coordinator]
    Ext[AccessibilityExtractor<br/>AXUIElement + URL DFS]
    Trk[FocusTracker<br/>serial-queue state machine<br/>+ idle clamping]
    Rules[RulesStore.shared<br/>regex engine<br/>+ user rules.json]
    Lang[LanguageInferencer<br/>extension → lang]
  end

  subgraph "Persistence"
    DB[(SQLite — WAL<br/>synchronous=NORMAL<br/>3-step migrations)]
  end

  subgraph "Dashboard"
    Coord[ExplorerCoordinator<br/>filter chips + time range]
    Q[DashboardQuery<br/>category / timeline / topApps<br/>topProjects / topPlatforms<br/>topLanguages / insights<br/>goalProgress / heatmap]
    V[SwiftUI Window<br/>NavigationSplitView<br/>Explorer · Today · Week<br/>Events · Rules · Insights]
  end

  subgraph "Settings + Alerts"
    SS[SettingsStore<br/>@AppStorage]
    NT[NotificationManager<br/>UN daily summary]
  end

  NSW --> Eng
  AXO --> Eng
  IDL --> Trk
  Eng --> Ext --> Trk
  Trk --> Rules --> Trk
  Rules --> Lang --> Trk
  Trk --> DB
  DB --> Q --> V
  Coord --> V
  SS --> IDL
  SS --> NT
  Q --> NT
```

---

## 🗄️ Database schema

`~/Library/Application Support/WorkFlow/workflow.sqlite` (+ `-shm`, `-wal`).

```sql
CREATE TABLE focusEvent (
    id                INTEGER PRIMARY KEY AUTOINCREMENT,
    timestamp         DATETIME NOT NULL,
    bundleIdentifier  TEXT     NOT NULL,
    appName           TEXT     NOT NULL,
    windowTitle       TEXT,
    browserURL        TEXT,             -- truncated to base domain
    duration          DOUBLE,           -- NULL until next focus shift
    category          TEXT,             -- 'Coding' | 'Code Review' | ...
    project           TEXT,             -- 'anurag5398/mcTracker', 'WorkFlow', ...
    platform          TEXT,             -- 'Xcode' | 'IntelliJ IDEA' | 'GitHub' | ...
    language          TEXT              -- 'Swift' | 'Kotlin' | 'TypeScript' | ...
);
CREATE INDEX idx_focusEvent_timestamp ON focusEvent(timestamp);

PRAGMA journal_mode = WAL;
PRAGMA synchronous  = NORMAL;
```

Migrations applied in order: `v1_focusEvent` · `v2_addProject` · `v3_addPlatformLanguage`.

---

## 🚀 Build & run

### Option A — with Xcode (recommended once you have it installed)

```bash
git clone https://github.com/<you>/workflow.git
cd workflow
open WorkFlow.xcodeproj   # then ⌘R
```

### Option B — with Command Line Tools only (development)

```bash
git clone https://github.com/<you>/workflow.git
cd workflow
./scripts/build-app.sh                 # ad-hoc signed dev build
open build/WorkFlow.app
```

If a rebuild stops capturing window titles, macOS lost the AX grant because the ad-hoc cdhash changed:

```bash
./scripts/build-app.sh --reset-tcc     # wipes TCC for com.workflow.app
open build/WorkFlow.app                # then re-grant in System Settings
```

### Option C — stable signed build (no more TCC resets)

If you have a free Apple Developer account, you have a personal `Apple Development` certificate in Keychain. Find its name with `security find-identity -v -p codesigning`, then:

```bash
./scripts/build-app.sh --sign-with "Apple Development: Your Name (TEAMID)"
```

Same identity across rebuilds → macOS TCC remembers your AX grant → re-tagging stops being a chore.

---

## 📦 Shipping it (for distribution to other people)

Doing this fully requires an Apple Developer Program subscription ($99/yr) for notarisation.

```bash
# 1. Build with your Developer ID Application cert and the hardened runtime
./scripts/build-app.sh \
    --sign-with "Developer ID Application: Your Name (TEAMID)" \
    --hardened

# 2. Set up notarytool credentials ONCE
xcrun notarytool store-credentials workflow-notary \
    --apple-id you@example.com \
    --team-id YOURTEAMID \
    --password YOUR-APP-SPECIFIC-PASSWORD

# 3. Pack into a DMG and submit for notarisation
./scripts/make-dmg.sh --notarize workflow-notary
```

The script `make-dmg.sh`:
1. Verifies the `.app` signature.
2. Stages the .app + a symlink to `/Applications`.
3. `hdiutil create` to a UDZO DMG at `build/WorkFlow.dmg`.
4. Submits to Apple's notary, waits, staples the ticket.
5. Verifies via `spctl`.

Distribute the resulting `WorkFlow.dmg` — recipients drag to `/Applications`, double-click, grant AX, done.

---

## 📂 Project layout

```
.
├── WorkFlow.xcodeproj/                 # Xcode project (Xcode-built path)
├── Package.swift                       # SPM harness (CLT-built path & tests)
├── WorkFlow/
│   ├── WorkFlowApp.swift               # @main + AppDelegate
│   ├── ContentView.swift               # Menu-bar popover root
│   ├── OnboardingView.swift            # First-launch welcome
│   ├── SettingsStore.swift             # @AppStorage-backed user prefs
│   ├── SettingsWindow.swift            # ⌘, Preferences window
│   ├── FullDashboardWindow.swift       # NavigationSplitView root
│   │                                   #   + ExplorerPane (headline)
│   │                                   #   + TodayPane, WeekPane,
│   │                                   #   + EventsPane, RulesPane,
│   │                                   #   + InsightsPane, EventEditorSheet,
│   │                                   #   + RuleEditorSheet
│   ├── ExplorerCoordinator.swift       # Cross-pane filter routing
│   ├── DashboardQuery.swift            # All aggregation queries
│   ├── DashboardModels.swift           # CategorySlice, ProjectUsage,
│   │                                   # PlatformUsage, LanguageUsage,
│   │                                   # TimelineEvent, HeatmapCell,
│   │                                   # Insights, GoalProgress
│   ├── TelemetryEngine.swift           # @MainActor coordinator
│   ├── FocusTracker.swift              # Serial-queue state machine
│   │                                   # + idle clamping
│   ├── AccessibilityExtractor.swift    # AXUIElement wrappers
│   ├── AXTraversal.swift               # Pure depth-limited DFS
│   ├── WorkspaceMonitor.swift          # NSWorkspace observer
│   ├── WindowObserver.swift            # AXObserver wrapper
│   ├── IdleDetector.swift              # CGEventSource idle poll
│   ├── Rules.swift                     # RuleSet + RulesStore + defaults
│   ├── Categorizer.swift               # Legacy static fallback
│   ├── URLNormalizer.swift             # URL → base domain
│   ├── LanguageInferencer.swift        # File-ext → language
│   ├── DatabaseManager.swift           # GRDB pool + 3 migrations
│   │                                   # + updateEventTags + replayRulesOverHistory
│   ├── FocusEvent.swift                # Row model
│   ├── Telemetry.swift                 # Value type
│   ├── SecurityManager.swift           # AX TCC state
│   ├── NotificationManager.swift       # Daily summary scheduler
│   ├── CSVExporter.swift               # RFC 4180 writer
│   ├── Info.plist                      # LSUIElement, NSAXUsageDescription
│   ├── WorkFlow.entitlements           # sandbox=NO
│   └── Assets.xcassets/
├── Tests/WorkFlowTestRunner/           # XCTest-substitute (CLT-friendly)
├── scripts/
│   ├── build-app.sh                    # SPM → signed .app bundle
│   └── make-dmg.sh                     # .app → notarised DMG
└── README.md
```

---

## 🧪 Tests

```bash
swift run WorkFlowTestRunner
# → Checks: 215   Failures: 0   ALL TESTS PASSED ✅
```

Coverage spans:
- `FocusEvent` schema + WAL + `synchronous=NORMAL` PRAGMA verification
- `AXTraversal` depth limits, DFS order, edge cases
- `FocusTracker` duration math, idle-clamping, async + drain
- `URLNormalizer` (10 cases)
- `Categorizer` + `RuleSet` (regex captures, domain-precedence, IntelliJ + Xcode + VSCode multi-dim extraction)
- `LanguageInferencer` (12 extensions)
- `DashboardQuery` (categoryTotals, topApps, topProjects, topPlatforms, topLanguages, dailyCategoryTotals, timelineEvents, recentEvents, insights, heatmap, countFocusBlocks)
- `DatabaseManager.updateEventTags` + `replayRulesOverHistory`
- `RulesStore` round-trip
- `DashboardView.formatDuration`

---

## 🎯 Design principles (non-negotiable)

1. **Zero polling for telemetry.** Every focus-event source is OS-notified. (`IdleDetector` is the only timer in the codebase and it's a UI-correctness concern, not a telemetry source.)
2. **Least privilege.** Only Accessibility API. No App Sandbox, no AppleScript, no `NSAppleEventsUsageDescription`.
3. **Headless.** `LSUIElement = YES`. No Dock icon.
4. **Local-only.** No network code in the binary.
5. **Non-blocking persistence.** `DatabasePool` (WAL) + `synchronous = NORMAL`.
6. **Testable seams.** Pure helpers (`AXTraversal`, `URLNormalizer`, `Categorizer`, `LanguageInferencer`, `Rules`, `DashboardQuery`) have zero dependencies on AppKit / ApplicationServices / SwiftUI / GRDB.
7. **Live config.** Rules and settings reload without an app restart.

---

## 🤝 Contributing

PRs welcome. Workflow:

1. Fork
2. `./scripts/build-app.sh` to verify clean build
3. `swift run WorkFlowTestRunner` (must stay green at 215+)
4. Branch from `main`, change code
5. **Add a test** in `Tests/WorkFlowTestRunner/main.swift` if you're touching pipeline logic
6. Open a PR

### Code style

- **Internal by default.** Promote to `public` only when the WorkFlow executable target needs it across the WorkFlowCore boundary.
- **Pure helpers in their own file**, no AppKit / SwiftUI / GRDB dependency.
- **OS-glue thin** — barely more than a constructor and a callback.
- **No new dependencies** without a roadmap-grade reason. Only GRDB.swift today.

---

## 🛣️ Roadmap

- [ ] Real onboarding video / Quick Tour
- [ ] Light theme polish
- [ ] Daily / weekly digest **email** (in addition to notifications)
- [ ] Apple-watch quick stat widget
- [ ] Public Suffix List for international eTLDs
- [ ] Auto-update via Sparkle
- [ ] Bulk re-tag from the Events pane (select N rows → edit all)
- [ ] Project drill-down via taps on rollup rows in Today/Week (currently click facets in Explorer)
- [ ] Pause / resume button in the popover
- [ ] Goal email at end-of-week with deltas

---

## 📜 License

MIT — see [LICENSE](LICENSE).

---

<p align="center">
  <sub>Built with Swift, SwiftUI, Charts, GRDB, and a small amount of paranoia about telemetry that doesn't actually need to be in the cloud.</sub>
</p>
