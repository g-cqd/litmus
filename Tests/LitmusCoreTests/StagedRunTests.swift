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
}
