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
}
