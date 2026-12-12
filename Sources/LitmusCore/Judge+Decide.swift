internal import Contracts
internal import Foundation

extension Judge {
    /// The first run of one reached mutant, among the parallel workers, with `parallelDeadline`. With its per-test
    /// reach known, only the reaching tests run, in one process.
    func first(_ site: Mutation) async throws -> Step {
        var ledger = Ledger(site: site, baseline: expected(site), evidence: [], nanoseconds: 0)
        let first = try await stagedRun(site, "", deadline: parallelDeadline, ledger: &ledger)
        let activated = first.reached.contains(site.id)
        switch first.result.outcome {
        case .passed: return .done(ledger.passing(first))
        case .unusable: return .done(ledger.decision(.infrastructureError, first.result.reason))
        case .failed
        where activated && options.killConfirmation == .none
            && !reachRejects(site, failing: first.result.failingTests):
            return .done(ledger.decision(.killed, first.result.reason, first.result.counts))
        case .failed, .crashed, .timedOut:
            return .rerun(
                Pending(
                    site: site,
                    outcome: first.result.outcome,
                    activated: activated,
                    failingTests: first.result.failingTests,
                    evidence: ledger.evidence,
                    nanoseconds: ledger.nanoseconds
                )
            )
        }
    }

    /// A run of the mutant with all its tests: the first run (`suffix` empty) or the rerun alone. When the mutant's
    /// covering test targets mix hostless bundles with app-hosted ones (`hostedModules`), the hostless ones run first:
    /// they start in a second where an app host takes many, and most kills come from them. Only a mutant they let pass
    /// runs the app-hosted bundles, and the two runs add up to the one a single run would have made. The rerun is
    /// staged the same way, so it does not run app-hosted tests the first run never reached. Reaching tests selected
    /// per mutant are staged alike, by the target each Xcode test unit (`Target/Suite`) names.
    func stagedRun(_ site: Mutation, _ suffix: String, deadline: Int, ledger: inout Ledger) async throws -> Execution {
        typealias Stage = (modules: Set<String>?, only: [String]?)
        var stages: (quick: Stage, rest: Stage)?
        if let selection = selectionStages(site) {
            if selection.count == 2 { stages = ((nil, selection[0]), (nil, selection[1])) }
        } else if let modules = covering[site.id] {
            let hosted = modules.intersection(hostedModules), hostless = modules.subtracting(hostedModules)
            if !hosted.isEmpty, !hostless.isEmpty { stages = ((hostless, nil), (hosted, nil)) }
        }
        guard let stages else { return try await run(site, suffix, active: true, deadline: deadline, ledger: &ledger) }
        let quick = try await run(
            site,
            suffix,
            active: true,
            deadline: deadline,
            only: stages.quick.only,
            modules: stages.quick.modules,
            ledger: &ledger
        )
        guard quick.result.outcome == .passed, let quickCounts = quick.result.counts else { return quick }
        let rest = try await run(
            site,
            suffix,
            stage: "-hosted",
            active: true,
            deadline: deadline,
            only: stages.rest.only,
            modules: stages.rest.modules,
            ledger: &ledger
        )
        let counts = rest.result.counts.map {
            TestCounts(
                passed: $0.passed + quickCounts.passed,
                failed: $0.failed + quickCounts.failed,
                skipped: $0.skipped + quickCounts.skipped
            )
        }
        var merged = TestRunResult(
            outcome: rest.result.outcome,
            counts: counts,
            nanoseconds: quick.result.nanoseconds + rest.result.nanoseconds,
            evidence: quick.result.evidence + rest.result.evidence,
            reason: rest.result.reason
        )
        merged.failingTests = rest.result.failingTests
        merged.failedModule = rest.result.failedModule
        return Execution(result: merged, reached: quick.reached.union(rest.reached))
    }

