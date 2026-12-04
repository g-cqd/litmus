internal import AemiIO
internal import Foundation

/// `--verbose`: what the run is doing, as it does it, on standard error. Each line carries the seconds since the
/// process started: phases and their times, every build, every test run (its worker, deadline, selection, outcome and
/// failing suites) and each note when it is made. Meant for CI logs, where a run that fails or stalls otherwise shows
/// nothing until it ends.
enum Trace {
    private static let start = ContinuousClock.now

    /// Starts the clock the lines count from.
    static func begin() { _ = start }

    static func write(_ message: String) {
        let elapsed = ContinuousClock.now - start
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        let tenths = tenths(seconds)
        let stamp = String(repeating: " ", count: max(0, 7 - tenths.count)) + tenths
        try? DescriptorWriter.standardError.write("litmus: [\(stamp) s] \(message)\n")
    }

    /// `seconds` with one decimal and a point, whatever the locale.
    static func tenths(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10).rounded())
        return "\(tenths / 10).\(abs(tenths % 10))"
    }
}

extension RunOptions {
    /// One `--verbose` line; nothing, and `message` not evaluated, without it.
    func trace(_ message: @autoclosure () -> String) {
        guard verbose else { return }
        Trace.write(message())
    }
}

extension TestRunResult {
    /// One line of what a test run ended with, for `--verbose`.
    var traceSummary: String {
        var line = "\(outcome.rawValue) in \(Trace.tenths(Double(nanoseconds) / 1e9)) s"
        if let counts { line += " (\(counts.passed) passed, \(counts.failed) failed, \(counts.skipped) skipped)" }
        line += ": \(reason)"
        if !failingTests.isEmpty { line += "; failing: \(failingTests.joined(separator: ", "))" }
        return line
    }
}
