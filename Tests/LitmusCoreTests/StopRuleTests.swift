import Foundation
import Synchronization
import Testing

@testable import LitmusCore

/// No more work starts once the time budget is spent or a watched disk is short; the first reason holds.
@Suite struct StopRuleTests {
    @Test func `a short disk stops new work with its reason, and the stop holds`() {
        let free = Mutex<Int64>(10 << 30)
        let rule = StopRule(end: nil, budgetSeconds: nil, floorBytes: 4 << 30, paths: ["/out", "/work"]) { path in
            path == "/work" ? free.withLock { $0 } : 100 << 30
        }
        #expect(rule.check() == nil)
        free.withLock { $0 = 1 << 30 }
        let stop = rule.check()
        #expect(stop?.kind == "disk")
        #expect(stop?.reason.contains("/work had 1024 MiB free, under the 4096 MiB floor") == true)
        // Space freed later does not restart work: the run reports what it skipped once.
        free.withLock { $0 = 10 << 30 }
        #expect(rule.check() == stop)
        #expect(rule.stop == stop)
    }

    @Test func `the time budget stops work that would start past it`() {
        let now = ContinuousClock.now
        let rule = StopRule(end: now + .seconds(60), budgetSeconds: 60, floorBytes: 0, paths: ["/out"]) { _ in 0 }
        #expect(rule.check(startingBy: now) == nil)
        let stop = rule.check(startingBy: now + .seconds(61))
        #expect(stop == StopRule.Stop(kind: "time", reason: "the time budget (60 s) ran out"))
    }

    @Test func `a floor of zero checks nothing, and an unreadable volume does not stop`() {
        let unchecked = StopRule(end: nil, budgetSeconds: nil, floorBytes: 0, paths: ["/out"]) { _ in 0 }
        #expect(unchecked.check() == nil)
        let unreadable = StopRule(end: nil, budgetSeconds: nil, floorBytes: 1 << 30, paths: ["/out"]) { _ in nil }
        #expect(unreadable.check() == nil)
        // The real figure for a directory that does not exist yet comes from its nearest existing ancestor.
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("litmus-\(UUID().uuidString)/a/b")
        #expect((StopRule.availableBytes(missing.path) ?? 0) > 0)
    }
}
