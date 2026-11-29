internal import Foundation
internal import SourceCorpus

/// Runs `xcodebuild test-without-building` against the built `.xctestrun`, with the selector and marker directory in
/// every test target's environment. One worker: a destination runs one suite at a time.
public struct XcodeHarness<Executor: ProcessExecutor>: TestHarness {
    let executor: Executor
    let driver: BuildDriver
    let workspace: String
    let artifacts: String
    let logs: String
    /// Simulators Litmus made, one worker each; nil runs on the driver's one destination.
    let fleet: SimulatorFleet?
    /// Keep every run's result bundle (hundreds of MiB each on a real app); the summary is kept either way.
    let keepResultBundles: Bool
    /// Litmus's test probe (``XcodeTestProbe``), inserted into the test processes of runs that collect per-test reach;
    /// nil records none.
    let probe: String?
    public var kind: String { "xcodebuild" }
    /// `-only-testing:<target>`, with counts per test bundle from the result bundle.
    public var capabilities: HarnessCapabilities {
        // `selectsTests`: a kill is confirmed by rerunning only its failing suite (`-only-testing:Target/Suite`), not
        // the whole plan alone.
        HarnessCapabilities(
            maximumWorkers: fleet?.count ?? 1,
            selectsTests: true,
            selectsModules: true,
            recordsPerTestReach: probe != nil
        )
    }

    public init(
        executor: Executor,
        driver: BuildDriver,
        workspace: String,
        artifacts: String,
        logs: String,
        fleet: SimulatorFleet? = nil,
        keepResultBundles: Bool = false,
        probe: String? = nil
    ) {
        self.executor = executor
        self.driver = driver
        self.workspace = workspace
        self.artifacts = artifacts
        self.logs = logs
        self.fleet = fleet
        self.keepResultBundles = keepResultBundles
        self.probe = probe
    }

    public func run(_ request: TestRunRequest) async throws -> TestRunResult {
        guard let fleet, fleet.count > 1 else { return try await run(request, on: nil) }
        if let shards = try shards(for: request, workers: fleet.count) {
            return try await runSharded(request, shards: shards, fleet: fleet)
        }
        return try await fleet.withDevice { device in
            let result = try await self.run(request, on: device)
            return (result, result.outcome == .crashed || result.outcome == .timedOut)
        }
    }

