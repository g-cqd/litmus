internal import AemiJSON
internal import Foundation

#if canImport(FoundationXML)
    internal import FoundationXML
#endif

struct XcodeSummary: Decodable {
    let result: String
    let totalTestCount: Int
    let passedTests: Int
    let failedTests: Int
    let skippedTests: Int
    /// Known issues (`withKnownIssue`, `XCTExpectFailure`): in `totalTestCount`, in none of the three above.
    let expectedFailures: Int?
    let testFailures: [Failure]?
    struct Failure: Decodable {
        let failureText: String?
        let targetName: String?
        let testIdentifierURL: String?
    }
}

extension TestEvidence {
    /// True when every failure of an `xcresulttool get test-results summary` reports a crash of the test runner or
    /// host ("The test runner crashed…", "Test crashed with signal…", "Crash: …"): a crash, not a failed test.
    public static func xcresultCrashed(_ bytes: [UInt8]) -> Bool {
        guard let summary = try? ArtifactCodec.decode(XcodeSummary.self, bytes: bytes),
            let failures = summary.testFailures, !failures.isEmpty
        else { return false }
        return failures.allSatisfy { failure in
            let text = (failure.failureText ?? "").lowercased()
            return text.contains("crashed") || text.hasPrefix("crash:")
        }
    }

    /// The test targets the failures of an `xcresulttool get test-results summary` name, in order without repeats:
    /// what `-skip-testing:` takes.
    public static func xcresultFailedTargets(_ bytes: [UInt8]) -> [String] {
        failures(bytes, \.targetName)
    }

    /// The failed tests' suites (`Target/Suite`, as `-only-testing` and `-skip-testing` take them) of an
    /// `xcresulttool get test-results summary`, in order and without repeats.
    public static func xcresultFailedSuites(_ bytes: [UInt8]) -> [String] {
        failures(bytes) { $0.testIdentifierURL.flatMap(XcodeResultStream.suite(identifierURL:)) }
    }

