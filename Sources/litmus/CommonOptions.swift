import AemiIO
import AnalyzerCLI
import ArgumentParser
import Foundation
import LitmusCore
import ReportSupport

struct SubjectOptions: ParsableArguments {
    @Argument(
        help:
            "Subject root containing all local dependencies; copied by default (in-place mode deliberately rewrites and restores it)."
    ) var root: String = "."
    @Option(help: "Configuration file: exclude, and include in .litmus.json or the litmus section.") var config: String?
    @Option(name: .customLong("exclude-path"), help: "Exclude a substring/glob from mutation discovery (repeatable).")
    var exclusions: [String] = []
    @Option(name: .customLong("only-path"), help: "Mutate only files matching a substring/glob (repeatable).")
    var inclusions: [String] = []
    @Option(
        name: .customLong("arid-call"),
        help: "Call name/prefix neither removed by remove-call nor mutated inside its arguments (repeatable)."
    )
    var aridCalls: [String] = []
    @Option(
        name: .customLong("exclude-declaration"),
        help: "Declaration name or *-pattern whose body is not mutated, e.g. *ForTesting (repeatable)."
    )
    var excludeDeclarations: [String] = []
    @Option(help: "Acceptance file of reviewed equivalent mutants (default: .litmus-accepted.json at the root).")
    var acceptedFile: String?
    @Option(help: "Explicit index store path for type-directed operators (default: auto-discovered when needed).")
    var indexStorePath: String?
    @Option(
        help: ArgumentHelp(
            "Operators to mutate, comma-separated rule ids (default: the stable tier), or the groups all (every logic "
                + "operator), ui and fault. Known: "
                + MutationOperator.allCases.map(\.rawValue).joined(separator: ", ") + "."
        )
    )
    var operators: String?
    @Option(
        help:
            "Operator tier to mutate: stable (default), standard (adds comparisons, booleans, arithmetic, ranges, negation, nil-coalescing) or experimental (adds call removal). UI and extended operators require --operators."
    )
    var operatorTier: String?
    @Flag(
        help:
            "Include the fault-injection operators (remove-defer, remove-cleanup-call, weaken-capture, swap-async-order)."
    )
    var faultOperators = false
    @Flag(
        help:
            "Include the SwiftUI UI-domain operators (remove-view-element, negate-disabled, remove-presentation, remove-view-action)."
    )
    var uiOperators = false
    @Option(
        help:
            "Static cross-operator mutant subsumption: minimal (default; drops provably equivalent cross-operator pairs) or none."
    )
    var subsumption: String = MutantSubsumption.minimal.rawValue

    func resolvedSubsumption() throws -> MutantSubsumption {
        guard let mode = MutantSubsumption(rawValue: subsumption) else {
            throw ValidationError("subsumption must be none or minimal")
        }
        return mode
    }

    /// The operators this run or plan mutates; `--operators` names them exactly, a tier includes every tier before it.
    func operatorSet() throws -> Set<MutationOperator> {
        do {
            var extra: Set<MutationOperator> = []
            if faultOperators { extra.formUnion(MutationOperator.faultOperators) }
            if uiOperators { extra.formUnion(MutationOperator.uiOperators) }
            if let operators {
                guard operatorTier == nil else {
                    throw ValidationError("--operators and --operator-tier are alternatives; give one")
                }
                return try MutationOperator.parse(operators).union(extra)
            }
            guard let operatorTier else { return MutationOperator.defaults.union(extra) }
            guard let tier = OperatorTier(rawValue: operatorTier) else {
                throw ValidationError("operator tier must be stable, standard or experimental")
            }
            return MutationOperator.operators(upTo: tier).union(extra)
        } catch let error as ValidationError {
            throw error
        } catch { try fail(error, code: .usage) }
    }
    var absoluteRoot: String { URL(fileURLWithPath: root).standardizedFileURL.resolvingSymlinksInPath().path }
    private func loadedConfig() throws -> LitmusConfiguration {
        do { return try LitmusConfiguration.load(root: absoluteRoot, explicit: config) } catch {
            try fail(error, code: .badConfiguration)
        }
    }
    func excludes() throws -> [String] { try loadedConfig().exclude + exclusions }
    func includes() throws -> [String] { try loadedConfig().include + inclusions }
    func resolvedAridCalls() throws -> [String] { try loadedConfig().aridCalls + aridCalls }
    func resolvedAcceptedFile() throws -> String? { try acceptedFile ?? loadedConfig().acceptedFile }
    func resolvedExcludeDeclarations() throws -> [String] {
        try loadedConfig().excludeDeclarations + excludeDeclarations
    }
}

/// What a pull-request run mutates.
struct ChangeOptions: ParsableArguments {
    @Option(help: "Limit to the change in this unified diff (paths relative to --diff-root).") var diff: String?
    @Option(
        help:
            "Limit to the change from the merge base with this revision to the working tree (git; tracked files only)."
    )
    var diffBase: String?
    @Option(help: "Directory the --diff paths are relative to (default: the enclosing git work tree, else the root).")
    var diffRoot: String?
    @Option(help: "Leading path components to strip from --diff paths (default: detect git's a/ and b/).")
    var diffStrip: Int?
    @Option(help: "lines: sites on changed lines; files: every site of changed files, changed lines first.")
    var diffScope: String = "lines"
    @Flag(
        help:
            "Also mutate the production code the change's test edits can affect: the mutants changed tests reached (with --reach-from), else the files their test targets cover."
    )
    var includeTestChanges = false

