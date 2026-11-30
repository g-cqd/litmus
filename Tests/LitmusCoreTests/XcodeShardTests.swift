import Foundation
import Testing

@testable import LitmusCore

/// A run of every covering test with no mutant active is split by test target across the simulators.
@Suite struct XcodeShardTests {
    @Test func `targets are split longest first into groups of near-equal duration`() {
        let durations: [String: Int64] = ["App": 90, "A": 40, "B": 30, "C": 20, "D": 10]
        let groups = XcodeHarness<BoundedExecutor>.split(["App", "A", "B", "C", "D"], into: 2, durations: durations)
        #expect(groups.count == 2)
        // App alone is 90; A, B and C reach 90 together; D ties and goes to the first group: 100 and 90.
        #expect(groups[0] == ["App", "D"])
        #expect(groups[1] == ["A", "B", "C"])
        // Unknown durations count as the mean of the known ones; no group is left empty.
        let unknown = XcodeHarness<BoundedExecutor>.split(["X", "Y", "Z"], into: 4, durations: [:])
        #expect(unknown.count == 3)
        #expect(unknown.reduce(Set<String>()) { $0.union($1) } == ["X", "Y", "Z"])
    }

    @Test func `merged results pass only when every group passed, and add up`() {
        func result(_ outcome: TestRunOutcome, _ passed: Int?, _ seconds: Int64, unit: String) -> TestRunResult {
            var result = TestRunResult(
                outcome: outcome,
                counts: passed.map { TestCounts(passed: $0, failed: outcome == .failed ? 1 : 0, skipped: 0) },
                nanoseconds: seconds,
                evidence: ["logs/\(unit).log"],
                reason: "\(outcome)"
            )
            result.perTestReach = ["0123456789abcdef": [unit]]
            result.testDurations = [unit: seconds]
            result.perTestCounts = [unit: TestCounts(passed: passed ?? 0, failed: 0, skipped: 0)]
            return result
        }
        let passed = XcodeHarness<BoundedExecutor>.merge([
            result(.passed, 10, 5, unit: "A/S"), result(.passed, 20, 8, unit: "B/S"),
        ])
        #expect(passed.outcome == .passed)
        #expect(passed.counts == TestCounts(passed: 30, failed: 0, skipped: 0))
        #expect(passed.nanoseconds == 8)
        #expect(passed.perTestReach["0123456789abcdef"] == ["A/S", "B/S"])
        #expect(passed.evidence == ["logs/A/S.log", "logs/B/S.log"])
        let failed = XcodeHarness<BoundedExecutor>.merge([
            result(.passed, 10, 5, unit: "A/S"), result(.failed, 3, 2, unit: "B/S"),
        ])
        #expect(failed.outcome == .failed)
        #expect(failed.reason == "failed")
        // A crash leaves no counts: the merged counts are unknown too.
        let crashed = XcodeHarness<BoundedExecutor>.merge([
            result(.failed, 3, 2, unit: "A/S"), result(.crashed, nil, 1, unit: "B/S"),
        ])
        #expect(crashed.outcome == .crashed)
        #expect(crashed.counts == nil)
    }

    @Test func `durations of a passing run are kept per target for the next split`() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "litmus-shards-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var result = TestRunResult(outcome: .passed, counts: nil, nanoseconds: 0, evidence: [], reason: "")
        result.testDurations = ["App/Login": 30, "App/Root": 20, "Kit/Parser": 5]
        XcodeHarness<BoundedExecutor>.recordDurations(result, into: directory.path)
        #expect(XcodeHarness<BoundedExecutor>.readDurations(directory.path) == ["App": 50, "Kit": 5])
    }

    @Test func `each run's reach markers end in the run's own directory`() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("litmus-markers-\(UUID().uuidString)")
            .path
        defer { try? FileManager.default.removeItem(atPath: base) }
        for directory in [base, base + "-shard-0"] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        }
        FileManager.default.createFile(atPath: base + "/0123456789abcdef", contents: Data("kept".utf8))
        FileManager.default.createFile(atPath: base + "-shard-0/0123456789abcdef", contents: nil)
        FileManager.default.createFile(atPath: base + "-shard-0/fedcba9876543210", contents: nil)
        XcodeHarness<BoundedExecutor>.moveMarkers(from: base + "-shard-0", into: base)
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: base).sorted() == [
                "0123456789abcdef", "fedcba9876543210",
            ]
        )
        #expect(FileManager.default.contents(atPath: base + "/0123456789abcdef") == Data("kept".utf8))
    }

    @Test func `the host apps are the project's own apps the test run names, UI test runners left out`() throws {
        let products = FileManager.default.temporaryDirectory.appendingPathComponent(
            "litmus-hosts-\(UUID().uuidString)"
        ).path
        defer { try? FileManager.default.removeItem(atPath: products) }
        for app in ["Debug-iphonesimulator/App.app", "Debug-iphonesimulator/AppUITests-Runner.app"] {
            try FileManager.default.createDirectory(atPath: products + "/" + app, withIntermediateDirectories: true)
        }
        let plist: [String: Any] = [
            "TestConfigurations": [
                [
                    "TestTargets": [
                        ["BlueprintName": "AppTests", "TestHostPath": "__TESTROOT__/Debug-iphonesimulator/App.app"],
                        [
                            "BlueprintName": "AppUITests",
                            "TestHostPath": "__TESTROOT__/Debug-iphonesimulator/AppUITests-Runner.app",
                            "UITargetAppPath": "__TESTROOT__/Debug-iphonesimulator/App.app",
                        ],
                        ["BlueprintName": "KitTests", "TestHostPath": "__PLATFORMS__/iPhoneSimulator.platform/xctest"],
                        ["BlueprintName": "Gone", "TestHostPath": "__TESTROOT__/Debug-iphonesimulator/Gone.app"],
                    ]
                ]
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        #expect(
            XcodeHarness<BoundedExecutor>.hostApps(in: data, products: products) == [
                products + "/Debug-iphonesimulator/App.app"
            ]
        )
    }
}

/// Answers `simctl spawn … /usr/bin/true` as scripted: a device that answers, or one that does not.
private struct SpawnExecutor: ProcessExecutor {
    let answers: Bool
    func execute(
        _ command: ToolCommand,
        directory: String,
        environment: [String: String],
        timeout: Int,
        supervision: Supervision
    ) async throws -> ProcessOutput {
        #expect(command.arguments.prefix(2) == ["simctl", "spawn"])
        return ProcessOutput(
            exitStatus: answers ? 0 : 124,
            stdout: [],
            stderr: [],
            truncated: false,
            timedOut: !answers
        )
    }
}

@Test func `a device is restarted after a timed-out run only when it no longer answers`() async throws {
    let device = PoolDevice(index: 0, udid: "D0", name: "", directory: "/tmp")
    let driver = try BuildDriver(root: "/r", scheme: "App", destination: "platform=iOS Simulator,id=D0")
    for answers in [true, false] {
        let harness = XcodeHarness(
            executor: SpawnExecutor(answers: answers),
            driver: driver,
            workspace: "/w",
            artifacts: "/tmp",
            logs: "/tmp"
        )
        #expect(await harness.answers(device) == answers)
    }
}
