import AemiRuntime
import Foundation
import Synchronization
import Testing

@testable import LitmusCore

/// A mutant whose covering test targets mix hostless and app-hosted bundles runs the hostless ones first.
@Suite struct StagedRunTests {
    func judge(_ harness: ReachTests.ScriptedHarness) throws -> Judge {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("litmus-staged-" + UUID().uuidString)
        let pool = try ResourcePool(count: 1) { index in try WorkerSlot(root: root.path, index: index) }
        var judge = Judge(
            harness: harness,
            pool: pool,
            options: RunOptions(),
            counter: RunCounter(),
            baseline: TestCounts(passed: 30, failed: 0, skipped: 0),
            deadline: 5,
            parallelDeadline: 5,
            rerunDeadline: 10
        )
        judge.covering = [ReachTests().site.id: ["Lib", "App"]]
        judge.hostedModules = ["App"]
        judge.baselineByModule = [
            "Lib": TestCounts(passed: 10, failed: 0, skipped: 0),
            "App": TestCounts(passed: 20, failed: 0, skipped: 0),
        ]
        return judge
    }

    @Test func `a kill by the hostless bundles never starts the app-hosted ones`() async throws {
        let harness = ReachTests.ScriptedHarness { request in
            request.onlyModules == ["Lib"]
                ? ReachTests.result(.failed, failing: ["LibTests/Suite"]) : ReachTests.result(.passed, passed: 20)
        }
        let step = try await judge(harness).first(ReachTests().site)
        guard case .rerun(let pending) = step else { Issue.record("expected a kill to confirm"); return }
        #expect(pending.failingTests == ["LibTests/Suite"])
        #expect(harness.requests.withLock { $0.map(\.onlyModules) } == [["Lib"]])
    }

    @Test func `a mutant the hostless bundles let pass runs the app-hosted ones, and the two add up`() async throws {
        let harness = ReachTests.ScriptedHarness { request in
            ReachTests.result(.passed, passed: request.onlyModules == ["Lib"] ? 10 : 20)
        }
        let step = try await judge(harness).first(ReachTests().site)
        guard case .done(let decision) = step else { Issue.record("expected a decision"); return }
        #expect(decision.verdict == .survived)
        #expect(decision.tests == TestCounts(passed: 30, failed: 0, skipped: 0))
        #expect(harness.requests.withLock { $0.map(\.onlyModules) } == [["Lib"], ["App"]])
    }

    @Test func `the rerun alone is staged like the first run, so app-hosted tests it never reached stay out`()
        async throws
    {
        let harness = ReachTests.ScriptedHarness { request in
            request.onlyModules == ["Lib"] ? ReachTests.result(.failed) : ReachTests.result(.passed, passed: 20)
        }
        let judge = try judge(harness)
        guard case .rerun(let pending) = try await judge.first(ReachTests().site) else {
            Issue.record("expected a rerun")
            return
        }
        let decision = try await judge.finish(pending)
        #expect(decision.verdict == .killed)
        #expect(harness.requests.withLock { $0.map(\.onlyModules) } == [["Lib"], ["Lib"]])
    }

    @Test func `suites that fail the rerun before the mutant runs are left out of one more rerun`() async throws {
        let harness = ReachTests.ScriptedHarness(
            kind: "xcodebuild",
            controlsSwiftTesting: false,
            reaches: { request in request.name.hasSuffix("-rerun") == false }
        ) { request in
            if request.name.hasSuffix("-rerun") { return ReachTests.result(.failed, failing: ["LibTests/Flaky"]) }
            if request.name.contains("-rerun-2") {
                return ReachTests.result(.passed, passed: request.onlyModules == ["Lib"] ? 8 : 20)
            }
            return ReachTests.result(.failed)
        }
        let judge = try judge(harness)
        guard case .rerun(let pending) = try await judge.first(ReachTests().site) else {
            Issue.record("expected a rerun")
            return
        }
        let decision = try await judge.finish(pending)
        #expect(decision.verdict == .survived)
        #expect(decision.reason.contains("left out LibTests/Flaky, which failed before the mutated code ran"))
        let reruns = harness.requests.withLock { $0.filter { $0.name.contains("-rerun-2") } }
        #expect(reruns.map(\.skipSwiftTesting) == [["LibTests/Flaky"], ["LibTests/Flaky"]])
    }

