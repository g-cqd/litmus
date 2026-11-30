internal import AemiRuntime
internal import Foundation

extension RunSession {
    /// The harness the baseline settled on, its worker pool, and the judge over them, before deadlines exist.
    struct BaselineRun {
        var harness: any TestHarness
        var allowedWorkers: Int
        var pool: ResourcePool<WorkerSlot>
        var judge: Judge
        var execution: Judge.Execution
        var suiteCPU: Double
        var counts = TestCounts(passed: 0, failed: 0, skipped: 0)
        /// Tests that failed the unmodified suite once and passed it when run again, left out of every run.
        var flaky: [String] = []
        /// Whether the baseline records per-test reach: its reruns record it too, or a retried baseline would narrow
        /// nothing.
        var collectsReach = false
    }

    /// The baseline from the current build (unmutated, or a schema with no mutant active): harness, workers,
    /// flaky tests, deadlines, and the judge every mutant is decided by.
    func establish() async throws -> Established {
        phase = clock.now
        startSimulatorPool(extraSimulators: false)
        if let bootTask {
            await bootTask.value
            self.bootTask = nil
        }
        let harness = try await baselineHarness()
        account("discovery", since: phase)
        phase = clock.now
        let singlePassReach = options.perTestReach && harness.selectsTests && harness.recordsPerTestReach
        var run = try await runBaseline(on: harness, singlePassReach: singlePassReach)
        account("tests", since: phase)
        guard run.execution.result.outcome == .passed, let counts = run.execution.result.counts, counts.passed > 0
        else {
            let failing = run.execution.result.failingTests
            throw LitmusFailure(
                "unmutated suite did not pass with executed tests: \(run.execution.result.reason)"
                    + (failing.isEmpty ? "" : " (\(failing.joined(separator: ", ")))")
            )
        }
        run.counts = counts
        try shareSimulatorWorkers(&run)
        try shareUISessions(&run)
        // The Swift Testing test functions, from the baseline's event streams (for `perTestReach`).
        let testFunctions =
            options.perTestReach ? Runner.testFunctions(in: run.execution.result.evidence, logs: output) : []
        let flaky = try await run.flaky + removeFlakyTests(&run, singlePassReach: singlePassReach)
        let limits = deadlines(for: run)
        recordPolicy(run, limits, flaky: flaky)
        let judge = try assembleJudge(run, limits, flaky: flaky)
        return Established(
            judge: judge,
            counts: run.counts,
            deadline: limits.deadline,
            workerCount: limits.workers,
            testFunctions: testFunctions,
            baseline: run.execution
        )
    }

    /// The harness for this run's destination; with `--simulators` above 1, `xcodebuild` over a simulator fleet.
    func baselineHarness() async throws -> any TestHarness {
        var notes: [String] = []
        var harness = try await runner.makeHarness(
            driver: driver,
            options: options,
            workspace: snapshot.root,
            artifacts: artifacts,
            logs: logs,
            fleet: nil,
            notes: &notes
        )
        if harness is XcodeHarness<Executor>, options.perTestReach {
            // Per-test reach under xcodebuild: the probe names the test that reached each mutant, so a mutant runs only
            // the tests that reach it, and its narrowed survivors are rechecked against every covering module.
            switch await XcodeTestProbe.build(
                destination: driver.destination,
                into: artifacts,
                executor: runner.executor,
                logs: logs
            ) {
            case .success(let probe): testProbe = probe
            case .failure(let failure):
                notes.append(
                    "per-test reach not recorded under xcodebuild: \(failure.description); mutants run every covering module"
                )
            }
            if testProbe != nil, options.simulators <= 1 { harness = xcodeHarness(fleet: nil) }
        }
        if harness is XcodeHarness<Executor>, options.simulators > 1 {
            startSimulatorPool(extraSimulators: true)
            harness = xcodeHarness(fleet: await simulatorFleet(notes: &notes))
        } else if options.simulators > 1 {
            if resolvedDevice != nil {
                notes.append(
                    "--simulators \(options.simulators) pool skipped: simulator-direct runs concurrent workers on the booted destination simulator without extra simulator boots"
                )
            } else {
                notes.append(
                    "--simulators \(options.simulators) ignored: the run is not on an iOS Simulator destination"
                )
            }
        }
        artifact.notes += notes
        return harness
    }

