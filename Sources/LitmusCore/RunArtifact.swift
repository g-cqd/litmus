/// How a run was executed; part of provenance, so two runs with different policies are never compared as equal.
public struct RunPolicy: Codable, Sendable, Equatable {
    /// `swiftpm-direct`, `swift-test` or `xcodebuild`.
    public let harness: String
    public let workers: Int
    public let failFast: Bool
    public let killConfirmation: KillConfirmation
    /// The per-suite deadline derived from the baseline, in seconds, and the rerun deadline for timeouts.
    public let deadline: Int
    /// The deadline of a mutant's first run among parallel workers (twice `deadline` with more than one worker).
    public let parallelDeadline: Int
    public let timeoutRerunDeadline: Int
    /// The unmutated suite's duration, in nanoseconds.
    public let baselineNanoseconds: Int64
    /// Cores the suite keeps busy alone (child CPU ÷ wall time), which sized `workers`.
    public let suiteParallelism: Double
    /// The memory limit of a test process and what it starts, in MiB; nil without one (and before 0.3).
    public var memoryLimitMiB: Int? = nil
    /// Whether builds and first runs ran at background priority.
    public var background: Bool? = nil
    /// Repetitions of the unmutated suite that looked for flaky tests, and the tests found and left out.
    public var baselineRepetitions: Int? = nil
    public var flakyTests: [String]? = nil
    /// The most Swift Testing tests a suite ran at once, when set.
    public var suiteWidth: Int? = nil
    /// Whether each mutant ran only the test targets that can reach its file.
    public var testTargetSelection: Bool? = nil
    /// True when mutants in a Swift package ran only that package's test targets (`--package-tests-only`); nil
    /// otherwise.
    public var packageTestsOnly: Bool? = nil
    /// The options that traded accuracy for time, and which way each can be wrong; nil when none did.
    public var tradeOffs: [TradeOff]? = nil
    /// Which build the baseline ran on: `inactive-schema` or `unmutated`; nil before 0.3.
    public var baselineBuild: String? = nil
    /// The operators mutated, as rule ids; nil before 0.4 (the three stable ones).
    public var operators: [String]? = nil
}

/// An option that trades accuracy for time, and which way it can make a verdict wrong.
public struct TradeOff: Codable, Sendable, Equatable {
    /// Which way a verdict can be wrong.
    public enum Effect: String, Codable, Sendable {
        /// A mutant can be reported surviving that the default run kills: the score can only be lower.
        case mayMissKills = "may-miss-kills"
        /// A mutant can be reported killed that no test detects (a flaky failure): the score can be higher.
        case mayCountFalseKills = "may-count-false-kills"
        /// A verdict can be reused from code that changed in a way the keys do not see: either way.
        case mayReuseStaleVerdicts = "may-reuse-stale-verdicts"

        /// The label reports show.
        public var label: String {
            switch self {
            case .mayMissKills: "may miss kills"
            case .mayCountFalseKills: "may count false kills"
            case .mayReuseStaleVerdicts: "may reuse stale verdicts"
            }
        }
    }

    /// The option as typed, `--kill-confirmation none`.
    public let option: String
    public let effect: Effect
    /// What it skips, in a sentence.
    public let reason: String

    public init(option: String, effect: Effect, reason: String) {
        self.option = option
        self.effect = effect
        self.reason = reason
    }

    /// The trade-offs `options` make, in a fixed order; empty with the defaults.
    public static func of(_ options: RunOptions) -> [TradeOff] {
        var tradeOffs: [TradeOff] = []
        if options.packageTestsOnly {
            tradeOffs.append(
                TradeOff(
                    option: "--package-tests-only",
                    effect: .mayMissKills,
                    reason: "mutants in a Swift package ran only that package's test targets, not the app's or other "
                        + "packages' that also reach them"
                )
            )
        }
        if options.perTestReach, !options.recheckSurvivors {
            tradeOffs.append(
                TradeOff(
                    option: "--assume-independent-tests",
                    effect: .mayMissKills,
                    reason: "a survivor of a run narrowed to its reaching suites was not rerun against every covering "
                        + "test; right when the tests do not depend on one another"
                )
            )
        }
        if options.killConfirmation == .none {
            tradeOffs.append(
                TradeOff(
                    option: "--kill-confirmation none",
                    effect: .mayCountFalseKills,
                    reason: "a failing run that reached the mutant counted as a kill without a rerun, so a flaky "
                        + "failure counts too"
                )
            )
        }
        if options.reuseMode == .declaration {
            tradeOffs.append(
                TradeOff(
                    option: "--reuse declaration",
                    effect: .mayReuseStaleVerdicts,
                    reason: "verdicts were reused when the mutated declaration and its test targets were unchanged, "
                        + "whatever else changed"
                )
            )
        }
        return tradeOffs
    }
}

