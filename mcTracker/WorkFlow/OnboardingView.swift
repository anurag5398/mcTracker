import AppKit
import SwiftUI

/// First-launch welcome shown until `SettingsStore.hasCompletedOnboarding`
/// is true. Walks the user through (a) what WorkFlow does, (b) the
/// Accessibility grant, (c) where to find the dashboard.
public struct OnboardingView: View {
    @EnvironmentObject private var securityManager: SecurityManager
    @StateObject private var settings = SettingsStore.shared
    @Environment(\.openWindow) private var openWindow
    @State private var step: Int = 0

    public init() {}

    public var body: some View {
        VStack(spacing: 0) {
            stepContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()
            controlBar
        }
        .frame(width: 560, height: 460)
        .onChange(of: securityManager.isTrusted) { trusted in
            if trusted && step == 1 { step = 2 }
        }
    }

    @ViewBuilder
    private var stepContent: some View {
        switch step {
        case 0: welcomeStep
        case 1: permissionsStep
        case 2: ruleStep
        default: doneStep
        }
    }

    private var welcomeStep: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("Welcome to WorkFlow").font(.largeTitle.bold())
            Text("A local-first, event-driven focus tracker. WorkFlow lives in your menu bar and silently logs every app and window you switch to — so you can answer the only question that matters at the end of a workday:")
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 30)
            Text("\"Where did my hours actually go?\"")
                .font(.title3.italic())
                .padding(.top, 4)
            Spacer()
            VStack(spacing: 4) {
                Label("Zero cloud — nothing leaves this machine.",   systemImage: "lock.shield.fill")
                Label("Zero polling — fully event-driven.",          systemImage: "bolt.fill")
                Label("Auto-tags by category, project, IDE, language.", systemImage: "tag.fill")
            }
            .font(.callout).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(20)
    }

    private var permissionsStep: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.open.fill")
                .font(.system(size: 48)).foregroundStyle(.orange)
            Text("Grant Accessibility access").font(.title.bold())
            Text("WorkFlow uses macOS's Accessibility API to read which window is in focus and (for browsers) the active URL. It does **not** read input, keystrokes, or window contents. The grant only enables window-title + URL extraction.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 30)
            HStack {
                Button("Request Access") {
                    securityManager.requestAccessibilityPermissions()
                }
                .buttonStyle(.borderedProminent)
                Button("Open System Settings") {
                    securityManager.openAccessibilitySettings()
                }
            }
            if securityManager.isTrusted {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            Spacer()
        }
        .padding(20)
        .task {
            // Re-check status periodically until granted.
            while !Task.isCancelled && !securityManager.isTrusted {
                securityManager.refreshStatus()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private var ruleStep: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 48)).foregroundStyle(.tint)
            Text("How tagging works").font(.title.bold())
            Text("WorkFlow ships with 30+ built-in rules that auto-tag your activity into categories like **Coding**, **Code Review**, **Reading docs**, **Planning**, **Writing**, **AI assistant**, **Communication**, **Browsing** — and extract the **project**, **IDE**, and **language**.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 30)
            Text("Add your own rules from the Rules tab in the dashboard — e.g. tag pull requests under your company's GitHub org as 'Code Review for $team'.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 30)
                .font(.callout)
            Spacer()
        }
        .padding(20)
    }

    private var doneStep: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56)).foregroundStyle(.green)
            Text("You're all set").font(.largeTitle.bold())
            Text("Click the 📊 icon in your menu bar to see the popover, or open the full dashboard for trends and rule management.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 30)
            Spacer()
        }
        .padding(20)
    }

    private var controlBar: some View {
        HStack {
            Button("Back") { if step > 0 { step -= 1 } }
                .disabled(step == 0)
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<4) { i in
                    Circle().frame(width: 6, height: 6)
                        .foregroundStyle(i == step ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary.opacity(0.4)))
                }
            }
            Spacer()
            if step < 3 {
                Button("Continue") { step += 1 }
                    .buttonStyle(.borderedProminent)
            } else {
                Button("Open Dashboard") {
                    settings.hasCompletedOnboarding = true
                    openWindow(id: "dashboard")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(.borderedProminent)
                Button("Done") {
                    settings.hasCompletedOnboarding = true
                }
            }
        }
        .padding(14)
    }
}