    /// `key` of each failure of a summary, in order, without empty values or repeats.
    private static func failures(_ bytes: [UInt8], _ key: (XcodeSummary.Failure) -> String?) -> [String] {
        guard let summary = try? ArtifactCodec.decode(XcodeSummary.self, bytes: bytes) else { return [] }
        var seen: Set<String> = []
        return (summary.testFailures ?? []).compactMap(key).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Counts per test bundle from `xcresulttool get test-results tests`: each "Unit test bundle" (or UI test bundle)
    /// node's test cases by result. Nil when the shape is not understood.
    public static func xcresultModules(_ bytes: [UInt8]) -> [String: TestCounts]? {
        guard let tree = try? ArtifactCodec.decode(XcodeTests.self, bytes: bytes) else { return nil }
        var counts: [String: TestCounts] = [:]
        func cases(_ node: XcodeTests.Node, depth: Int, into total: inout (Int, Int, Int)) -> Bool {
            guard depth < 64 else { return false }
            if node.nodeType == "Test Case" {
                switch node.result {
                case "Passed", "Expected Failure": total.0 += 1
                case "Failed": total.1 += 1
                case "Skipped": total.2 += 1
                default: return false
                }
                return true
            }
            for child in node.children ?? [] where !cases(child, depth: depth + 1, into: &total) { return false }
            return true
        }
        func bundles(_ node: XcodeTests.Node, depth: Int) -> Bool {
            guard depth < 64 else { return false }
            if node.nodeType == "Unit test bundle" || node.nodeType == "UI test bundle" {
                var total = (0, 0, 0)
                guard let name = node.name, cases(node, depth: depth, into: &total) else { return false }
                let previous = counts[name] ?? TestCounts(passed: 0, failed: 0, skipped: 0)
                counts[name] = TestCounts(
                    passed: previous.passed + total.0,
                    failed: previous.failed + total.1,
                    skipped: previous.skipped + total.2
                )
                return true
            }
            for child in node.children ?? [] where !bundles(child, depth: depth + 1) { return false }
            return true
        }
        for node in tree.testNodes where !bundles(node, depth: 0) { return nil }
        return counts
    }
}

struct XcodeTests: Decodable {
    let testNodes: [Node]
    struct Node: Decodable {
        let nodeType: String?
        let name: String?
        let result: String?
        let children: [Node]?
        /// `test://com.apple.xcode/<container>/<Target>/<Suite>/<test>`; on test cases.
        var nodeIdentifierURL: String? = nil
        var durationInSeconds: Double? = nil
    }
}

extension TestEvidence {
    /// Counts and summed durations per test unit (`Target/Suite`, or `Target/test()` for a top-level test; see
    /// ``XcodeResultStream/suite(identifierURL:)``) from `xcresulttool get test-results tests`: what a run limited to
    /// those units (`-only-testing`) must count. A test case counts once, whatever its arguments. Nil when a test case
    /// has no unit or an unknown result.
    public static func xcresultUnits(_ bytes: [UInt8]) -> (counts: [String: TestCounts], nanoseconds: [String: Int64])?
    {
        guard let tree = try? ArtifactCodec.decode(XcodeTests.self, bytes: bytes) else { return nil }
        var counts: [String: TestCounts] = [:]
        var nanoseconds: [String: Int64] = [:]
        func visit(_ node: XcodeTests.Node, depth: Int) -> Bool {
            guard depth < 64 else { return false }
            guard node.nodeType == "Test Case" else {
                return (node.children ?? []).allSatisfy { visit($0, depth: depth + 1) }
            }
            guard let url = node.nodeIdentifierURL, let unit = XcodeResultStream.suite(identifierURL: url) else {
                return false
            }
            let previous = counts[unit] ?? TestCounts(passed: 0, failed: 0, skipped: 0)
            switch node.result {
            case "Passed", "Expected Failure":
                counts[unit] = TestCounts(
                    passed: previous.passed + 1,
                    failed: previous.failed,
                    skipped: previous.skipped
                )
            case "Failed":
                counts[unit] = TestCounts(
                    passed: previous.passed,
                    failed: previous.failed + 1,
                    skipped: previous.skipped
                )
            case "Skipped":
                counts[unit] = TestCounts(
                    passed: previous.passed,
                    failed: previous.failed,
                    skipped: previous.skipped + 1
                )
            default: return false
            }
            nanoseconds[unit, default: 0] += Int64(max(0, node.durationInSeconds ?? 0) * 1_000_000_000)
            return true
        }
        for node in tree.testNodes where !visit(node, depth: 0) { return nil }
        return (counts, nanoseconds)
    }

    /// The per-test reach a control run's probe trace (``XcodeTestProbe``) records: for each mutant, the test units
    /// that reached it, and the mutants reached where no test of the run's targets was running (launch, a detached
    /// task, another thread, an unknown scope). A line that is not a reach record is ignored; a mutant in `outside`
    /// is not narrowed, whatever else reached it.
    private struct ProbeRecord: Decodable {
        let litmusReach: String?
        let test: String?
    }

    static func probeTrace(
        _ bytes: [UInt8],
        targets: TestTargetNames
    ) -> (byMutant: [String: Set<String>], outside: Set<String>) {
        var byMutant: [String: Set<String>] = [:]
        var outside: Set<String> = []
        let decoder = AemiJSON.JSONDecoder()
        for line in bytes.split(separator: UInt8(ascii: "\n")) where !line.isEmpty {
            guard let record = try? decoder.decode(ProbeRecord.self, from: Array(line)),
                let id = record.litmusReach, id.count == 16, id.allSatisfy(\.isHexDigit)
            else { continue }
            if let test = record.test, let unit = XcodeTestProbe.unit(test, targets: targets) {
                byMutant[id, default: []].insert(unit)
            } else {
                outside.insert(id)
            }
        }
        return (byMutant, outside)
    }
}
