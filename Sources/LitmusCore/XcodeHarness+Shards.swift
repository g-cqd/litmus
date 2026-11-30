internal import Foundation
internal import SourceCorpus

extension XcodeHarness {
    /// A run with no mutant active over whole test targets (the baseline, its retries): split by test target across the
    /// fleet's simulators, so a run of every covering test does not keep all but one simulator idle. Each target runs
    /// in its own test process whether or not the run is split, so the split changes where targets run, not what they
    /// see. Nil when the run is not split: a mutant is active, tests are selected by suite, or fewer than two targets.
    func shards(for request: TestRunRequest, workers: Int) throws -> [Set<String>]? {
        guard workers > 1, request.activeID.isEmpty, request.onlySwiftTesting == nil else { return nil }
        let products = artifacts + "/DerivedData/Build/Products"
        let names = try testRunPlist(request: request, products: products).targets
        var targets = request.onlyModules ?? Set(names.byBundle.values).union(names.byModule.values)
        targets.subtract(request.skipModules)
        guard targets.count > 1 else { return nil }
        return Self.split(targets, into: workers, durations: Self.readDurations(artifacts))
    }

    /// `targets` in at most `count` groups of near-equal duration: longest first, each to the least loaded group
    /// (longest-processing-time). A target with no recorded duration counts as the mean of the recorded ones.
    static func split(_ targets: Set<String>, into count: Int, durations: [String: Int64]) -> [Set<String>] {
        let known = targets.compactMap { durations[$0] }
        let fallback = known.isEmpty ? 1 : known.reduce(0, +) / Int64(known.count)
        let ordered = targets.sorted { (durations[$0] ?? fallback, $1) > (durations[$1] ?? fallback, $0) }
        var groups = Array(repeating: (load: Int64(0), targets: Set<String>()), count: min(count, targets.count))
        for target in ordered {
            let index = groups.indices.min { (groups[$0].load, $0) < (groups[$1].load, $1) } ?? 0
            groups[index].load += durations[target] ?? fallback
            groups[index].targets.insert(target)
        }
        return groups.map(\.targets).filter { !$0.isEmpty }
    }

    /// Runs `request` as one run per group of targets, each on its own simulator, and merges the results.
    ///
    /// Each run gets its own coverage and temporary directory: the coverage directory is also the token by which a
    /// run's processes are ended when it finishes (the simulator's test host among them), so runs sharing it would end
    /// each other's. The reach markers each writes are moved into the request's directory afterwards.
    func runSharded(_ request: TestRunRequest, shards: [Set<String>], fleet: SimulatorFleet) async throws
        -> TestRunResult
    {
        let directories = shards.indices.map {
            (
                coverage: "\(request.coverageDirectory)-shard-\($0)",
                temporary: "\(request.temporaryDirectory)-shard-\($0)"
            )
        }
        for pair in directories {
            for directory in [pair.coverage, pair.temporary] {
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            }
        }
        defer {
            for pair in directories {
                Self.moveMarkers(from: pair.coverage, into: request.coverageDirectory)
                try? FileManager.default.removeItem(atPath: pair.coverage)
                try? FileManager.default.removeItem(atPath: pair.temporary)
            }
        }
        /// The groups at `indices`, each on a free device, by index.
        func runGroups(_ indices: [Int], suffix: String) async throws -> [Int: TestRunResult] {
            try await withThrowingTaskGroup(of: (Int, TestRunResult).self) { group in
                for index in indices {
                    var named = request
                    named.name = "\(request.name)-shard-\(index)\(suffix)"
                    named.onlyModules = shards[index]
                    named.coverageDirectory = directories[index].coverage
                    named.temporaryDirectory = directories[index].temporary
                    let shard = named
                    group.addTask { (index, try await self.runOnDevice(shard, fleet: fleet)) }
                }
                var collected: [Int: TestRunResult] = [:]
                for try await (index, result) in group { collected[index] = result }
                return collected
            }
        }
        var results = try await runGroups(Array(shards.indices), suffix: "")
        func merged() -> TestRunResult { Self.merge(shards.indices.compactMap { results[$0] }) }
        var evidence = merged().evidence
        // A group that did not pass while another did is run once more alone, on a device of its own: a flaky test or a
        // test host that crashed once passes then, and the groups that passed stand.
        let failed = shards.indices.filter { results[$0]?.outcome != .passed }
        if !failed.isEmpty, failed.count < shards.count {
            let retried = try await runGroups(failed, suffix: "-retry")
            evidence += retried.values.flatMap(\.evidence)
            if retried.values.allSatisfy({ $0.outcome == .passed }) {
                results.merge(retried) { _, retry in retry }
                var result = merged()
                result.evidence = evidence
                Self.recordDurations(result, into: artifacts)
                return result
            }
        } else if failed.isEmpty {
            Self.recordDurations(merged(), into: artifacts)
            return merged()
        }
        // A split run that still does not pass is run once more whole, on one device, which decides: test targets can
        // depend on one another through the simulator (a type an app declares, a file another target wrote). When the
        // whole run passes, splitting is unsafe for this project, and stops for the rest of the run.
        var whole = request
        whole.name = "\(request.name)-unsplit"
        var result = try await runOnDevice(whole, fleet: fleet)
        if result.outcome == .passed { await fleet.stopSplitting() }
        result.evidence = evidence + result.evidence
        return result
    }

