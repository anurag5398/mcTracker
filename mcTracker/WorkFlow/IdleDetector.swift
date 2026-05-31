import CoreGraphics
import Foundation
import os

/// Polls `CGEventSource.secondsSinceLastEventType(.combinedSessionState, .null)`
/// to detect when the user has been idle long enough that we should stop
/// attributing time to whatever app happens to be frontmost.
///
/// This is the one place we accept a low-frequency timer: idle state is a
/// UI-layer concern (does the dashboard show a "paused" badge, do durations
/// get clamped), not a telemetry source. Default cadence is 10 s, which is
/// negligible compared to a normal focus interval.
public final class IdleDetector {
    public static let shared = IdleDetector()

    /// Seconds of no input before we consider the user idle. Read live
    /// from `SettingsStore` so changing the slider in Preferences takes
    /// effect on the next tick — no restart.
    public var thresholdSecondsOverride: TimeInterval?
    public var thresholdSeconds: TimeInterval {
        thresholdSecondsOverride ?? SettingsStore.shared.idleThresholdSeconds
    }
    /// How often we sample the system event source.
    public var pollInterval: TimeInterval = 10

    /// Called the first tick after idle threshold is crossed.
    /// The argument is the wall-clock time we *believe* the idle started
    /// (now - actualIdleSeconds).
    public var onIdleStart: ((Date) -> Void)?
    /// Called the first tick after user input resumes.
    public var onIdleEnd: (() -> Void)?

    private var timer: Timer?
    private var isCurrentlyIdle = false
    private let logger = Logger(subsystem: "com.workflow.app", category: "IdleDetector")

    public init() {}

    public func start() {
        stop()
        let timer = Timer.scheduledTimer(
            withTimeInterval: pollInterval,
            repeats: true
        ) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        let threshold = self.thresholdSeconds
        logger.info("IdleDetector started (threshold \(threshold, privacy: .public)s, poll \(self.pollInterval, privacy: .public)s)")
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public var isIdle: Bool { isCurrentlyIdle }

    private func tick() {
        let idleFor = CGEventSource.secondsSinceLastEventType(
            .combinedSessionState,
            eventType: .null
        )
        if idleFor >= thresholdSeconds {
            if !isCurrentlyIdle {
                isCurrentlyIdle = true
                let startedAt = Date().addingTimeInterval(-idleFor)
                logger.info("User went idle (~\(Int(idleFor), privacy: .public)s ago)")
                onIdleStart?(startedAt)
            }
        } else {
            if isCurrentlyIdle {
                isCurrentlyIdle = false
                logger.info("User resumed")
                onIdleEnd?()
            }
        }
    }
}
