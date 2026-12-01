internal import AemiJSON
internal import Foundation

/// The JSON lines `xcodebuild -resultStreamPath` writes while tests run. The format is Xcode's own and not documented,
/// so it is read tolerantly and only to stop a run early: a line that is not understood is skipped, and a run whose
/// stream shows nothing simply runs its whole suite. Verdicts never depend on it; the result bundle's summary does.
enum XcodeResultStream {
    /// What the complete lines of `bytes` show.
    struct Scan: Equatable {
        /// A test finished with a failure.
        var failed = false
        /// The test host crashed and restarted mid-suite.
        var crashed = false
        /// The failed tests' suites, as `-only-testing` takes them (`Target/Suite`), in order of failure.
        var failedTests: [String] = []
        /// Bytes up to the last complete line, which the next scan starts after.
        var consumed = 0
    }

    private static let finished = Array(#""_value":"testFinished""#.utf8)
    private static let failure = Array(#""testStatus":{"_type":{"_name":"String"},"_value":"Failure""#.utf8)
    private static let crashedNote = Array("Restarting after unexpected exit, crash, or test timeout".utf8)
    private static let crashedEarly = Array("Test runner never began executing tests after launching".utf8)
    /// The test-failure message Xcode logs when the test process dies (`Crash: xctest`, `Crash: <host app>`). It comes
    /// before the `testFinished` failure Xcode then charges to whichever test was running, often a test in parallel
    /// that never ran the mutated code; the restart line, later, is not reached when the run stops at that failure.
    private static let crashMessage = Array(#""_name":"String"},"_value":"Crash: "#.utf8)
    private static let logMessage = Array(#""_value":"logMessageEmitted""#.utf8)

    static func scan(_ bytes: [UInt8]) -> Scan {
        var scan = Scan()
        var start = 0
        while let newline = bytes[start...].firstIndex(of: UInt8(ascii: "\n")) {
            let line = bytes[start..<newline]
            start = newline + 1
            scan.consumed = start
            if contains(line, crashedNote) || contains(line, crashedEarly)
                || (contains(line, logMessage) && contains(line, crashMessage))
            {
                scan.crashed = true
                continue
            }
            guard contains(line, finished), contains(line, failure) else { continue }
            scan.failed = true
            if let suite = suite(of: Array(line)), !scan.failedTests.contains(suite) { scan.failedTests.append(suite) }
        }
        return scan
    }

    private static func contains(_ line: ArraySlice<UInt8>, _ needle: [UInt8]) -> Bool {
        line.firstRange(of: needle) != nil
    }

    /// The failed test's `Target/Suite`, from the `test.identifierURL` of a `testFinished` line
    /// (`test://com.apple.xcode/<container>/<Target>/<Suite>/<test>?args=…`); nil when the line has another shape.
    /// A suite, not the test: it is what `-only-testing` takes reliably for XCTest and Swift Testing alike, whatever a
    /// test's name or arguments.
    private struct StreamLine: Decodable {
        struct Payload: Decodable {
            struct Test: Decodable {
                struct IdentifierURL: Decodable { let _value: String? }
                let identifierURL: IdentifierURL?
            }
            let test: Test?
        }
        let structuredPayload: Payload?
    }

    static func suite(of line: [UInt8]) -> String? {
        guard let parsed = try? AemiJSON.JSONDecoder().decode(StreamLine.self, from: line),
            let url = parsed.structuredPayload?.test?.identifierURL?._value,
            url.hasPrefix("test://")
        else { return nil }
        return suite(identifierURL: url)
    }

    /// `Target/Suite` of a test identifier URL (`test://com.apple.xcode/<container>/<Target>/<Suite>/<test>?args=…`), or
    /// `Target/test()` for a top-level test (`…/<Target>/<test>`): the unit `-only-testing` and `-skip-testing` take, and
    /// that per-test reach is recorded in (``XcodeTestProbe/unit(_:targets:)``).
    static func suite(identifierURL url: String) -> String? {
        guard url.hasPrefix("test://") else { return nil }
        let path = url.dropFirst("test://".count).split(separator: "?", maxSplits: 1)[0]
        let parts = path.split(separator: "/").map { $0.removingPercentEncoding ?? String($0) }
        // host, container, target, then the suite and test, or a top-level test
        guard parts.count >= 4, !parts[2].isEmpty, !parts[3].isEmpty else { return nil }
        return parts[2] + "/" + parts[3]
    }

    /// A supervision monitor that stops the run at the first failed test (when `failFast` holds) or host crash of the
    /// stream at `path`.
    static func monitor(
        path: String,
        failFast: Bool = true
    ) -> @Sendable (_ stop: @escaping @Sendable (String) -> Void) async -> Void {
        StreamWatch.monitor(path: path, interval: .milliseconds(50), chunk: 4 << 20, bound: 64 << 20) { pending in
            let seen = scan(pending)
            return StreamWatch.Look(failed: seen.crashed || (failFast && seen.failed), consumed: seen.consumed)
        }
    }
}