    /// Runs `request` on a free device of `fleet`, its host apps installed there first.
    ///
    /// A crash does not restart the device: `xcodebuild` launches a fresh test host for every run, and every process a
    /// run leaves, the test host among them, carries its token and is ended when the run ends. A restart boots the whole
    /// simulator again, whose background services then load the Mac for minutes, so the device is restarted only when
    /// a run timed out and the device then does not answer.
    func runOnDevice(_ request: TestRunRequest, fleet: SimulatorFleet) async throws -> TestRunResult {
        try await fleet.withDevice { device in
            try await self.installHosts(on: device, fleet: fleet)
            let result = try await self.run(request, on: device)
            guard result.outcome == .timedOut else { return (result, false) }
            return (result, !(await self.answers(device)))
        }
    }

    /// Whether `device` still runs a command within 30 s: `simctl spawn <udid> /usr/bin/true`.
    func answers(_ device: PoolDevice) async -> Bool {
        let output = try? await executor.execute(
            ToolCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "spawn", device.udid, "/usr/bin/true"]),
            directory: artifacts,
            environment: subjectEnvironment(nil),
            timeout: 30
        )
        return output?.exitStatus == 0 && output?.timedOut == false
    }

    /// Installs the run's host apps (`TestHostPath`, `UITargetAppPath`) on `device` once per build, as `xcodebuild`
    /// does for the targets of its own run: a test of another target on that device then sees what the apps register
    /// (the types they declare, their containers), whichever device it runs on. A failed install is left to
    /// `xcodebuild`, which installs what its own targets need.
    func installHosts(on device: PoolDevice, fleet: SimulatorFleet) async throws {
        for app in try hostApps() {
            guard let stamp = Self.buildStamp(app), await fleet.markInstalled(app + "\u{0}" + stamp, on: device) else {
                continue
            }
            _ = try? await executor.execute(
                ToolCommand(executable: "/usr/bin/xcrun", arguments: ["simctl", "install", device.udid, app]),
                directory: artifacts,
                environment: subjectEnvironment(nil),
                timeout: 300
            )
        }
    }

    /// The host apps the built `.xctestrun` names, built by this project (under `__TESTROOT__`); UI test runners left out.
    func hostApps() throws -> [String] {
        let products = artifacts + "/DerivedData/Build/Products"
        let candidates =
            (try? FileManager.default.contentsOfDirectory(atPath: products))?
            .filter { $0.hasSuffix(".xctestrun") } ?? []
        guard candidates.count == 1, let file = candidates.first,
            let bytes = try? BoundedFileReader.read(path: products + "/" + file, cap: 4 << 20)
        else { return [] }
        return Self.hostApps(in: Data(bytes), products: products)
    }

    static func hostApps(in data: Data, products: String) -> [String] {
        // SAFETY: the API is marked unsafe for its optional output pointer. We pass nil.
        guard let plist = try? unsafe PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        else {
            return []
        }
        var apps: Set<String> = []
        TestTargetNames.forEachDictionary(in: plist) { dictionary in
            for key in ["TestHostPath", "UITargetAppPath"] {
                guard let path = dictionary[key] as? String, path.hasPrefix("__TESTROOT__/"), path.hasSuffix(".app"),
                    !path.hasSuffix("-Runner.app")
                else { continue }
                apps.insert(path.replacingOccurrences(of: "__TESTROOT__", with: products))
            }
        }
        return apps.sorted().filter { FileManager.default.fileExists(atPath: $0) }
    }

    /// When the app was last built: its executable's modification time; nil when it cannot be read.
    static func buildStamp(_ app: String) -> String? {
        let info = app + "/Info.plist"
        guard let data = FileManager.default.contents(atPath: info),
            // SAFETY: the API is marked unsafe for its optional output pointer. We pass nil.
            let plist = try? unsafe PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                as? [String: Any],
            let executable = plist["CFBundleExecutable"] as? String,
            let date = try? FileManager.default.attributesOfItem(atPath: app + "/" + executable)[.modificationDate]
                as? Date
        else { return nil }
        return String(date.timeIntervalSince1970)
    }

    /// Moves the marker files a run wrote in `source` into `target`, keeping those already there.
    static func moveMarkers(from source: String, into target: String) {
        let fileManager = FileManager.default
        for name in (try? fileManager.contentsOfDirectory(atPath: source)) ?? [] {
            let destination = target + "/" + name
            if fileManager.fileExists(atPath: destination) { continue }
            try? fileManager.moveItem(atPath: source + "/" + name, toPath: destination)
        }
    }

    /// One result for runs of disjoint test targets: passed when every one passed; otherwise the outcome of the first
    /// that did not, crashes and timeouts first, since they leave the least evidence.
    static func merge(_ results: [TestRunResult]) -> TestRunResult {
        let rank: [TestRunOutcome: Int] = [.crashed: 0, .timedOut: 1, .unusable: 2, .failed: 3, .passed: 4]
        let worst = results.min { (rank[$0.outcome] ?? 4) < (rank[$1.outcome] ?? 4) } ?? results[0]
        var counts: TestCounts? = TestCounts(passed: 0, failed: 0, skipped: 0)
        for result in results {
            guard let total = counts, let own = result.counts else {
                counts = nil
                continue
            }
            counts = TestCounts(
                passed: total.passed + own.passed,
                failed: total.failed + own.failed,
                skipped: total.skipped + own.skipped
            )
        }
        var merged = TestRunResult(
            outcome: worst.outcome,
            counts: worst.outcome == .passed ? counts : (worst.counts == nil ? nil : counts),
            nanoseconds: results.map(\.nanoseconds).max() ?? 0,
            evidence: results.flatMap(\.evidence),
            reason: worst.reason
        )
        merged.failedModule = worst.failedModule
        for result in results {
            merged.failingTests += result.failingTests
            merged.moduleCounts.merge(result.moduleCounts) { _, new in new }
            for (id, tests) in result.perTestReach { merged.perTestReach[id, default: []].formUnion(tests) }
            merged.outsideTests.formUnion(result.outsideTests)
            merged.testDurations.merge(result.testDurations) { _, new in new }
            merged.perTestCounts.merge(result.perTestCounts) { _, new in new }
        }
        return merged
    }

    /// Where the per-target durations of the last passing split run are kept: in the artifacts, which a persistent
    /// workspace keeps between runs.
    static func durationsPath(_ artifacts: String) -> String { artifacts + "/test-target-durations.json" }

    static func readDurations(_ artifacts: String) -> [String: Int64] {
        guard let bytes = try? BoundedFileReader.read(path: durationsPath(artifacts), cap: 1 << 20),
            let durations = try? ArtifactCodec.decode([String: Int64].self, bytes: bytes)
        else { return [:] }
        return durations
    }

    /// Each target's duration, summed over its test units (`Target/Suite`), from a passing run.
    static func recordDurations(_ result: TestRunResult, into artifacts: String) {
        var durations = readDurations(artifacts)
        var measured: [String: Int64] = [:]
        for (unit, nanoseconds) in result.testDurations {
            guard let target = unit.split(separator: "/").first.map(String.init) else { continue }
            measured[target, default: 0] += nanoseconds
        }
        guard !measured.isEmpty else { return }
        durations.merge(measured) { _, new in new }
        guard let bytes = try? ArtifactCodec.json(durations) else { return }
        try? Data(bytes).write(to: URL(fileURLWithPath: durationsPath(artifacts)), options: .atomic)
    }
}