    func xcodeHarness(fleet: SimulatorFleet?) -> XcodeHarness<Executor> {
        XcodeHarness(
            executor: executor,
            driver: driver,
            workspace: snapshot.root,
            artifacts: artifacts,
            logs: logs,
            fleet: fleet,
            keepResultBundles: options.keepResultBundles,
            probe: testProbe
        )
    }

    /// A judge for `harness` with placeholder deadlines, for baseline runs only.
    func makeJudge(for harness: any TestHarness) throws -> (
        allowedWorkers: Int, pool: ResourcePool<WorkerSlot>, judge: Judge
    ) {
        let allowedWorkers = min(options.jobs, harness.maximumWorkers)
        let workers = self.workers
        let pool = try ResourcePool(count: allowedWorkers) { index in
            try WorkerSlot(root: workers, index: index)
        }
        let judge = Judge(
            harness: harness,
            pool: pool,
            options: options,
            counter: counter,
            baseline: TestCounts(passed: 0, failed: 0, skipped: 0),
            deadline: options.timeoutCap,
            parallelDeadline: options.timeoutCap,
            rerunDeadline: options.timeoutCap
        )
        return (allowedWorkers, pool, judge)
    }

    /// The unmutated suite on `harness`, falling back to `xcodebuild` and quarantining failing targets as allowed.
    func runBaseline(on harness: any TestHarness, singlePassReach: Bool) async throws -> BaselineRun {
        let made = try makeJudge(for: harness)
        var judge = made.judge
        // A target quarantined by an earlier schema's baseline stays out.
        if options.skipFailingTargets { judge.quarantined = Set(quarantined.keys) }
        let usageBefore = ChildUsage.cpuSeconds()
        let execution = try await judge.execute(
            name: "baseline",
            activeID: "",
            deadline: options.baselineTimeout,
            collectPerTestReach: singlePassReach
        )
        var run = BaselineRun(
            harness: harness,
            allowedWorkers: made.allowedWorkers,
            pool: made.pool,
            judge: judge,
            execution: execution,
            suiteCPU: ChildUsage.cpuSeconds() - usageBefore,
            collectsReach: singlePassReach
        )
        // The helper `xcodebuild` replaced, retried once `xcodebuild` has quarantined the targets that truly fail.
        let fellBackFrom = try await fallBackToXcodebuild(&run)
        try await dropStalledFleet(&run)
        try await retryCrashedBaseline(&run)
        try await retryFailedBaseline(&run, singlePassReach: singlePassReach)
        if options.skipFailingTargets, run.harness.selectsModules {
            try await quarantineFailingTargets(&run, helper: fellBackFrom, singlePassReach: singlePassReach)
        }
        return run
    }

    /// App-hosted unit tests that depend on UIApplication or host-app resources cannot run without launching the
    /// `.app`: when the simulator helper fails them, `xcodebuild` runs the baseline instead of failing the run.
    func fallBackToXcodebuild(_ run: inout BaselineRun) async throws -> SimulatorDirectHarness<Executor>? {
        guard run.execution.result.outcome != .passed || (run.execution.result.counts?.passed ?? 0) == 0,
            let direct = run.harness as? SimulatorDirectHarness<Executor>, direct.hasAppHostedTargets
        else { return nil }
        // The helper's "pool skipped" note no longer holds: xcodebuild uses the pool.
        artifact.notes.removeAll { $0.hasPrefix("--simulators \(options.simulators) pool skipped") }
        artifact.notes.append(
            "simulator helper could not pass the app-hosted baseline (\(run.execution.result.reason)); falling back to xcodebuild"
        )
        var notes: [String] = []
        if options.simulators > 1 { startSimulatorPool(extraSimulators: true) }
        let fleet = await simulatorFleet(notes: &notes)
        artifact.notes += notes
        run.harness = xcodeHarness(fleet: fleet)
        let made = try makeJudge(for: run.harness)
        (run.allowedWorkers, run.pool, run.judge) = (made.allowedWorkers, made.pool, made.judge)
        try await rerunBaseline(&run, name: "baseline-xcodebuild")
        return direct
    }

