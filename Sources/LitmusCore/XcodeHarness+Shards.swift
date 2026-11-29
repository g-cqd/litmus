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
        let results = try await withThrowingTaskGroup(of: (Int, TestRunResult).self) { group in
            for (index, targets) in shards.enumerated() {
                var named = request
                named.name = "\(request.name)-shard-\(index)"
                named.onlyModules = targets
                named.coverageDirectory = directories[index].coverage
                named.temporaryDirectory = directories[index].temporary
                let shard = named
                group.addTask {
                    let result = try await fleet.withDevice { device in
                        let result = try await self.run(shard, on: device)
                        return (result, result.outcome == .crashed || result.outcome == .timedOut)
                    }
                    return (index, result)
                }
            }
            var collected: [(Int, TestRunResult)] = []
            for try await pair in group { collected.append(pair) }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        let merged = Self.merge(results)
        if merged.outcome == .passed { Self.recordDurations(merged, into: artifacts) }
        return merged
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