/// The limits a run was given, and what they left untested.
public struct BudgetRecord: Codable, Sendable, Equatable {
    public var seconds: Int?
    public var maxMutants: Int?
    /// `time` or `max-mutants` when a limit was reached; nil when everything ran.
    public var stoppedBy: String? = nil
    /// The mutants left `notRun` by a limit: not a failure and not a pass; the gate judges what ran.
    public var untested: [String] = []

    public init(seconds: Int? = nil, maxMutants: Int? = nil) {
        self.seconds = seconds
        self.maxMutants = maxMutants
    }
}

/// How verdicts were reused.
public struct ReuseRecord: Codable, Sendable, Equatable {
    public let mode: ReuseContext.Mode
    /// The digest of the run's verdict-relevant options, toolchain and policy (part of every key).
    public let context: String
    public let store: String?
    public let storeReadOnly: Bool?
    public let resumedFrom: String?
    public let resumed: Int
    public let fromStore: Int
}

/// Provenance required before a verdict may be presented as current execution evidence.
public struct RunProvenance: Codable, Sendable {
    public let toolVersion: String
    public let snapshotSHA256: String
    public let inputs: [SnapshotEntry]
    public let driver: BuildDriver
    public let toolchain: String
    public let startedAt: String
    public let executionPolicy: String

    /// The run's identity: when it started and the first 12 digits of its snapshot digest.
    public var runID: String { "\(startedAt) \(snapshotSHA256.prefix(12))" }
}

/// Per-operator effectiveness breakdown over a run: generated, viable, unviable rate, verdicts, score, and mean runtime.
public struct OperatorSummary: Codable, Sendable, Equatable {
    public let `operator`: String
    public let generated: Int
    public let viable: Int
    public let unviable: Int
    public let unviablePercent: Double
    public let killed: Int
    public let crashed: Int
    public let timeout: Int
    public let survived: Int
    public let noCoverage: Int
    public let accepted: Int
    public let scorePercent: Double?
    public let meanSeconds: Double

}

/// One decision with the test evidence and explanation that justified it.
public struct MutationResult: Codable, Sendable {
    public let mutation: Mutation
    public let verdict: Verdict
    public let tests: TestCounts?
    public let reason: String
    public let evidence: [String]
    /// Test time spent on this mutant, in nanoseconds, reruns included; zero when it never ran.
    public let nanoseconds: Int64
    /// The key the verdict is stored and found under (`ReuseContext`); nil when the run had no reuse context.
    public var reuseKey: String? = nil
    /// The run that decided this verdict when it was reused rather than tested now (`RunProvenance.runID`), with the
    /// reuse mode when not the sound one; nil for a verdict decided by this run.
    public var reusedFrom: String? = nil

    public init(
        mutation: Mutation,
        verdict: Verdict,
        tests: TestCounts? = nil,
        reason: String,
        evidence: [String] = [],
        nanoseconds: Int64 = 0
    ) {
        self.mutation = mutation
        self.verdict = verdict
        self.tests = tests
        self.reason = reason
        self.evidence = evidence
        self.nanoseconds = nanoseconds
    }
}

/// The record of a run. `complete` never means that infrastructure errors were kills.
public struct RunArtifact: Codable, Sendable {
    public static let executionPolicy = "activation-markers/no-coverage/unviable-isolation/inactive-schema-baseline/v5"
    public let version: Int
    public let provenance: RunProvenance
    public let plan: MutationPlan
    public var policy: RunPolicy?
    public var complete: Bool
    public var results: [MutationResult]
    public var notes: [String]
    /// Seconds per phase.
    public var timings: [String: Double]
    /// With `--per-test-reach`: for each reached mutant, the Swift Testing tests that reach it when run alone (no
    /// mutant active), and each test's duration alone in nanoseconds. Nil otherwise.
    public var perTestReach: [String: [String]]? = nil
    public var testNanoseconds: [String: Int64]? = nil
    /// With `--per-test-reach`: each test's counts when it ran alone (what a run of selected tests must pass).
    public var testCounts: [String: TestCounts]? = nil
    /// What the run cost the machine (wall, CPU, peak memory, disk, builds, test runs).
    public var cost: RunCost? = nil
    /// The limits given (`--budget`, `--max-mutants`) and what they left untested; nil without limits.
    public var budget: BudgetRecord? = nil
    /// How verdicts were reused; nil before 0.3.
    public var reuse: ReuseRecord? = nil
    /// The shard this run is (`--shard k/n`); nil for a whole run or a merged one.
    public var shard: ShardRecord? = nil
    /// The score over the mutants that were decided: a budget's untested mutants are outside it, not undetected.
    public var score: MutationScore {
        let untested = Set(budget?.untested ?? [])
        return MutationScore(results.filter { !untested.contains($0.mutation.id) }.map(\.verdict))
    }
    /// The score over logic-domain mutants only; nil when the run contains no UI-domain mutants (equal to `score`).
    public var logicScore: MutationScore? { domainScore(.logic) }
    /// The score over UI-domain mutants only (`remove-view-element`); nil when none ran.
    public var uiScore: MutationScore? { domainScore(.ui) }