    /// `--skip-failing-targets`: one module at a time, as each failing bundle ends its run, so the next one shows on
    /// the rerun. A helper `xcodebuild` replaced gets another chance without the quarantined targets.
    func quarantineFailingTargets(
        _ run: inout BaselineRun,
        helper: SimulatorDirectHarness<Executor>?,
        singlePassReach: Bool
    ) async throws {
        run.judge.quarantined = Set(quarantined.keys)
        for attempt in 1...64 {
            guard run.execution.result.outcome != .passed || (run.execution.result.counts?.passed ?? 0) == 0,
                let module = Self.failedModule(run.execution.result), quarantined[module] == nil
            else { break }
            quarantined[module] = run.execution.result.reason
            run.judge.quarantined.insert(module)
            artifact.notes.append(
                "test target \(module) failed unmutated (\(run.execution.result.reason)) and was excluded "
                    + "(--skip-failing-targets); mutants only it covers are not run"
            )
            run.execution = try await run.judge.execute(
                name: "baseline-quarantine-\(attempt)",
                activeID: "",
                deadline: options.baselineTimeout,
                collectPerTestReach: singlePassReach
            )
        }
        // The helper failed on a target `xcodebuild` also fails: without the quarantined targets it may pass, and
        // it is much faster. A target that fails only under the helper keeps the run on `xcodebuild`.
        guard let helper, !quarantined.isEmpty, run.execution.result.outcome == .passed else { return }
        let made = try makeJudge(for: helper)
        var helperJudge = made.judge
        helperJudge.quarantined = Set(quarantined.keys)
        let retry = try await helperJudge.execute(
            name: "baseline-helper-quarantined",
            activeID: "",
            deadline: options.baselineTimeout,
            collectPerTestReach: singlePassReach
        )
        guard retry.result.outcome == .passed, (retry.result.counts?.passed ?? 0) > 0 else { return }
        run.harness = helper
        (run.allowedWorkers, run.pool, run.judge) = (made.allowedWorkers, made.pool, helperJudge)
        run.execution = retry
        artifact.notes.append("simulator helper passes without the quarantined test target(s); back on the helper")
    }

    /// The simulator helper ran the baseline: its bundles can be served by shared workers too (the helper's serve
    /// mode), decided per batch like the macOS ones. Wrapped only now, once the helper is the harness that stays.
    func shareSimulatorWorkers(_ run: inout BaselineRun) throws {
        guard options.sharedProcess != .off, let simulator = run.harness as? SimulatorDirectHarness<Executor> else {
            return
        }
        let scratch = artifacts + "/shared-process"
        try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
        let helperPath = simulator.helper.helper
        let shared = SharedProcessHarness(
            direct: simulator,
            helper: { helperPath },
            scratch: scratch,
            token: options.environmentToken,
            mode: options.sharedProcess
        )
        try adopt(shared, into: &run)
    }

    /// `xcodebuild` on one destination with UI test bundles: a batch's UI-test first runs share one session, one
    /// test-plan configuration per mutant (`UISessionHarness`).
    func shareUISessions(_ run: inout BaselineRun) throws {
        guard options.sharedProcess != .off, let xcode = run.harness as? XcodeHarness<Executor>, xcode.fleet == nil,
            try UISessionHarness<Executor>.hasUITests(products: artifacts + "/DerivedData/Build/Products")
        else { return }
        try adopt(UISessionHarness(inner: xcode), into: &run)
    }