    /// One run, on the driver's destination or on a worker's own simulator and DerivedData.
    func run(_ request: TestRunRequest, on device: PoolDevice?) async throws -> TestRunResult {
        let start = ContinuousClock.now
        func elapsedNanoseconds() -> Int64 { nanoseconds(since: start) }
        let bundle = "\(logs)/\(request.name).xcresult"
        // Workers share the build products: no schema is built while tests run, and a test run only reads them. Each
        // worker writes its own DerivedData, so concurrent runs never share xcodebuild's state.
        let products = artifacts + "/DerivedData/Build/Products"
        var derivedData: String?
        if let device {
            derivedData = device.directory + "/DerivedData"
            try FileManager.default.createDirectory(atPath: derivedData ?? "", withIntermediateDirectories: true)
        }
        // Per-test reach: the probe names the running test next to each mutant reached, in a trace Litmus creates (the
        // runtime only appends).
        let trace = request.collectPerTestReach && probe != nil ? "\(logs)/\(request.name).reach.jsonl" : nil
        if let trace { _ = FileManager.default.createFile(atPath: trace, contents: nil) }
        let (xctestrun, targets) = try preparedTestRun(
            output: "\(logs)/\(request.name).xctestrun",
            request: request,
            products: products,
            trace: trace
        )
        // With fail-fast, Xcode's event stream shows the first failed test, and the run stops there.
        let stream = request.failFast ? "\(logs)/\(request.name).stream.jsonl" : nil
        if let stream { _ = FileManager.default.createFile(atPath: stream, contents: nil) }
        let command = try driver.testCommand(
            workspace: workspace,
            artifacts: artifacts,
            result: bundle,
            xctestrun: xctestrun,
            onlyTesting: request.onlySwiftTesting ?? request.onlyModules.map { Array($0) },
            skipTesting: Array(request.skipModules) + request.skipSwiftTesting,
            resultStream: stream,
            destination: device?.destination,
            derivedData: derivedData
        )
        var supervision = Self.supervision(request.supervision)
        if let stream { supervision.monitor = XcodeResultStream.monitor(path: stream) }
        // The simulator's test host is outside `xcodebuild`'s session, and is ended after the run through the token its
        // `.xctestrun` environment carries.
        let output = try await executor.execute(
            command,
            directory: driver.executionDirectory(workspace: workspace),
            environment: subjectEnvironment(request),
            timeout: request.deadline,
            supervision: supervision
        )
        try writeLog(output, path: "\(logs)/\(request.name).log")
        var evidence = ["logs/\(request.name).log"]
        func discardBundle() { if !keepResultBundles { try? FileManager.default.removeItem(atPath: bundle) } }
        func result(_ outcome: TestRunOutcome, _ counts: TestCounts?, _ reason: String) -> TestRunResult {
            TestRunResult(
                outcome: outcome,
                counts: counts,
                nanoseconds: elapsedNanoseconds(),
                evidence: evidence,
                reason: reason
            )
        }
        if output.stopReason == failFastReason, let stream {
            // Stopped at the first failed test or host crash: the bundle is incomplete, and the stream names why.
            let scanned = (try? BoundedFileReader.read(path: stream, cap: 64 << 20)).map(XcodeResultStream.scan)
            evidence.append("logs/\(request.name).stream.jsonl")
            discardBundle()
            if scanned?.crashed == true {
                return result(.crashed, nil, hostCrashReason)
            }
            var stopped = result(.failed, nil, "an Xcode test failed (stopped early)")
            stopped.failingTests = scanned?.failedTests ?? []
            return stopped
        }
        if let stream { try? FileManager.default.removeItem(atPath: stream) }
        if output.timedOut {
            discardBundle()
            return result(.timedOut, nil, "xcodebuild exceeded \(request.deadline) s")
        }
        let summary = try await resultTool("summary", bundle: bundle)
        guard summary.exitStatus == 0, !summary.truncated, let counts = try? TestEvidence.xcresult(summary.stdout)
        else {
            // Kept whatever the options say: it is what a person debugging an unusable run looks at.
            evidence.append("logs/\(request.name).xcresult")
            let stopped = output.stopReason.map { ", stopped: \($0)" } ?? ""
            return result(
                .unusable,
                nil,
                "xcresult summary unavailable (xcodebuild exit \(output.exitStatus)\(stopped))"
            )
        }
        try Data(summary.stdout).write(
            to: URL(fileURLWithPath: "\(logs)/\(request.name).summary.json"),
            options: .atomic
        )
        evidence += ["logs/\(request.name).summary.json"]
        if keepResultBundles { evidence.append("logs/\(request.name).xcresult") }
        // Counts per test bundle, what `-only-testing` selections are checked against; left out unless they add up
        // to the summary's.
        let tests = try await resultTool("tests", bundle: bundle)
        var modules: [String: TestCounts] = [:]
        if tests.exitStatus == 0, !tests.truncated, let parsed = TestEvidence.xcresultModules(tests.stdout) {
            let sum = parsed.values.reduce(into: (0, 0, 0)) {
                $0 = ($0.0 + $1.passed, $0.1 + $1.failed, $0.2 + $1.skipped)
            }
            if sum == (counts.passed, counts.failed, counts.skipped) { modules = parsed }
        }
        discardBundle()
        func finished(_ outcome: TestRunOutcome, _ reason: String) -> TestRunResult {
            var finished = result(outcome, counts, reason)
            finished.moduleCounts = modules
            if outcome == .passed, let trace, tests.exitStatus == 0, !tests.truncated,
                let units = TestEvidence.xcresultUnits(tests.stdout),
                let bytes = try? BoundedFileReader.read(path: trace, cap: 64 << 20)
            {
                let reach = TestEvidence.probeTrace(bytes, targets: targets)
                finished.perTestReach = reach.byMutant
                finished.outsideTests = reach.outside
                finished.perTestCounts = units.counts
                finished.testDurations = units.nanoseconds
                finished.evidence.append("logs/\(request.name).reach.jsonl")
            }
            if outcome != .passed {
                finished.failingTests = TestEvidence.xcresultFailedSuites(summary.stdout)
                // xcodebuild runs every bundle: the summary's first failing target, else a bundle with failures.
                finished.failedModule =
                    TestEvidence.xcresultFailedTargets(summary.stdout).first
                    ?? modules.filter { $0.value.failed > 0 }.keys.sorted().first
            }
            return finished
        }
        if counts.failed > 0 {
            // A crashed runner or host fails every test it was running: a crash, which is rerun as one.
            return TestEvidence.xcresultCrashed(summary.stdout)
                ? finished(.crashed, "the test runner or host crashed") : finished(.failed, "a test failed")
        }
        if output.exitStatus != 0 { return finished(.unusable, "xcodebuild exited \(output.exitStatus)") }
        return finished(.passed, "every test passed")
    }

    /// `base` without its memory limit, which covers only `xcodebuild`'s session: the test hosts run in the simulator,
    /// outside it, so the limit cannot catch a mutant's runaway allocation and only stops `xcodebuild` as its own
    /// memory grows with the suite's output (an app of fourteen bundles: 4 GiB after four).
    static func supervision(_ base: Supervision) -> Supervision {
        var supervision = base
        supervision.memoryLimitBytes = nil
        return supervision
    }

    /// `xcresulttool get test-results <report>` of `bundle`, compact JSON.
    func resultTool(_ report: String, bundle: String) async throws -> ProcessOutput {
        try await executor.execute(
            ToolCommand(
                executable: "/usr/bin/xcrun",
                arguments: ["xcresulttool", "get", "test-results", report, "--path", bundle, "--compact"]
            ),
            directory: driver.executionDirectory(workspace: workspace),
            environment: subjectEnvironment(nil),
            timeout: 60
        )
    }

