import AnalyzerCLI
import ArgumentParser
import Foundation
import LitmusCore
import ReportSupport

struct Run: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Build and test mutants in an owned snapshot. Executes trusted project code."
    )

    @OptionGroup var subject: SubjectOptions
    @OptionGroup var change: ChangeOptions
    @OptionGroup var build: BuildSelectionOptions
    @Option(help: "New run directory OUTSIDE the source tree; contains checkpoints, evidence and build artifacts.")
    var output: String

    @Option(help: "Maximum sites per schema build, 1...1024.") var batchSize: Int = 256
    @Option(help: "Build deadline in seconds, 1...86400.") var buildTimeout: Int = 900
    @Option(help: "Upper bound of the per-suite deadline in seconds; the deadline derives from the baseline.")
    var timeout: Int = 300
    @Option(
        help:
            "Deadline of a run of the unmodified suite in seconds, 1...86400: its first run on new simulators can take several times a warm one."
    )
    var baselineTimeout: Int = 1800

    @Option(help: "Deadline = baseline duration × this factor + 2 s (at least 3 s, at most --timeout).")
    var timeoutFactor: Int = 4

    @Option(help: "Mutants tested at once (default: CPUs − 1); Xcode and `swift test` run one.")
    var jobs: Int = max(1, ProcessInfo.processInfo.activeProcessorCount - 1)

    @Option(
        help: ArgumentHelp(
            "How tests run: automatic, swift-test (host packages, one worker) or xcodebuild (Xcode projects).",
            discussion:
                "automatic picks direct bundles for host packages and, for an Xcode project on a simulator, Litmus's simulator helper, falling back to xcodebuild when the helper cannot pass the unmodified suite. xcodebuild forces xcodebuild from the start (as --no-simulator-helper), for apps whose tests need their host app launched."
        )
    )
    var harness: String = "automatic"

    @Option(help: "SwiftPM build system for host packages: native or swiftbuild (default: the toolchain's).")
    var swiftpmBuildSystem: String?

    @Flag(help: "Run every mutant's whole suite instead of stopping at its first Swift Testing failure.")
    var noFailFast = false

    @Option(
        help:
            "How a kill is confirmed: targeted (default: its failing tests rerun alone, with and without the mutant), full (the whole suite), or none (may count false kills: a flaky failure counts as a kill)."
    )
    var killConfirmation: String = "targeted"

    @Flag(
        help:
            "Required: authorize executing package manifests, plugins, build scripts and tests. Copying is NOT an OS sandbox."
    ) var trustProject = false

    @Flag(help: "Retain the workspace after a completed run; failed runs are always retained.") var keepWorkspace =
        false
    @Option(
        help:
            "Simulators to test on at once for an Xcode run on an iOS Simulator, 1...16 (default 1: the destination itself). More are clones of it that Litmus makes, boots together and deletes at the end."
    )

    var simulators: Int = 1
    @Flag(
        help:
            "With --simulators above 1: keep the extra simulators booted after the run and reuse them in later runs on this machine (their apps are removed first), instead of making and deleting them each run."
    )
    var reuseSimulators = false

    @Option(
        help:
            "Run only this test target for every mutant (repeatable), instead of selecting per mutant. The baseline still runs them all."
    )

    var testTarget: [String] = []

    @Flag(
        inversion: .prefixedNo,
        help: "One line on standard error per decided mutant (default: when standard error is a terminal)."
    )

    var progress: Bool = isatty(STDERR_FILENO) != 0

    /// See ``Trace``.
    @Flag(name: .long, help: "Log phases, builds, every test run and each note on standard error (implies --progress).")
    var verbose = false

    @Flag(help: "Keep every Xcode result bundle (hundreds of MiB each on an app); only each run's summary otherwise.")
    var keepResultBundles = false

    @Option(help: "Memory limit of a test process and what it starts, in MiB; past it, a crash. 0: none.")
    var memoryLimit: Int = 4096

    @Flag(
        help:
            "Build and run first passes at background priority (2–15× slower); reruns that decide timeouts do not. A subject built with -warn-long-*-type-checking and warnings as errors may fail to build."
    )

    var background = false

    @Option(
        help: "Runs of the unmutated suite looking for flaky Swift Testing tests, which are then left out (1: none)."
    )

    var baselineRepetitions: Int = 3

    @Option(help: "Most Swift Testing tests one suite runs at once; workers are sized from it.")
    var suiteWidth: Int?

    @Flag(help: "Run every test module for every mutant, not only the test targets that can reach its file.")
    var noTestTargetSelection = false

    @Flag(
        help:
            "May miss kills: run and build each mutant in a Swift package against that package's own test targets only. Tests of the app or of other packages that also reach the code are left out, so a mutant only they kill is reported surviving; never a false kill. The report lists it as a trade-off."
    )
    var packageTestsOnly = false

    @Flag(name: .customLong("unsafe-package-tests"), help: .hidden)
    var deprecatedUnsafePackageTests = false

    @Flag(
        inversion: .prefixedNo,
        help:
            "Narrow each mutant to the suites that reached it in the control run, Swift Testing or XCTest (default: on; survivors are rechecked against every covering test unless --assume-independent-tests)."
    )

    var perTestReach = true

    @Flag(
        help:
            "May miss kills: do not rerun a survivor of a narrowed run against every covering test. Right when the tests do not depend on one another; saves a full covering run per survivor. The report lists it as a trade-off."
    )
    var assumeIndependentTests = false

    @Flag(name: .customLong("no-recheck-survivors"), help: .hidden)
    var deprecatedNoRecheckSurvivors = false

    @Option(help: "Seconds after which no schema build or first run starts; what did not run is reported, exit 0.")
    var budget: Int?

    @Option(
        help:
            "No schema build or mutant run starts while the disk of the output, the source or the workspace has less free space than this, in MiB (0 checks nothing); what did not run is reported, exit 0."
    )
    var minFreeDiskMib: Int = 4096

    @Option(help: "Run at most this many mutants, changed lines first; the rest are reported as not run.")
    var maxMutants: Int?

    @Option(
        name: .customLong("only-id"),
        help:
            "Run only this mutant (repeatable): its id, an id prefix of 8+ hex digits, or path:line[:operator]. Always executed, never reused."
    )

    var onlyID: [String] = []

    @Flag(help: "Run accepted mutants too, and report those a test now detects (their acceptance is stale).")
    var verifyAccepted = false

    @Flag(
        help:
            "Exclude test targets that fail unmutated instead of stopping (implied by --all-test-targets); mutants only they cover are reported as not run."
    )

    var skipFailingTargets = false

    @Flag(help: "Build and test the unmutated subject first, instead of using the first schema's inactive run.")
    var unmutatedBaseline = false

    @Option(
        help: "Result store directory (outside the root): verdicts reused when their key matches, stored as decided."
    )

    var resultStore: String?

    @Flag(help: "Read the result store, never write it (untrusted pull requests).") var storeReadOnly = false
    @Option(help: "Result store size bound in MiB; least recently used records are evicted past it.")
    var storeLimit: Int = 1024

    @Option(
        help:
            "Reuse keys: closure (default: every input of the package and its local dependencies) or declaration (may reuse stale verdicts: the mutated declaration and its test targets only)."
    )
    var reuse: String = "closure"

    @Option(help: "Reuse the decided verdicts of an earlier run directory whose keys still match.")
    var resume: String?

    @Option(
        help:
            "A nightly run (its run.json, or its directory): its flaky tests and, where keys match, its per-test reach."
    )

    var reachFrom: String?

    @Option(help: "Run shard k of n (k/n): whole module units; put the shards together with `litmus merge`.")
    var shard: String?
    @Option(
        help: "How --shard divides the plan: module (whole module units) or mutant (single mutants, finest balance)."
    )
    var shardStrategy: String = "module"

    @Flag(help: "Run Xcode tests through xcodebuild only, not through Litmus's simulator helper for hostless bundles.")
    var noSimulatorHelper = false

    @Option(
        help:
            "auto (default): decide kills in a helper that keeps the test bundle loaded when it pays; on; off. macOS SwiftPM."
    )

    var sharedProcess: String = "auto"

    @Option(
        name: .customLong("xcodebuild-argument"),
        parsing: .unconditionalSingleValue,
        help: "An extra xcodebuild argument for builds and test runs (repeatable), e.g. -skipPackagePluginValidation."
    )

    var xcodebuildArguments: [String] = []

    @Option(help: "Print this report of the run on stdout instead of the artifact: xcode, json, sarif or markdown.")
    var report: String?

    @Option(help: "With --report: baseline file whose findings are left out (the base branch's, for the gate).")
    var baseline: String?

    @OptionGroup var limits: GateOptions
    @Option(help: "With --report: new-survivors fails on survivors the --baseline does not hold.")
    var gate: String?

    @Option(
        help:
            "copy (default: a fresh copy), persistent:<dir> (kept and synchronised: incremental builds), or in-place (CI: the checkout itself, originals backed up and restored)."
    )

    var workspace: String = "copy"

    @Option(
        help:
            "Directory holding Xcode's DerivedData (reuse a CI job's build); default: the run's or the persistent one."
    )

    var buildDirectory: String?

    /// Whether the report printed findings that fail the run (errors, and warnings under the gate).
    var reportFindings = false
}