    /// The judge with per-test reach: the mutant's reaching tests are a package suite and an app-hosted suite.
    func reaching(_ harness: ReachTests.ScriptedHarness) throws -> Judge {
        var judge = try judge(harness)
        judge.reach = [ReachTests().site.id: ["Lib/ParserTests", "App/LoginTests"]]
        judge.testCounts = [
            "Lib/ParserTests": TestCounts(passed: 3, failed: 0, skipped: 0),
            "App/LoginTests": TestCounts(passed: 4, failed: 0, skipped: 0),
        ]
        return judge
    }

    @Test func `reaching tests are staged like modules: a kill by the package suite never starts the app`()
        async throws
    {
        let harness = ReachTests.ScriptedHarness(kind: "xcodebuild", controlsSwiftTesting: false) { request in
            request.onlySwiftTesting == ["Lib/ParserTests"]
                ? ReachTests.result(.failed, failing: ["Lib/ParserTests"]) : ReachTests.result(.passed, passed: 4)
        }
        _ = try await reaching(harness).first(ReachTests().site)
        #expect(harness.requests.withLock { $0.map(\.onlySwiftTesting) } == [["Lib/ParserTests"]])
        #expect(harness.requests.withLock { $0.map(\.onlyModules) } == [nil])
    }

    @Test func `reaching tests the package suite lets pass run the app-hosted suite, and the two add up`()
        async throws
    {
        let harness = ReachTests.ScriptedHarness(kind: "xcodebuild", controlsSwiftTesting: false) { request in
            ReachTests.result(.passed, passed: request.onlySwiftTesting == ["Lib/ParserTests"] ? 3 : 4)
        }
        let step = try await reaching(harness).first(ReachTests().site)
        guard case .done(let decision) = step else { Issue.record("expected a decision"); return }
        #expect(decision.verdict == .survived)
        #expect(decision.tests == TestCounts(passed: 7, failed: 0, skipped: 0))
        #expect(
            harness.requests.withLock { $0.map(\.onlySwiftTesting) } == [["Lib/ParserTests"], ["App/LoginTests"]]
        )
    }

    @Test func `a run of reaching tests that fails without the mutant is not trusted: the mutant runs its modules`()
        async throws
    {
        let other = Mutation(
            id: "fedcba9876543210",
            path: "Other.swift",
            line: 1,
            column: 1,
            operatorID: .replaceRelational,
            start: 0,
            end: 1,
            original: "<",
            replacement: ">",
            sourceFingerprint: ""
        )
        let harness = ReachTests.ScriptedHarness(kind: "xcodebuild", controlsSwiftTesting: false) { request in
            // Alone, App/LoginTests fails without any mutant: it relied on another suite's state.
            request.onlySwiftTesting == ["App/LoginTests"]
                ? ReachTests.result(.failed, failing: ["App/LoginTests"]) : ReachTests.result(.passed, passed: 3)
        }
        var judge = try reaching(harness)
        judge.reach[other.id] = ["Lib/ParserTests"]
        judge.covering[other.id] = ["Lib"]
        let dropped = try await judge.controlSelections([ReachTests().site, other], name: "schema-1", workers: 1)
        #expect(dropped == 1)
        #expect(judge.reach[ReachTests().site.id] == nil)
        #expect(judge.reach[other.id] == ["Lib/ParserTests"])
        // One control per distinct run, as the narrowed runs make them: the package suite, then the app-hosted one.
        #expect(
            harness.requests.withLock {
                $0.map(\.onlySwiftTesting).sorted { ($0 ?? []).joined() < ($1 ?? []).joined() }
            }
                == [["App/LoginTests"], ["Lib/ParserTests"]]
        )
    }

    @Test func `selection controls already verified in an earlier batch are reused without re-running`() async throws {
        let harness = ReachTests.ScriptedHarness(kind: "xcodebuild", controlsSwiftTesting: false) { request in
            ReachTests.result(.passed, passed: request.onlySwiftTesting == ["App/LoginTests"] ? 4 : 3)
        }
        var judge = try reaching(harness)
        let site = ReachTests().site
        var verified: Set<[String]> = []
        let first = try await judge.controlSelections([site], name: "schema-1", workers: 1, alreadyVerified: &verified)
        #expect(first == 0)
        #expect(harness.requests.withLock { $0.count } == 2)
        // A second batch whose mutants share the same reaching stages runs zero new controls.
        let second = try await judge.controlSelections([site], name: "schema-2", workers: 1, alreadyVerified: &verified)
        #expect(second == 0)
        #expect(harness.requests.withLock { $0.count } == 2)
    }
}