    /// PropertyListSerialization supplies heterogeneous SDK data; the untyped boundary is contained here.
    /// Xcode-relative paths are absolutised before moving the plist outside Build/Products.
    private func preparedTestRun(
        output: String,
        request: TestRunRequest,
        products: String,
        trace: String?
    ) throws -> (path: String, targets: TestTargetNames) {
        let (patched, targets) = try testRunPlist(request: request, products: products, trace: trace)
        let data = try PropertyListSerialization.data(fromPropertyList: patched, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: output), options: .atomic)
        return (output, targets)
    }

    /// The built `.xctestrun`, with `request`'s environment in every test target, and its targets' names. With a
    /// `trace`, the probe is inserted into every test process and writes there.
    func testRunPlist(
        request: TestRunRequest,
        products: String,
        trace: String? = nil
    ) throws -> (plist: Any, targets: TestTargetNames) {
        let candidates = try FileManager.default.contentsOfDirectory(atPath: products)
            .filter { $0.hasSuffix(".xctestrun") }.sorted()
        guard candidates.count == 1, let file = candidates.first else {
            throw LitmusFailure("expected exactly one .xctestrun artifact; found \(candidates.count)")
        }
        let bytes = try BoundedFileReader.read(path: products + "/" + file, cap: 4 << 20)
        try XcodeTestConfiguration.validateTestRun(bytes, path: products + "/" + file)
        // SAFETY: the API is marked unsafe for its optional output pointer. We pass nil;
        // the input is owned bounded Data, and no caller-provided pointer is dereferenced or retained.
        let plist = try unsafe PropertyListSerialization.propertyList(from: Data(bytes), options: [], format: nil)
        var injected = subjectEnvironment(request)
        var insert: String?
        if let trace, let probe {
            injected[ActivationEnvironment.key(ActivationEnvironment.testTracePath, token: request.environmentToken)] =
                trace
            insert = probe
        }
        let (patched, patchedTargets) = try Self.patchTestRunPlist(
            plist,
            injected: injected,
            products: products,
            insert: insert
        )
        guard patchedTargets > 0 else {
            throw LitmusFailure(
                "zero supported test targets in \(products)/\(file); scheme \(driver.scheme ?? "unknown"). Check the selected test plan and containerPath; for nested packages use --package-path."
            )
        }
        return (patched, TestTargetNames.of(plist))
    }

    /// Rewrites `EnvironmentVariables`, `TestingEnvironmentVariables`, and (for UI test bundles)
    /// `UITargetAppEnvironmentVariables` so XCUITest launches `XCUIApplication` with Litmus's active mutant and
    /// coverage directory automatically, with zero app or UI test setup.
    /// With `insert`, that library joins the test process's `DYLD_INSERT_LIBRARIES` (`TestingEnvironmentVariables`),
    /// after the libraries Xcode already inserts there (bundle injection, the main thread checker), never in their
    /// place; a UI test's target app is left alone.
    static func patchTestRunPlist(
        _ plist: Any,
        injected: [String: String],
        products: String,
        insert: String? = nil
    ) throws -> (Any, Int) {
        var patchedTargets = 0
        func patch(_ value: Any, depth: Int = 0) throws -> Any {
            guard depth <= 64 else { throw LitmusFailure("xctestrun nesting exceeds 64") }
            if let dictionary = value as? [String: Any] {
                var updated = try dictionary.mapValues { try patch($0, depth: depth + 1) }
                if dictionary["TestBundlePath"] != nil {
                    var keys = ["EnvironmentVariables", "TestingEnvironmentVariables"]
                    if (dictionary["IsUITestBundle"] as? Bool) == true || dictionary["UITargetAppPath"] != nil {
                        keys.append("UITargetAppEnvironmentVariables")
                    }
                    for key in keys {
                        var environment = updated[key] as? [String: String] ?? [:]
                        for (name, value) in injected where name != "DEVELOPER_DIR" { environment[name] = value }
                        updated[key] = environment
                    }
                    if let insert {
                        let variable = "DYLD_INSERT_LIBRARIES"
                        var testing = updated["TestingEnvironmentVariables"] as? [String: String] ?? [:]
                        let existing =
                            testing[variable] ?? (updated["EnvironmentVariables"] as? [String: String])?[variable]
                        let libraries = (existing ?? "").split(separator: ":").map(String.init)
                        if !libraries.contains(insert) {
                            testing[variable] = (libraries + [insert]).joined(separator: ":")
                        }
                        updated["TestingEnvironmentVariables"] = testing
                    }
                    patchedTargets += 1
                }
                return updated
            }
            if let array = value as? [Any] { return try array.map { try patch($0, depth: depth + 1) } }
            if let string = value as? String { return string.replacingOccurrences(of: "__TESTROOT__", with: products) }
            return value
        }
        return (try patch(plist), patchedTargets)
    }
}