    /// Proof: the stages of `Narrowing.runFails` for `u` in `Narrowing.killedNarrowed`, which `controlSelections`
    /// controls as `Narrowing.narrowed_kill_genuine` requires; the same function splits them for the runs and for the
    /// controls, so what is controlled is what is run.
    ///
    /// The runs of `site`'s reaching tests, as ``stagedRun(_:_:deadline:ledger:)`` makes them: the hostless units, then
    /// the app-hosted ones, when it has both; else one run of them all. Nil without per-test reach. Each run's tests
    /// are what a control without the mutant must pass before a kill among them is trusted (`verifySelections`).
    @Proof(.realizes, .lean("Litmus.Narrowing.runFails"))
    func selectionStages(_ site: Mutation) -> [[String]]? {
        guard let tests = selected(site) else { return nil }
        let hosted = tests.filter { $0.split(separator: "/").first.map { hostedModules.contains(String($0)) } ?? false }
        let hostless = tests.filter { !hosted.contains($0) }
        return hosted.isEmpty || hostless.isEmpty ? [tests] : [hostless, hosted]
    }

    /// Whether `pending` can be confirmed by running only its failing tests (`-confirm` + a control for those tests)
    /// concurrently across workers before any serial alone-reruns.
    func canConfirmTargeted(_ pending: Pending) -> Bool {
        pending.outcome == .failed && pending.activated && options.killConfirmation == .targeted
            && reach[pending.site.id] == nil && harness.selectsTests && !pending.failingTests.isEmpty
    }

    /// Confirms a targeted kill by running only `pending.failingTests` with the mutant active, and checking that the
    /// same tests pass without the mutant (skipping the control run when `verifiedControls` already proved those exact
    /// tests pass alone on this schema). Returns nil when the failure did not reproduce so the caller falls back to a
    /// serial whole-suite rerun alone.
    /// The single failing test used to confirm `pending` quickly; deduplicates control checks across mutants killed
    /// by the same test.
    static func confirmingTests(for pending: Pending) -> [String]? {
        pending.failingTests.first.map { [$0] }
    }

    func confirmTargeted(_ pending: Pending, verifiedControls: Set<[String]>) async throws -> Decision? {
        guard let tests = Self.confirmingTests(for: pending) else { return nil }
        let site = pending.site
        var ledger = Ledger(
            site: site,
            baseline: expected(site),
            evidence: pending.evidence,
            nanoseconds: pending.nanoseconds
        )
        let active = try await run(
            site,
            "-confirm",
            active: true,
            deadline: parallelDeadline,
            only: tests,
            ledger: &ledger
        )
        guard active.result.outcome == .failed, active.reached.contains(site.id) else { return nil }
        if !verifiedControls.contains(tests) {
            let control = try await run(
                site,
                "-control",
                active: false,
                deadline: parallelDeadline,
                only: tests,
                ledger: &ledger
            )
            guard control.result.outcome == .passed else { return nil }
        }
        let killers = active.result.failingTests.isEmpty ? tests : active.result.failingTests
        return ledger.decision(.killed, "killed by \(killers.joined(separator: ", ")), confirmed alone")
    }

