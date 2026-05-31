import Foundation

/// Tiny assertion DSL used in place of XCTest, which is unavailable when only
/// Command Line Tools (no full Xcode.app) are installed.
///
/// Usage:
///     let runner = TestRunner()
///     runner.suite("FocusEvent") { t in
///         t.expect("constructs", actual == expected)
///     }
///     runner.finish()  // exits non-zero on failure
final class TestRunner {
    private var totalChecks = 0
    private var failures: [String] = []
    private var currentSuite: String = ""

    func suite(_ name: String, _ body: (Asserter) throws -> Void) {
        currentSuite = name
        print("\n== \(name) ==")
        let asserter = Asserter(runner: self)
        do {
            try body(asserter)
        } catch {
            recordFailure(name: "\(name) [threw]", message: "\(error)")
        }
    }

    fileprivate func recordCheck(name: String, passed: Bool, message: String) {
        totalChecks += 1
        if passed {
            print("  ✓ \(name)")
        } else {
            let suffix = message.isEmpty ? "" : " — \(message)"
            print("  ✗ \(name)\(suffix)")
            failures.append("[\(currentSuite)] \(name)\(suffix)")
        }
    }

    fileprivate func recordFailure(name: String, message: String) {
        totalChecks += 1
        let suffix = message.isEmpty ? "" : " — \(message)"
        print("  ✗ \(name)\(suffix)")
        failures.append("[\(currentSuite)] \(name)\(suffix)")
    }

    func finish() -> Never {
        print("\n----")
        print("Checks: \(totalChecks)   Failures: \(failures.count)")
        if failures.isEmpty {
            print("ALL TESTS PASSED ✅")
            exit(0)
        } else {
            print("FAILURES:")
            for f in failures { print("  - \(f)") }
            exit(1)
        }
    }
}

struct Asserter {
    let runner: TestRunner

    func expect(_ name: String, _ condition: @autoclosure () -> Bool, _ message: @autoclosure () -> String = "") {
        runner.recordCheck(name: name, passed: condition(), message: message())
    }

    func equal<T: Equatable>(_ name: String, _ lhs: T, _ rhs: T) {
        let ok = lhs == rhs
        runner.recordCheck(name: name, passed: ok, message: ok ? "" : "expected \(rhs), got \(lhs)")
    }

    func notNil<T>(_ name: String, _ value: T?) {
        runner.recordCheck(name: name, passed: value != nil, message: value == nil ? "value was nil" : "")
    }

    func isNil<T>(_ name: String, _ value: T?) {
        runner.recordCheck(name: name, passed: value == nil, message: value == nil ? "" : "value was \(value!)")
    }

    func throwsError<T>(_ name: String, _ block: () throws -> T) {
        do {
            _ = try block()
            runner.recordCheck(name: name, passed: false, message: "did not throw")
        } catch {
            runner.recordCheck(name: name, passed: true, message: "")
        }
    }
}
