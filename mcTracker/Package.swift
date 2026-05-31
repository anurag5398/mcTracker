// swift-tools-version: 5.9
import PackageDescription

// Three targets:
//  • WorkFlowCore   — library, everything except the @main entry point.
//  • WorkFlow       — thin executable, picks up only WorkFlowApp.swift from
//                     the same WorkFlow/ directory and depends on the
//                     library for all the real types.
//  • WorkFlowTestRunner — XCTest-substitute that `@testable`-imports
//                     WorkFlowCore so internal types remain testable.
//
// Two targets share the WorkFlow/ folder via disjoint `exclude`/`sources`
// rules so the .xcodeproj can keep pointing at the same paths.
let package = Package(
    name: "WorkFlow",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "WorkFlowCore", targets: ["WorkFlowCore"]),
        .executable(name: "WorkFlow", targets: ["WorkFlow"]),
        .executable(name: "WorkFlowTestRunner", targets: ["WorkFlowTestRunner"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift", from: "6.0.0"),
    ],
    targets: [
        .target(
            name: "WorkFlowCore",
            dependencies: [
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            path: "WorkFlow",
            exclude: [
                "WorkFlowApp.swift",
                "Info.plist",
                "WorkFlow.entitlements",
                "Assets.xcassets",
            ]
        ),
        .executableTarget(
            name: "WorkFlow",
            dependencies: ["WorkFlowCore"],
            path: "WorkFlow",
            exclude: [
                "Info.plist",
                "WorkFlow.entitlements",
                "Assets.xcassets",
                "AXTraversal.swift",
                "AccessibilityExtractor.swift",
                "Categorizer.swift",
                "CSVExporter.swift",
                "ContentView.swift",
                "DashboardModels.swift",
                "DashboardQuery.swift",
                "DashboardView.swift",
                "DatabaseManager.swift",
                "ExplorerCoordinator.swift",
                "FocusEvent.swift",
                "FocusTracker.swift",
                "FullDashboardWindow.swift",
                "IdleDetector.swift",
                "LanguageInferencer.swift",
                "NotificationManager.swift",
                "OnboardingView.swift",
                "Rules.swift",
                "SecurityManager.swift",
                "SettingsStore.swift",
                "SettingsWindow.swift",
                "Telemetry.swift",
                "TelemetryEngine.swift",
                "URLNormalizer.swift",
                "WindowObserver.swift",
                "WorkspaceMonitor.swift",
            ],
            sources: ["WorkFlowApp.swift"]
        ),
        .executableTarget(
            name: "WorkFlowTestRunner",
            dependencies: ["WorkFlowCore"],
            path: "Tests/WorkFlowTestRunner"
        ),
    ]
)