    /// `harness` replaces the baseline's, with a judge over it that keeps the quarantined targets.
    func adopt(_ harness: any TestHarness, into run: inout BaselineRun) throws {
        let quarantinedNow = run.judge.quarantined
        run.harness = harness
        let made = try makeJudge(for: harness)
        (run.allowedWorkers, run.pool, run.judge) = (made.allowedWorkers, made.pool, made.judge)
        run.judge.quarantined = quarantinedNow
    }

    /// A baseline that timed out on a simulator made for this run: such a device may never take the tests (a clone of
    /// a simulator caught mid-boot, a first boot still migrating data). The run retries once on the destination's own
    /// simulator, alone, and keeps it.
    func dropStalledFleet(_ run: inout BaselineRun) async throws {
        guard run.execution.result.outcome == .timedOut, let xcode = run.harness as? XcodeHarness<Executor>,
            xcode.fleet != nil
        else { return }
        artifact.notes.append(
            "the unmodified suite timed out on a simulator made for this run; retried on the destination's own "
                + "simulator, which the run keeps"
        )
        await teardownSimulators()
        try adopt(xcodeHarness(fleet: nil), into: &run)
        try await rerunBaseline(&run, name: "baseline-destination")
    }

    /// An unmodified suite whose test host crashed is run once more: a crash can be the machine or a test's own race,
    /// and it would end the run with no verdict at all. A second crash ends it as before. Mutants are unaffected:
    /// a crash verdict is always confirmed by a fresh run alone.
    func retryCrashedBaseline(_ run: inout BaselineRun) async throws {
        guard run.execution.result.outcome == .crashed else { return }
        let first = run.execution.result
        try await rerunBaseline(&run, name: "baseline-crash-retry")
        let failing = first.failingTests.isEmpty ? "" : " in \(first.failingTests.joined(separator: ", "))"
        artifact.notes.append(
            "the unmodified suite's test host crashed\(failing); run once more: "
                + (run.execution.result.outcome == .passed ? "it passed" : run.execution.result.reason)
        )
    }

    /// An unmodified suite with failing tests is run once more when the harness can leave tests out: tests that pass
    /// the second time are flaky (a shared machine's network or timing, not the code), and are left out of every run so
    /// they can neither kill nor save a mutant. Tests that fail again end the run as before.
    func retryFailedBaseline(_ run: inout BaselineRun, singlePassReach: Bool) async throws {
        let first = run.execution.result
        guard first.outcome == .failed, !first.failingTests.isEmpty,
            run.harness.kind == "xcodebuild" || run.harness.controlsSwiftTesting
        else { return }
        try await rerunBaseline(&run, name: "baseline-failure-retry")
        let failing = first.failingTests.joined(separator: ", ")
        guard run.execution.result.outcome == .passed else {
            artifact.notes.append(
                "the unmodified suite failed in \(failing); run once more: \(run.execution.result.reason)"
            )
            return
        }
        artifact.notes.append(
            "\(first.failingTests.count) suite(s) failed the unmodified run, then passed when run again; left out of "
                + "every run as flaky: \(failing)"
        )
        run.flaky = first.failingTests
        try await rebaseline(&run, without: first.failingTests, singlePassReach: singlePassReach)
    }

    /// The unmodified suite once more on `run`'s judge, which becomes its execution and suite cost.
    func rerunBaseline(_ run: inout BaselineRun, name: String) async throws {
        let usageBefore = ChildUsage.cpuSeconds()
        run.execution = try await run.judge.execute(
            name: name,
            activeID: "",
            deadline: options.baselineTimeout,
            collectPerTestReach: run.collectsReach && run.harness.recordsPerTestReach
        )
        run.suiteCPU = ChildUsage.cpuSeconds() - usageBefore
    }
}
