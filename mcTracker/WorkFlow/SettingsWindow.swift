import SwiftUI

/// Native macOS Settings window content (opened via the built-in
/// ⌘, shortcut or the Quit-row "Preferences…" button).
///
/// `Settings` scene in `WorkFlowApp` hosts this view; UserDefaults under
/// the hood makes every change instant — no Apply button needed.
public struct SettingsWindowView: View {
    @StateObject private var settings = SettingsStore.shared

    public init() {}

    public var body: some View {
        TabView {
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
            goalsTab.tabItem   { Label("Goals",   systemImage: "target")    }
            notifyTab.tabItem  { Label("Alerts",  systemImage: "bell")      }
            rulesTab.tabItem   { Label("Rules",   systemImage: "slider.horizontal.3") }
            aboutTab.tabItem   { Label("About",   systemImage: "info.circle") }
        }
        .frame(width: 540, height: 460)
        .padding(20)
    }

    // MARK: - General

    private var generalTab: some View {
        Form {
            Section("Idle detection") {
                Stepper(value: $settings.idleThresholdMinutes, in: 1...60) {
                    LabeledContent("Pause after",
                                   value: "\(settings.idleThresholdMinutes) min of no input")
                }
                Text("When you've been AFK this long, the currently-focused event's duration is clamped to the moment you went idle so lunch / meetings don't inflate that app's total.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Focus blocks") {
                Stepper(value: $settings.focusBlockMinMinutes, in: 5...120, step: 5) {
                    LabeledContent("Minimum block size",
                                   value: "\(settings.focusBlockMinMinutes) min")
                }
                Text("Contiguous time on a single project that beats this threshold counts as a focus block in Insights.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section("Workday window") {
                HStack {
                    Stepper(value: $settings.workdayStartHour, in: 0...23) {
                        Text("Start: \(String(format: "%02d:00", settings.workdayStartHour))")
                    }
                    Stepper(value: $settings.workdayEndHour, in: 1...24) {
                        Text("End: \(String(format: "%02d:00", settings.workdayEndHour))")
                    }
                }
                Text("Used by Insights to derive your typical work window.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Goals

    private var goalsTab: some View {
        Form {
            Section("Daily targets (hours)") {
                goalRow(title: "Coding",        binding: $settings.goalCodingHours)
                goalRow(title: "Communication", binding: $settings.goalCommunicationHours)
            }
            Section("Daily caps (hours)") {
                capRow(title: "Browsing", binding: $settings.goalBrowsingHoursMax)
            }
            Section {
                Text("Set a value to 0 to disable the goal for that category. Progress and streaks appear in Insights.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
    }

    private func goalRow(title: String, binding: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", value: binding, format: .number)
                .frame(width: 60)
                .multilineTextAlignment(.trailing)
            Stepper("", value: binding, in: 0...24, step: 0.5).labelsHidden()
            Text("h").foregroundStyle(.secondary)
        }
    }

    private func capRow(title: String, binding: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", value: binding, format: .number)
                .frame(width: 60)
                .multilineTextAlignment(.trailing)
            Stepper("", value: binding, in: 0...24, step: 0.5).labelsHidden()
            Text("h max").foregroundStyle(.secondary)
        }
    }

    // MARK: - Notifications

    private var notifyTab: some View {
        Form {
            Section {
                Toggle("Send a daily summary", isOn: $settings.dailySummaryEnabled)
                if settings.dailySummaryEnabled {
                    Stepper(value: $settings.dailySummaryHour, in: 0...23) {
                        LabeledContent("Deliver at",
                                       value: String(format: "%02d:00", settings.dailySummaryHour))
                    }
                }
            } header: {
                Text("End-of-day summary")
            } footer: {
                Text("Posts a macOS notification with your category totals and top project, every day at the chosen hour. You may be asked to allow notifications the first time.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Rules

    private var rulesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rules are managed in the **Rules** tab of the main dashboard window.")
                .font(.callout)
            Button("Open Rules editor…") {
                NSWorkspace.shared.open(URL(string: "workflow://rules")!)
            }
            .disabled(true)
            .help("Open the dashboard window and select Rules in the sidebar.")
            Spacer()
            Button("Reveal rules.json in Finder") {
                if let url = try? RulesStore.rulesFileURL() {
                    if !FileManager.default.fileExists(atPath: url.path) {
                        try? "[]".data(using: .utf8)?.write(to: url, options: .atomic)
                    }
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
            Text("rules.json is loaded at app launch and re-read whenever you click Reload in the Rules tab. Custom rules win over the built-in defaults.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 8)
    }

    // MARK: - About

    private var aboutTab: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 48))
                .foregroundStyle(.tint)
            Text("WorkFlow").font(.title.bold())
            Text("Local-first focus-event tracker for macOS.")
                .foregroundStyle(.secondary)
            Text("Version 1.0 · MIT licensed").font(.caption2).foregroundStyle(.secondary)
            Spacer()
            HStack {
                Button("Reveal database in Finder") {
                    let url = (try? DatabaseManager.defaultDatabaseURL()) ?? URL(fileURLWithPath: "/")
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
                Button("Project on GitHub") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/anurag5398/mcTracker")!)
                }
            }
        }
    }
}