    /// The rerun a first run asked for, alone on the machine, with `rerunDeadline`.
    func finish(_ pending: Pending) async throws -> Decision {
        let site = pending.site
        var ledger = Ledger(
            site: site,
            baseline: expected(site),
            evidence: pending.evidence,
            nanoseconds: pending.nanoseconds
        )
        if pending.outcome == .failed, pending.activated, options.killConfirmation == .full {
            let control = try await run(site, "-control", active: false, deadline: rerunDeadline, ledger: &ledger)
            let again = try await run(site, "-confirm", active: true, deadline: rerunDeadline, ledger: &ledger)
            guard control.result.outcome == .passed, control.result.counts == ledger.baseline,
                again.result.outcome == .failed, again.reached.contains(site.id)
            else {
                return ledger.decision(.infrastructureError, "kill not reproduced around a passing inactive control")
            }
            return ledger.decision(.killed, "two failing active runs around a passing inactive control")
        }
        if pending.outcome == .failed, pending.activated, let tests = reach[site.id], !pending.failingTests.isEmpty {
            // Proof: `Narrowing.narrowed_kill_genuine` needs the run to pass without the mutant; single-pass
            // reach is kept only for mutants whose runs passed a control (`Judge.controlSelections`).
            // Per-test reach decides without reruns (t37): each reaching test passed alone with no mutant active and
            // reached this one; a failing test among them is a kill. None among them: not the mutant's doing, and the
            // whole suite, alone, decides below.
            let killers = pending.failingTests.filter(tests.contains)
            if !killers.isEmpty {
                return ledger.decision(
                    .killed,
                    "killed by \(killers.joined(separator: ", ")), which reach the mutant (per-test reach)"
                )
            }
        } else if pending.outcome == .failed, pending.activated, harness.selectsTests, !pending.failingTests.isEmpty {
            // The failing tests alone: they must fail with the mutant and reach it, and pass without it.
            let tests = pending.failingTests
            let active = try await run(
                site,
                "-confirm",
                active: true,
                deadline: rerunDeadline,
                only: tests,
                ledger: &ledger
            )
            if active.result.outcome == .failed, active.reached.contains(site.id) {
                let control = try await run(
                    site,
                    "-control",
                    active: false,
                    deadline: rerunDeadline,
                    only: tests,
                    ledger: &ledger
                )
                guard control.result.outcome == .passed else {
                    return ledger.decision(
                        .infrastructureError,
                        "the failing tests also fail without the mutant: \(tests.joined(separator: ", "))"
                    )
                }
                let killers = active.result.failingTests.isEmpty ? tests : active.result.failingTests
                return ledger.decision(.killed, "killed by \(killers.joined(separator: ", ")), confirmed alone")
            }
            // Not reproduced by the failing tests alone, or they do not reach the mutant: the first failure was not
            // the mutant's doing. The whole suite, alone, decides.
        }
        var again = try await stagedRun(site, "-rerun", deadline: rerunDeadline, ledger: &ledger)
        var reached = again.reached.contains(site.id)
        var leftOut: [String] = []
        if again.result.outcome == .failed, !reached, harness.kind == "xcodebuild" || harness.controlsSwiftTesting {
            // The rerun stopped on suites that failed before the mutated code ran: not the mutant's doing, so flaky.
            // They are left out of one more rerun, which decides; the verdict's reason names them.
            let flaky = again.result.failingTests.filter { !skip.contains($0) }
            if !flaky.isEmpty {
                var withoutFlaky = self
                withoutFlaky.skip += flaky
                again = try await withoutFlaky.stagedRun(site, "-rerun-2", deadline: rerunDeadline, ledger: &ledger)
                reached = again.reached.contains(site.id)
                leftOut = flaky
            }
        }
        guard !leftOut.isEmpty else { return decide(pending, again, reached: reached, ledger: ledger) }
        // Without the flaky suites the test population is smaller than the baseline's, so a passing rerun is judged
        // on reach alone.
        let decision =
            again.result.outcome == .passed
            ? (reached
                ? ledger.decision(.survived, "every test passed after the mutated code ran", again.result.counts)
                : ledger.decision(.noCoverage, "the rerun did not reach the mutated code", again.result.counts))
            : decide(pending, again, reached: reached, ledger: ledger)
        return Decision(
            site: decision.site,
            verdict: decision.verdict,
            reason: decision.reason + "; left out \(leftOut.joined(separator: ", ")), which failed before the "
                + "mutated code ran",
            evidence: decision.evidence,
            nanoseconds: decision.nanoseconds,
            tests: decision.tests
        )
    }

    /// The verdict of a rerun alone.
    func decide(_ pending: Pending, _ again: Execution, reached: Bool, ledger: Ledger) -> Decision {
        switch (pending.outcome, again.result.outcome) {
        case (_, .failed) where reached: return ledger.decision(.killed, again.result.reason, again.result.counts)
        case (.crashed, .crashed) where reached:
            return ledger.decision(.crashed, "crashed twice after the mutated code ran")
        case (.timedOut, .crashed) where reached: return ledger.decision(.crashed, "crashed when rerun alone")
        case (.timedOut, .timedOut) where reached:
            return ledger.decision(.timeout, "did not finish in \(rerunDeadline) s when rerun alone")
        case (_, .passed): return ledger.passing(again)
        default:
            return ledger.decision(
                .infrastructureError,
                "first run \(pending.outcome.rawValue) (activated: \(pending.activated)), rerun alone "
                    + "\(again.result.outcome.rawValue) (activated: \(reached))"
            )
        }
    }
}