    /// Effectiveness breakdown per operator that generated or suppressed at least one mutant, sorted by operator id.
    public var operatorSummaries: [OperatorSummary] {
        let byOp = Dictionary(grouping: results, by: \.mutation.operatorID)
        let suppressedByOp = Dictionary(grouping: plan.suppressed, by: \.operatorID)
        let untested = Set(budget?.untested ?? [])
        let verifiedAccepted = plan.acceptance?.verifying == true ? (plan.acceptance?.accepted ?? [:]) : [:]
        let ops = Set(byOp.keys).union(suppressedByOp.keys).sorted { $0.rawValue < $1.rawValue }
        return ops.map { op in
            let items = byOp[op] ?? []
            let suppressedCount = suppressedByOp[op]?.count ?? 0
            let verifiedCount = items.count { verifiedAccepted[$0.mutation.id] != nil }
            let generated = items.count + suppressedCount
            let unviable = items.count { $0.verdict == .unviable }
            let viable = generated - unviable
            let unviablePct = generated > 0 ? ((Double(unviable) / Double(generated)) * 10_000).rounded() / 100 : 0
            let decided = items.filter { !untested.contains($0.mutation.id) }
            let timed = items.filter { $0.nanoseconds > 0 }
            let meanSec =
                timed.isEmpty
                ? 0
                : ((timed.reduce(0.0) { $0 + Double($1.nanoseconds) / 1e9 } / Double(timed.count)) * 1000).rounded()
                    / 1000
            return OperatorSummary(
                operator: op.rawValue,
                generated: generated,
                viable: viable,
                unviable: unviable,
                unviablePercent: unviablePct,
                killed: items.count { $0.verdict == .killed },
                crashed: items.count { $0.verdict == .crashed },
                timeout: items.count { $0.verdict == .timeout },
                survived: items.count { $0.verdict == .survived },
                noCoverage: items.count { $0.verdict == .noCoverage },
                accepted: suppressedCount + verifiedCount,
                scorePercent: MutationScore(decided.map(\.verdict)).percent,
                meanSeconds: meanSec
            )
        }
    }

    private func domainScore(_ domain: OperatorDomain) -> MutationScore? {
        let untested = Set(budget?.untested ?? [])
        let decided = results.filter { !untested.contains($0.mutation.id) }
        guard decided.contains(where: { $0.mutation.operatorID.domain == .ui }) else { return nil }
        return MutationScore(decided.filter { $0.mutation.operatorID.domain == domain }.map(\.verdict))
    }

    public init(provenance: RunProvenance, plan: MutationPlan) {
        version = 2
        self.provenance = provenance
        self.plan = plan
        policy = nil
        complete = false
        results = plan.mutations.map { MutationResult(mutation: $0, verdict: .notRun, reason: "not executed yet") }
        notes = []
        timings = [:]
    }

    /// Only a complete, reconciled run whose every verdict is resolved may pass an execution gate.
    public var isSuccessfulExecution: Bool {
        complete && !plan.notes.contains(where: \.isDegraded)
            && results.count == plan.mutations.count
            && Set(results.map { $0.mutation.id }).count == results.count
            && Set(results.map { $0.mutation.id }) == Set(plan.mutations.map(\.id))
            && results.allSatisfy { $0.verdict.isResolved || budgetLeftUntested($0) }
    }

    /// A mutant a budget left untested: `notRun` and listed in ``budget``.
    public func budgetLeftUntested(_ result: MutationResult) -> Bool {
        result.verdict == .notRun && (budget?.untested.contains(result.mutation.id) ?? false)
    }
}
