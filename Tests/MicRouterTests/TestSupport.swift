import Foundation

struct TestCase {
    let name: String
    let run: () throws -> Void
}

var micRouterTestFailures: [String] = []
var micRouterCheckCount = 0

/// Lightweight assertion used by the self-contained test runner. Command Line
/// Tools installations do not include XCTest, so MicRouter ships its own tiny
/// runner to keep `swift run MicRouterTests` working without Xcode.
func expect(
    _ condition: @autoclosure () -> Bool,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) {
    micRouterCheckCount += 1
    if !condition() {
        let suffix = message().isEmpty ? "" : " — \(message())"
        micRouterTestFailures.append("\(file):\(line): expectation failed\(suffix)")
    }
}

func expectEqual<T: Equatable>(
    _ actual: @autoclosure () -> T,
    _ expected: @autoclosure () -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) {
    let lhs = actual()
    let rhs = expected()
    expect(lhs == rhs, message().isEmpty ? "expected \(rhs), got \(lhs)" : message(), file: file, line: line)
}

func expectApproximately(
    _ actual: @autoclosure () -> Double,
    _ expected: @autoclosure () -> Double,
    tolerance: Double,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #fileID,
    line: UInt = #line
) {
    let lhs = actual()
    let rhs = expected()
    expect(
        abs(lhs - rhs) <= tolerance,
        message().isEmpty ? "expected \(rhs) ± \(tolerance), got \(lhs)" : message(),
        file: file,
        line: line
    )
}

func hardwareTestsEnabled() -> Bool {
    CommandLine.arguments.contains("--audio")
        || ProcessInfo.processInfo.environment["MICROUTER_RUN_AUDIO_TESTS"] == "1"
}
