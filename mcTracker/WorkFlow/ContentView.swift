import SwiftUI

public struct ContentView: View {
    @EnvironmentObject private var securityManager: SecurityManager
    @EnvironmentObject private var engine: TelemetryEngine
    @Environment(\.openWindow) private var openWindow

    public init() {}

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            Divider()

            if securityManager.isTrusted {
                DashboardView()
            } else {
                PermissionsPromptView()
            }

            Divider()

            footer
        }
        .padding(14)
        .frame(width: 420)
        .onAppear {
            securityManager.refreshStatus()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "chart.bar.xaxis")
                .foregroundStyle(.tint)
            Text("WorkFlow")
                .font(.headline)
            Spacer()
            if securityManager.isTrusted {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(.green)
                    .help("Accessibility access granted")
            }
        }
    }

    private var footer: some View {
        HStack {
            Button {
                openWindow(id: "dashboard")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Dashboard", systemImage: "chart.line.uptrend.xyaxis")
            }
            .controlSize(.small)

            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .controlSize(.small)

            Spacer()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .controlSize(.small)
            .keyboardShortcut("q")
        }
    }
}

private struct PermissionsPromptView: View {
    @EnvironmentObject private var securityManager: SecurityManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Accessibility access required")
                    .font(.subheadline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }

            Text("WorkFlow needs Accessibility permissions to observe window focus events and read window titles.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("If you've granted access but still see this, you may have a stale entry from an earlier build. Remove WorkFlow from System Settings → Privacy & Security → Accessibility and re-add it.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Request Access") {
                    securityManager.requestAccessibilityPermissions()
                }
                Button("Open System Settings") {
                    securityManager.openAccessibilitySettings()
                }
                Button("Re-check") {
                    securityManager.refreshStatus()
                }
            }
            .controlSize(.small)
        }
        // While the permissions prompt is visible, poll TCC every second so
        // we instantly hide it the moment the user toggles WorkFlow on. The
        // task is bound to this view's lifetime — it stops the instant the
        // view goes away (which happens as soon as `isTrusted` flips true).
        .task {
            while !Task.isCancelled {
                securityManager.refreshStatus()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

#if DEBUG && !SWIFT_PACKAGE
#Preview {
    ContentView()
        .environmentObject(SecurityManager())
        .environmentObject(TelemetryEngine())
}
#endif