    /// The change, with its test edits resolved through `reach`'s per-test reach when `--include-test-changes`.
    func scope(root: String, reach: String? = nil) async throws -> ChangeScope? {
        guard let scope = try await diffScope(root: root) else {
            guard !includeTestChanges else {
                throw ValidationError("--include-test-changes needs --diff or --diff-base")
            }
            return nil
        }
        guard includeTestChanges else { return scope }
        let artifact = try reach.map { try readRunArtifact($0, option: "--reach-from") }
        return scope.includingTestChanges(root: root, reach: artifact)
    }

    private func diffScope(root: String) async throws -> ChangeScope? {
        guard diff == nil || diffBase == nil else { throw ValidationError("--diff and --diff-base are exclusive") }
        guard let breadth = ChangeScope.Breadth(rawValue: diffScope) else {
            throw ValidationError("diff-scope must be lines or files")
        }
        if let diff {
            return try ChangeScope.load(
                diffFile: diff,
                root: root,
                diffRoot: diffRoot.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath().path },
                strip: diffStrip,
                breadth: breadth
            )
        }
        if let diffBase {
            return try await ChangeScope.fromGit(
                base: diffBase,
                root: root,
                breadth: breadth,
                executor: BoundedExecutor()
            )
        }
        return nil
    }
}

struct BuildSelectionOptions: ParsableArguments {
    @Option(help: "Relative .xcodeproj/.xcworkspace inside root. Omit for Swift packages.") var project: String?
    @Option(
        help:
            "Package directory relative to root; snapshot the containing root and execute inside this package. Cannot combine with --project."
    ) var packagePath: String?
    @Option(help: "Xcode scheme (required for iOS packages/projects).") var scheme: String?
    @Option(help: "Explicit Xcode test plan configured by the scheme; requires --scheme.") var testPlan: String?
    @Option(help: "Xcode destination (supply an existing simulator ID for reproducibility).") var destination: String?
    @Flag(
        help:
            "Instead of --scheme: test every unit-test target of --project through a scheme Litmus writes into its workspace copy."
    )
    var allTestTargets = false
    @Flag(help: "With --all-test-targets: UI-test targets too.") var includeUITests = false

    func driver(root: String) throws -> BuildDriver {
        guard testPlan == nil || scheme != nil else { throw ValidationError("--test-plan requires --scheme") }
        if allTestTargets {
            guard scheme == nil, testPlan == nil, project != nil else {
                throw ValidationError("--all-test-targets needs --project and replaces --scheme and --test-plan")
            }
        }
        guard !includeUITests || allTestTargets else {
            throw ValidationError("--include-ui-tests needs --all-test-targets")
        }
        var driver = try BuildDriver(
            root: root,
            container: project,
            packagePath: packagePath,
            scheme: allTestTargets ? SynthesizedScheme.name : scheme,
            destination: destination
        )
        driver.testPlan = testPlan
        return driver
    }
}

/// The run artifact `path` names: the file itself, or the `run.json` (else `run.pb`) of a run directory.
func runArtifactPath(_ path: String) -> String {
    let type = (try? FileManager.default.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
    guard type == .typeDirectory else { return path }
    let json = (path as NSString).appendingPathComponent("run.json")
    let protobuf = (path as NSString).appendingPathComponent("run.pb")
    return FileManager.default.fileExists(atPath: json) || !FileManager.default.fileExists(atPath: protobuf)
        ? json : protobuf
}

/// The run artifact at `path` (a file or a run directory); a failure names the option and the path.
func readRunArtifact(_ path: String, option: String) throws -> RunArtifact {
    let file = runArtifactPath(path)
    do { return try ArtifactCodec.read(RunArtifact.self, path: file) } catch {
        throw LitmusFailure("\(option) \(file): \(error)")
    }
}

func stderr(_ text: String) { try? DescriptorWriter.standardError.write(text + "\n") }
func fail(_ error: any Error, code: ExitStatus) throws -> Never {
    stderr("litmus: error: \(error)")
    throw ExitCode(code.rawValue)
}

/// Numeric limits on the mutation score (`--minimum-score`, `--maximum-score-drop`).
struct GateOptions: ParsableArguments {
    @Option(help: "Fail when the mutation score is below this percentage (0...100).") var minimumScore: Double?
    @Option(help: "Fail when the score fell by more than this many percentage points from --baseline-run.")
    var maximumScoreDrop: Double?
    @Option(help: "An earlier run (.json, .pb or its directory) the score drop is measured from; both whole-subject.")
    var baselineRun: String?

    func validate() throws {
        for (name, value) in [("--minimum-score", minimumScore), ("--maximum-score-drop", maximumScoreDrop)] {
            if let value, !(0...100).contains(value) { throw ValidationError("\(name) must be between 0 and 100") }
        }
        if maximumScoreDrop != nil, baselineRun == nil {
            throw ValidationError("--maximum-score-drop needs --baseline-run")
        }
    }

    /// The gate, with its baseline run read.
    func gate() throws -> QualityGate {
        var baseline: RunArtifact?
        if let baselineRun {
            do { baseline = try readRunArtifact(baselineRun, option: "--baseline-run") } catch {
                try fail(error, code: .badConfiguration)
            }
        }
        return QualityGate(minimumScore: minimumScore, maximumScoreDrop: maximumScoreDrop, baseline: baseline)
    }

    /// Prints why the run fails the gate; true when it does.
    func fails(_ artifact: RunArtifact) throws -> Bool {
        let failures = try gate().failures(for: artifact)
        for failure in failures { stderr("litmus: gate: \(failure)") }
        return !failures.isEmpty
    }
}
