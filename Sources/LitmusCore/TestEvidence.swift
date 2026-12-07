internal import AemiJSON
internal import AemiJSONCore
internal import AemiXML
internal import Foundation
internal import SourceCorpus

/// Parses structured execution evidence, never greps human build logs for a kill.
public enum TestEvidence {
    /// What a Swift Testing event stream (JSON Lines, version 0) says so far.
    public struct EventScan: Sendable, Equatable {
        /// Identifiers of tests with a recorded issue that is neither known nor a warning.
        public let failedTests: Set<String>
        /// Whether an issue failed the run, inside a test or not.
        public let failed: Bool
        /// Whether the stream reached `runEnded`.
        public let ended: Bool
        /// Bytes consumed: complete lines only, so a partially written line is read on the next scan.
        public let consumed: Int
        /// Test functions (not suites) that ended, and those of them with a failing issue; skipped functions.
        public var endedTests: Set<String> = []
        public var skippedTests: Set<String> = []
        /// Identifiers the stream declares as test functions (`test` records of kind `function`); empty when it
        /// declares none, and suites are then told apart by their identifiers (a function's holds `(`).
        public var functions: Set<String> = []
        /// Per-test mutant reach collected when `{"litmusReach":"<id>"}` lines are interleaved into a serial
        /// (`parallelizationWidth == 1`) event stream via a FIFO.
        public var perTestReach: [String: Set<String>] = [:]
        /// Mutants evaluated outside any active test function (launch, suite init, `static let` before a test starts,
        /// or evaluated multiple times vs once): any mutant in `outsideTests` or evaluated only once across multiple
        /// tests may depend on process-lifetime caching (`static let` / `lazy`).
        public var outsideTests: Set<String> = []
        /// Duration of each test function in nanoseconds, from `testStarted` to `testEnded` instants.
        public var testDurations: [String: Int64] = [:]
        /// Counts per individual test function (`passed: 1` or `skipped: 1`).
        public var perTestCounts: [String: TestCounts] = [:]

        /// The counts of test functions, from the stream alone: what xUnit would say, without its XML (which the
        /// toolchain writes unescaped when a test's name holds a double quote).
        public var counts: TestCounts {
            func isFunction(_ id: String) -> Bool { functions.isEmpty ? id.contains("(") : functions.contains(id) }
            let ended = endedTests.filter(isFunction)
            let failedEnded = ended.filter { failedTests.contains($0) }
            return TestCounts(
                passed: ended.count - failedEnded.count,
                failed: failedEnded.count,
                skipped: skippedTests.filter(isFunction).count
            )
        }
    }

    /// Scans the complete lines of a Swift Testing event stream with AemiJSON's lazy tape: only the touched keys are
    /// materialised. A malformed complete line is rejected, never skipped.
    /// - Complexity: O(*n*) in `bytes`.
    public static func swiftTestingEvents(_ bytes: [UInt8]) throws -> EventScan {
        var scanner = EventScanner()
        var start = 0
        while let newline = bytes[start...].firstIndex(of: UInt8(ascii: "\n")) {
            try scanner.consume(bytes[start..<newline])
            start = newline + 1
        }
        return scanner.scan
    }

    /// SwiftPM emits XCTest at the requested path (with --parallel) and Swift Testing at a suffixed path.
    /// Frameworks with no discovered tests may emit no file; at least one report is required.
    public static func swiftPM(at path: String) throws -> (counts: TestCounts, paths: [String]) {
        let swiftTesting = String(path.dropLast(4)) + "-swift-testing.xml"
        let paths = [path, swiftTesting].filter { FileManager.default.fileExists(atPath: $0) }
        guard !paths.isEmpty else { throw LitmusFailure("no structured XCTest or Swift Testing result was produced") }
        var passed = 0, failed = 0, skipped = 0
        for path in paths {
            let counts = try xunit(BoundedFileReader.read(path: path, cap: 16 << 20))
            passed += counts.passed; failed += counts.failed; skipped += counts.skipped
        }
        return (TestCounts(passed: passed, failed: failed, skipped: skipped), paths)
    }

    /// xUnit testcase elements are counted, not aggregate testsuite attributes (which may nest).
    public static func xunit(_ bytes: [UInt8]) throws -> TestCounts {
        guard bytes.count <= 16 << 20 else { throw LitmusFailure("test report exceeds 16 MiB") }
        guard !bytes.contains(0), String(validating: bytes, as: UTF8.self) != nil else {
            throw LitmusFailure("xUnit evidence must be UTF-8 without NUL bytes")
        }
        var reader = XMLReader(bytes, options: .init(maximumDepth: 64))
        var passed = 0, failed = 0, skipped = 0
        var inCase = false, caseFailed = false, caseSkipped = false
        do {
            while let event = try reader.next() {
                switch event {
                case .startElement(let name, _):
                    switch String(decoding: name, as: UTF8.self) {
                    case "testcase":
                        guard !inCase else { throw LitmusFailure("malformed xUnit evidence") }
                        inCase = true; caseFailed = false; caseSkipped = false
                    case "failure":
                        guard inCase else { throw LitmusFailure("malformed xUnit evidence") }
                        caseFailed = true
                    case "error":
                        // Runner/process errors are not assertions.
                        throw LitmusFailure("malformed xUnit evidence")
                    case "skipped":
                        guard inCase else { throw LitmusFailure("malformed xUnit evidence") }
                        caseSkipped = true
                    default: break
                    }
                case .endElement(let name) where name.elementsEqual("testcase".utf8):
                    guard inCase, !(caseFailed && caseSkipped) else {
                        throw LitmusFailure("malformed xUnit evidence")
                    }
                    if caseFailed { failed += 1 } else if caseSkipped { skipped += 1 } else { passed += 1 }
                    inCase = false
                default: break
                }
            }
        } catch let error as XMLError {
            if error.reason == .doctypeNotAllowed {
                throw LitmusFailure("XML entities and doctypes are not accepted")
            }
            throw LitmusFailure("malformed xUnit evidence")
        }
        return TestCounts(passed: passed, failed: failed, skipped: skipped)
    }

    /// Xcode 16+ `xcresulttool get test-results summary`; unsupported summaries fail closed.
    public static func xcresult(_ bytes: [UInt8]) throws -> TestCounts {
        let summary = try ArtifactCodec.decode(XcodeSummary.self, bytes: bytes)
        // An expected failure is a test that behaved as declared: it counts as passed, as in the per-bundle counts.
        let expected = summary.expectedFailures ?? 0
        let total = summary.totalTestCount
        // Every counter is bounded before any is added: hostile values cannot overflow.
        guard ["Passed", "Failed"].contains(summary.result), total >= 0, total <= 10_000_000,
            (0...total).contains(summary.passedTests), (0...total).contains(summary.failedTests),
            (0...total).contains(summary.skippedTests), (0...total).contains(expected)
        else { throw LitmusFailure("inconsistent or unsupported xcresult test summary") }
        let passed = summary.passedTests + expected
        guard passed + summary.failedTests + summary.skippedTests == total,
            (summary.result == "Passed") == (summary.failedTests == 0)
        else { throw LitmusFailure("inconsistent or unsupported xcresult test summary") }
        return TestCounts(passed: passed, failed: summary.failedTests, skipped: summary.skippedTests)
    }
}
