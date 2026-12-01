# Options

Every option of every `litmus` command, from its `--help`. CI checks that this page and `--help` name the same options
(`swift-ci options`). For what to pass in a given situation, see [recipes](recipes.md); for what a run does, see
[execution](execution.md).

## Choosing the options of `litmus run`

### What to mutate

- **Scope.** On a pull request, mutate only the change: `--diff-base origin/main` with `--diff-scope lines` (the changed
  lines) or `files` (every line of the changed files, which also tests the code around the change). `--diff` takes a
  unified diff instead of git. Without either, the whole package is mutated: for a scheduled run.
- **Operators.** The `stable` tier (default) has the operators whose survivors are almost always a missing test.
  `--operator-tier standard` adds comparisons, booleans, arithmetic and ranges; `experimental` adds call removal.
  `--operators all` takes every logic operator, `--ui-operators` and `--fault-operators` add the SwiftUI and
  fault-injection ones ([operators](operators.md)).
- **Leaving code out.** `--exclude-path` and `--only-path` for files, `--exclude-declaration '*ForTesting'` for bodies,
  `--arid-call log` for calls whose removal or mutation proves nothing (logging, metrics).

### How tests run

- **Harness.** `--harness automatic` picks `swift test` for a package and `xcodebuild` for a project or workspace;
  `--project`/`--workspace` with `--scheme` and `--destination` select an Xcode build. `--trust-project` is required:
  Litmus builds and runs the project's code.
- **Narrowing.** Each mutant runs only the test targets that can reach it, then (with per-test reach, the default) only
  the suites that did; a survivor is rechecked against every covering target, so no kill is lost
  ([proofs](proofs.md)). `--test-target` restricts further by hand; `--no-test-target-selection` turns narrowing off.
- **Unsafe trade-offs.** `--package-tests-only` (formerly `--unsafe-package-tests`) runs only the mutated package's
  own tests, and `--assume-independent-tests` skips the recheck: faster, and they can report survivors a full run kills.
  The report says when they were on.
- **Kill confirmation.** By default a failing run is rerun with the failing tests alone, without the mutant, to rule out
  a flaky test; `--kill-confirmation none` trusts the first failure (crashes and timeouts are still confirmed).
- **Time.** `--timeout` caps each test run (the deadline is otherwise derived from the baseline); `--build-timeout`
  caps each build. `--simulators N` runs N simulators in parallel under Xcode, `--reuse-simulators` keeps them between
  runs.

### Where results go

- **`--output`** is the run directory: `run.json`, the evidence, logs. `--report xcode|json|sarif|markdown` prints that
  report on stdout instead of the artifact; with `--baseline`, findings already on the base branch are left out, and
  `--minimum-score` fails a score below it. `litmus analyze --results run.json` renders a run again later, with the
  same gates (`--strict`, `--baseline`, `--minimum-score`, `--maximum-score-drop`) and `--relative-to` for portable
  paths.
- **`--result-store`** reuses verdicts of unchanged mutants across runs (keyed on everything that can change a verdict);
  `--store-read-only` for jobs that must not write a shared store. `--workspace persistent:DIR` keeps the build between
  runs.
- **`--verbose`** traces every build and test run with timestamps on stderr.

## Commands

## `litmus plan`

Discover syntax mutation candidates without building or executing project code.

`litmus plan [<options>] [<root>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Subject root containing all local dependencies; copied by default (in-place mode deliberately rewrites and restores it). |

| Options | Default | What it does |
| --- | --- | --- |
| `--config <config>` |  | Configuration file: exclude, and include in .litmus.json or the litmus section. |
| `--exclude-path <exclude-path>` |  | Exclude a substring/glob from mutation discovery (repeatable). |
| `--only-path <only-path>` |  | Mutate only files matching a substring/glob (repeatable). |
| `--arid-call <arid-call>` |  | Call name/prefix neither removed by remove-call nor mutated inside its arguments (repeatable). |
| `--exclude-declaration <exclude-declaration>` |  | Declaration name or *-pattern whose body is not mutated, e.g. *ForTesting (repeatable). |
| `--accepted-file <accepted-file>` | `.litmus-accepted.json at the root` | Acceptance file of reviewed equivalent mutants. |
| `--index-store-path <index-store-path>` | `auto-discovered when needed` | Explicit index store path for type-directed operators. |
| `--operators <operators>` | `the stable tier` | Operators to mutate, comma-separated rule ids, or the groups all (every logic operator), ui and fault. Known: negate-condition, swap-ternary, replace-logical, replace-relational, flip-boolean, replace-arithmetic, replace-range, remove-negation, replace-nil-coalescing, remove-call, remove-view-element, replace-stdlib-semantic, remove-normalization, replace-optional-chain, return-boundary, return-constant, empty-body, empty-closure-body, remove-switch-case, nullify-optional-binding, negate-is-empty, skip-loop, swap-break-continue, replace-bitwise, remove-unary-minus, remove-defer, remove-cleanup-call, weaken-capture, swap-async-order, replace-collection-transform, swap-first-last, negate-disabled, remove-presentation, remove-view-action, neutralize-view-modifier, remove-accessibility-metadata. |
| `--operator-tier <operator-tier>` |  | Operator tier to mutate: stable (default), standard (adds comparisons, booleans, arithmetic, ranges, negation, nil-coalescing) or experimental (adds call removal). UI and extended operators require --operators. |
| `--fault-operators` |  | Include the fault-injection operators (remove-defer, remove-cleanup-call, weaken-capture, swap-async-order). |
| `--ui-operators` |  | Include the SwiftUI UI-domain operators (remove-view-element, negate-disabled, remove-presentation, remove-view-action). |
| `--subsumption <subsumption>` | `minimal` | Cross-operator equivalent-mutant subsumption: minimal (default; drops provably duplicate mutants) or none. |
| `--diff <diff>` |  | Limit to the change in this unified diff (paths relative to --diff-root). |
| `--diff-base <diff-base>` |  | Limit to the change from the merge base with this revision to the working tree (git; tracked files only). |
| `--diff-root <diff-root>` | `the enclosing git work tree, else the root` | Directory the --diff paths are relative to. |
| `--diff-strip <diff-strip>` | `detect git's a/ and b/` | Leading path components to strip from --diff paths. |
| `--diff-scope <diff-scope>` | `lines` | lines: sites on changed lines; files: every site of changed files, changed lines first. |
| `--include-test-changes` |  | Also mutate the production code the change's test edits can affect: the mutants changed tests reached (with --reach-from), else the files their test targets cover. |
| `--package-path <package-path>` |  | Package directory relative to root; limit mutation discovery to this package. |
| `--output <output>` |  | Output plan (.json or .pb); stdout JSON when omitted. |
| `--jobs <jobs>` | `4` | Bounded source-discovery parallelism, 1...16. |


## `litmus run`

Build and test mutants in an owned snapshot. Executes trusted project code.

`litmus run [<options>] [<root>] --output <output>`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Subject root containing all local dependencies; copied by default (in-place mode deliberately rewrites and restores it). |

| Options | Default | What it does |
| --- | --- | --- |
| `--config <config>` |  | Configuration file: exclude, and include in .litmus.json or the litmus section. |
| `--exclude-path <exclude-path>` |  | Exclude a substring/glob from mutation discovery (repeatable). |
| `--only-path <only-path>` |  | Mutate only files matching a substring/glob (repeatable). |
| `--arid-call <arid-call>` |  | Call name/prefix neither removed by remove-call nor mutated inside its arguments (repeatable). |
| `--exclude-declaration <exclude-declaration>` |  | Declaration name or *-pattern whose body is not mutated, e.g. *ForTesting (repeatable). |
| `--accepted-file <accepted-file>` | `.litmus-accepted.json at the root` | Acceptance file of reviewed equivalent mutants. |
| `--index-store-path <index-store-path>` | `auto-discovered when needed` | Explicit index store path for type-directed operators. |
| `--operators <operators>` | `the stable tier` | Operators to mutate, comma-separated rule ids, or the groups all (every logic operator), ui and fault. Known: negate-condition, swap-ternary, replace-logical, replace-relational, flip-boolean, replace-arithmetic, replace-range, remove-negation, replace-nil-coalescing, remove-call, remove-view-element, replace-stdlib-semantic, remove-normalization, replace-optional-chain, return-boundary, return-constant, empty-body, empty-closure-body, remove-switch-case, nullify-optional-binding, negate-is-empty, skip-loop, swap-break-continue, replace-bitwise, remove-unary-minus, remove-defer, remove-cleanup-call, weaken-capture, swap-async-order, replace-collection-transform, swap-first-last, negate-disabled, remove-presentation, remove-view-action, neutralize-view-modifier, remove-accessibility-metadata. |
| `--operator-tier <operator-tier>` |  | Operator tier to mutate: stable (default), standard (adds comparisons, booleans, arithmetic, ranges, negation, nil-coalescing) or experimental (adds call removal). UI and extended operators require --operators. |
| `--fault-operators` |  | Include the fault-injection operators (remove-defer, remove-cleanup-call, weaken-capture, swap-async-order). |
| `--ui-operators` |  | Include the SwiftUI UI-domain operators (remove-view-element, negate-disabled, remove-presentation, remove-view-action). |
| `--subsumption <subsumption>` | `minimal` | Cross-operator equivalent-mutant subsumption: minimal (default; drops provably duplicate mutants) or none. |
| `--diff <diff>` |  | Limit to the change in this unified diff (paths relative to --diff-root). |
| `--diff-base <diff-base>` |  | Limit to the change from the merge base with this revision to the working tree (git; tracked files only). |
| `--diff-root <diff-root>` | `the enclosing git work tree, else the root` | Directory the --diff paths are relative to. |
| `--diff-strip <diff-strip>` | `detect git's a/ and b/` | Leading path components to strip from --diff paths. |
| `--diff-scope <diff-scope>` | `lines` | lines: sites on changed lines; files: every site of changed files, changed lines first. |
| `--include-test-changes` |  | Also mutate the production code the change's test edits can affect: the mutants changed tests reached (with --reach-from), else the files their test targets cover. |
| `--project <project>` |  | Relative .xcodeproj/.xcworkspace inside root. Omit for Swift packages. |
| `--package-path <package-path>` |  | Package directory relative to root; snapshot the containing root and execute inside this package. Cannot combine with --project. |
| `--scheme <scheme>` |  | Xcode scheme (required for iOS packages/projects). |
| `--test-plan <test-plan>` |  | Explicit Xcode test plan configured by the scheme; requires --scheme. |
| `--destination <destination>` |  | Xcode destination (supply an existing simulator ID for reproducibility). |
| `--all-test-targets` |  | Instead of --scheme: test every unit-test target of --project through a scheme Litmus writes into its workspace copy. |
| `--include-ui-tests` |  | With --all-test-targets: UI-test targets too. |
| `--output <output>` |  | New run directory OUTSIDE the source tree; contains checkpoints, evidence and build artifacts. |
| `--batch-size <batch-size>` | `256` | Maximum sites per schema build, 1...1024. |
| `--build-timeout <build-timeout>` | `900` | Build deadline in seconds, 1...86400. |
| `--timeout <timeout>` | `300` | Upper bound of the per-suite deadline in seconds; the deadline derives from the baseline. |
| `--baseline-timeout <baseline-timeout>` | `1800` | Deadline of a run of the unmodified suite in seconds, 1...86400: its first run on new simulators can take several times a warm one. |
| `--timeout-factor <timeout-factor>` | `4` | Deadline = baseline duration × this factor + 2 s (at least 3 s, at most --timeout). |
| `--jobs <jobs>` | `CPUs − 1` | Mutants tested at once; Xcode and `swift test` run one. |
| `--harness <harness>` | `automatic` | How tests run: automatic, swift-test (host packages, one worker) or xcodebuild (Xcode projects). automatic picks direct bundles for host packages and, for an Xcode project on a simulator, Litmus's simulator helper, falling back to xcodebuild when the helper cannot pass the unmodified suite. xcodebuild forces xcodebuild from the start (as --no-simulator-helper), for apps whose tests need their host app launched. |
| `--swiftpm-build-system <swiftpm-build-system>` | `the toolchain's` | SwiftPM build system for host packages: native or swiftbuild. |
| `--no-fail-fast` |  | Run every mutant's whole suite instead of stopping at its first Swift Testing failure. |
| `--kill-confirmation <kill-confirmation>` | `its failing tests rerun alone, with and without the mutant` | How a kill is confirmed: targeted, full (the whole suite), or none (may count false kills: a flaky failure counts as a kill). |
| `--trust-project` |  | Required: authorize executing package manifests, plugins, build scripts and tests. Copying is NOT an OS sandbox. |
| `--keep-workspace` |  | Retain the workspace after a completed run; failed runs are always retained. |
| `--simulators <simulators>` | `1` | Simulators to test on at once for an Xcode run on an iOS Simulator, 1...16 (default 1: the destination itself). More are clones of it that Litmus makes, boots together and deletes at the end. |
| `--reuse-simulators` |  | With --simulators above 1: keep the extra simulators booted after the run and reuse them in later runs on this machine (their apps are removed first), instead of making and deleting them each run. |
| `--test-target <test-target>` |  | Run only this test target for every mutant (repeatable), instead of selecting per mutant. The baseline still runs them all. |
| `--progress/--no-progress` | `when standard error is a terminal` | One line on standard error per decided mutant. |
| `--verbose` |  | Log phases, builds, every test run and each note on standard error (implies --progress). |
| `--keep-result-bundles` |  | Keep every Xcode result bundle (hundreds of MiB each on an app); only each run's summary otherwise. |
| `--memory-limit <memory-limit>` | `4096` | Memory limit of a test process and what it starts, in MiB; past it, a crash. 0: none. |
| `--background` |  | Build and run first passes at background priority (2–15× slower); reruns that decide timeouts do not. A subject built with -warn-long-*-type-checking and warnings as errors may fail to build. |
| `--baseline-repetitions <baseline-repetitions>` | `3` | Runs of the unmutated suite looking for flaky Swift Testing tests, which are then left out (1: none). |
| `--suite-width <suite-width>` |  | Most Swift Testing tests one suite runs at once; workers are sized from it. |
| `--no-test-target-selection` |  | Run every test module for every mutant, not only the test targets that can reach its file. |
| `--package-tests-only` |  | May miss kills: run and build each mutant in a Swift package against that package's own test targets only. Tests of the app or of other packages that also reach the code are left out, so a mutant only they kill is reported surviving; never a false kill. The report lists it as a trade-off. |
| `--per-test-reach/--no-per-test-reach` | `on; survivors are rechecked against every covering test unless --assume-independent-tests` | Narrow each mutant to the suites that reached it in the control run, Swift Testing or XCTest. |
| `--assume-independent-tests` |  | May miss kills: do not rerun a survivor of a narrowed run against every covering test. Right when the tests do not depend on one another; saves a full covering run per survivor. The report lists it as a trade-off. |
| `--budget <budget>` |  | Seconds after which no schema build or first run starts; what did not run is reported, exit 0. |
| `--min-free-disk-mib <min-free-disk-mib>` | `4096` | No schema build or mutant run starts while the disk of the output, the source or the workspace has less free space than this, in MiB (0 checks nothing); what did not run is reported, exit 0. |
| `--max-mutants <max-mutants>` |  | Run at most this many mutants, changed lines first; the rest are reported as not run. |
| `--only-id <only-id>` |  | Run only this mutant (repeatable): its id, an id prefix of 8+ hex digits, or path:line[:operator]. Always executed, never reused. |
| `--verify-accepted` |  | Run accepted mutants too, and report those a test now detects (their acceptance is stale). |
| `--skip-failing-targets` |  | Exclude test targets that fail unmutated instead of stopping (implied by --all-test-targets); mutants only they cover are reported as not run. |
| `--unmutated-baseline` |  | Build and test the unmutated subject first, instead of using the first schema's inactive run. |
| `--result-store <result-store>` |  | Result store directory (outside the root): verdicts reused when their key matches, stored as decided. |
| `--store-read-only` |  | Read the result store, never write it (untrusted pull requests). |
| `--store-limit <store-limit>` | `1024` | Result store size bound in MiB; least recently used records are evicted past it. |
| `--reuse <reuse>` | `every input of the package and its local dependencies` | Reuse keys: closure or declaration (may reuse stale verdicts: the mutated declaration and its test targets only). |
| `--resume <resume>` |  | Reuse the decided verdicts of an earlier run directory whose keys still match. |
| `--reach-from <reach-from>` |  | A nightly run (its run.json, or its directory): its flaky tests and, where keys match, its per-test reach. |
| `--shard <shard>` |  | Run shard k of n (k/n): whole module units; put the shards together with `litmus merge`. |
| `--shard-strategy <shard-strategy>` | `module` | How --shard divides the plan: module (whole module units) or mutant (single mutants, finest balance). |
| `--no-simulator-helper` |  | Run Xcode tests through xcodebuild only, not through Litmus's simulator helper for hostless bundles. |
| `--shared-process <shared-process>` | `auto` | auto (default): decide kills in a helper that keeps the test bundle loaded when it pays; on; off. macOS SwiftPM. |
| `--xcodebuild-argument <xcodebuild-argument>` |  | An extra xcodebuild argument for builds and test runs (repeatable), e.g. -skipPackagePluginValidation. |
| `--report <report>` |  | Print this report of the run on stdout instead of the artifact: xcode, json, sarif or markdown. |
| `--baseline <baseline>` |  | With --report: baseline file whose findings are left out (the base branch's, for the gate). |
| `--minimum-score <minimum-score>` |  | Fail when the mutation score is below this percentage (0...100). |
| `--maximum-score-drop <maximum-score-drop>` |  | Fail when the score fell by more than this many percentage points from --baseline-run. |
| `--baseline-run <baseline-run>` |  | An earlier run (.json, .pb or its directory) the score drop is measured from; both whole-subject. |
| `--gate <gate>` |  | With --report: new-survivors fails on survivors the --baseline does not hold. |
| `--workspace <workspace>` | `a fresh copy` | copy, persistent:<dir> (kept and synchronised: incremental builds), or in-place (CI: the checkout itself, originals backed up and restored). |
| `--build-directory <build-directory>` |  | Directory holding Xcode's DerivedData (reuse a CI job's build); default: the run's or the persistent one. |


## `litmus analyze`

Report historical mutation evidence; validate all input bytes before allowing a green gate.

`litmus analyze [<options>] [<root>] --results <results>`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Current subject root. |

| Options | Default | What it does |
| --- | --- | --- |
| `--diff <diff>` |  | Limit to the change in this unified diff (paths relative to --diff-root). |
| `--diff-base <diff-base>` |  | Limit to the change from the merge base with this revision to the working tree (git; tracked files only). |
| `--diff-root <diff-root>` | `the enclosing git work tree, else the root` | Directory the --diff paths are relative to. |
| `--diff-strip <diff-strip>` | `detect git's a/ and b/` | Leading path components to strip from --diff paths. |
| `--diff-scope <diff-scope>` | `lines` | lines: sites on changed lines; files: every site of changed files, changed lines first. |
| `--include-test-changes` |  | Also mutate the production code the change's test edits can affect: the mutants changed tests reached (with --reach-from), else the files their test targets cover. |
| `--results <results>` |  | Run artifact (.json or .pb). Missing data never means clean. |
| `--format <format>` | `xcode` | xcode, json, sarif, markdown (job summary), github (workflow annotations), github-summary (step summary with diffs), html (one self-contained page to explore), stryker (mutation-testing-report-schema 2) or agent (one self-contained record per gap, for coding agents). |
| `--domain <domain>` | `all` | With --format agent: the gaps of logic, ui or all mutants. |
| `--compare <compare>` |  | With --format github-summary: an earlier run artifact (.json or .pb) to compare scores and verdicts. |
| `--relative-to <relative-to>` |  | Print paths relative to this root (must be the current subject root in this version). |
| `--only <only>` |  | Scope the report to a source file (repeatable), not test execution. |
| `--only-from <only-from>` |  | Read report scope from a newline-delimited path file. |
| `--strict` |  | Fail on survivors (warnings) as well as unresolved outcomes. |
| `--baseline <baseline>` |  | Baseline file: findings whose fingerprints it holds are left out (anchored or classic). |
| `--write-baseline <write-baseline>` |  | Write the current findings' anchored fingerprints as a baseline to this file, then exit 0. |
| `--minimum-score <minimum-score>` |  | Fail when the mutation score is below this percentage (0...100). |
| `--maximum-score-drop <maximum-score-drop>` |  | Fail when the score fell by more than this many percentage points from --baseline-run. |
| `--baseline-run <baseline-run>` |  | An earlier run (.json, .pb or its directory) the score drop is measured from; both whole-subject. |
| `--gate <gate>` |  | new-survivors: fail on survivors and uncovered mutants the --baseline (base branch) does not hold. |


## `litmus census`

Count where candidate operators would apply (syntax only; sizes operators before they exist).

`litmus census [<options>] [<root>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Subject root containing all local dependencies; copied by default (in-place mode deliberately rewrites and restores it). |

| Options | Default | What it does |
| --- | --- | --- |
| `--config <config>` |  | Configuration file: exclude, and include in .litmus.json or the litmus section. |
| `--exclude-path <exclude-path>` |  | Exclude a substring/glob from mutation discovery (repeatable). |
| `--only-path <only-path>` |  | Mutate only files matching a substring/glob (repeatable). |
| `--arid-call <arid-call>` |  | Call name/prefix neither removed by remove-call nor mutated inside its arguments (repeatable). |
| `--exclude-declaration <exclude-declaration>` |  | Declaration name or *-pattern whose body is not mutated, e.g. *ForTesting (repeatable). |
| `--accepted-file <accepted-file>` | `.litmus-accepted.json at the root` | Acceptance file of reviewed equivalent mutants. |
| `--index-store-path <index-store-path>` | `auto-discovered when needed` | Explicit index store path for type-directed operators. |
| `--operators <operators>` | `the stable tier` | Operators to mutate, comma-separated rule ids, or the groups all (every logic operator), ui and fault. Known: negate-condition, swap-ternary, replace-logical, replace-relational, flip-boolean, replace-arithmetic, replace-range, remove-negation, replace-nil-coalescing, remove-call, remove-view-element, replace-stdlib-semantic, remove-normalization, replace-optional-chain, return-boundary, return-constant, empty-body, empty-closure-body, remove-switch-case, nullify-optional-binding, negate-is-empty, skip-loop, swap-break-continue, replace-bitwise, remove-unary-minus, remove-defer, remove-cleanup-call, weaken-capture, swap-async-order, replace-collection-transform, swap-first-last, negate-disabled, remove-presentation, remove-view-action, neutralize-view-modifier, remove-accessibility-metadata. |
| `--operator-tier <operator-tier>` |  | Operator tier to mutate: stable (default), standard (adds comparisons, booleans, arithmetic, ranges, negation, nil-coalescing) or experimental (adds call removal). UI and extended operators require --operators. |
| `--fault-operators` |  | Include the fault-injection operators (remove-defer, remove-cleanup-call, weaken-capture, swap-async-order). |
| `--ui-operators` |  | Include the SwiftUI UI-domain operators (remove-view-element, negate-disabled, remove-presentation, remove-view-action). |
| `--subsumption <subsumption>` | `minimal` | Cross-operator equivalent-mutant subsumption: minimal (default; drops provably duplicate mutants) or none. |
| `--format <format>` | `text` | json or text. |


## `litmus restore`

Restore the files an interrupted in-place run left rewritten (from <root>/.litmus/restore).

`litmus restore [<root>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Subject root of the in-place run. |


## `litmus merge`

Merge the run directories of every shard of one run (--shard k/n) into one artifact.

`litmus merge <runs> ... --output <output>`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<runs>` |  | The shards' run directories. |

| Options | Default | What it does |
| --- | --- | --- |
| `--output <output>` |  | New directory for the merged run.json and run.pb. |


## `litmus check`

Check package paths, discoverable Xcode test plans, or an existing .xctestrun without building or executing project code.

`litmus check [<root>] [--project <project>] [--package-path <package-path>] [--scheme <scheme>] [--test-plan <test-plan>] [--destination <destination>] [--all-test-targets] [--include-ui-tests] [--xctestrun <xctestrun>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Repository/snapshot root containing local dependencies. |

| Options | Default | What it does |
| --- | --- | --- |
| `--project <project>` |  | Relative .xcodeproj/.xcworkspace inside root. Omit for Swift packages. |
| `--package-path <package-path>` |  | Package directory relative to root; snapshot the containing root and execute inside this package. Cannot combine with --project. |
| `--scheme <scheme>` |  | Xcode scheme (required for iOS packages/projects). |
| `--test-plan <test-plan>` |  | Explicit Xcode test plan configured by the scheme; requires --scheme. |
| `--destination <destination>` |  | Xcode destination (supply an existing simulator ID for reproducibility). |
| `--all-test-targets` |  | Instead of --scheme: test every unit-test target of --project through a scheme Litmus writes into its workspace copy. |
| `--include-ui-tests` |  | With --all-test-targets: UI-test targets too. |
| `--xctestrun <xctestrun>` |  | Existing .xctestrun artifact to inspect for runnable test bundles. |


## `litmus accept`

Accept a reviewed equivalent mutant in .litmus-accepted.json, with the reason, instead of a comment in the source.

`litmus accept <mutant> --from <from> --reason <reason> [--root <root>] [--accepted-file <accepted-file>] [--force]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<mutant>` |  | The mutant: its id, an id prefix of 8+ hex digits, or path:line:operator. |

| Options | Default | What it does |
| --- | --- | --- |
| `--from <from>` |  | The run directory (or run.json) the mutant was reported in. |
| `--reason <reason>` |  | Why it is equivalent: the invariant or algebra that proves it (10+ non-space characters). |
| `--root <root>` | `.` | Subject root holding the acceptance file. |
| `--accepted-file <accepted-file>` | `.litmus-accepted.json at the root` | Acceptance file. |
| `--force` |  | Accept a mutant the run detected all the same. |


## `litmus agent-guide`

Print, or install for coding agents, the workflow that closes mutation gaps with Litmus.

`litmus agent-guide [--install] [--target <target> ...] [--root <root>]`

| Options | Default | What it does |
| --- | --- | --- |
| `--install` |  | Write the guide into the repository instead of printing it. |
| `--target <target>` | `agents` | With --install: agents (.agents/skills), claude (.claude/skills) or agents-md (repeatable). |
| `--root <root>` | `.` | Repository root to install into. |


## `litmus clean`

Remove what interrupted or finished runs left: orphaned pool simulators, and the workspaces and build products of run directories.

`litmus clean [--simulators] [--run <run> ...] [--dry-run]`

| Options | Default | What it does |
| --- | --- | --- |
| `--simulators` |  | Delete simulators of dead runs' pools (default when no run directory is given). |
| `--run <run>` |  | A finished run directory whose workspace and build products to remove (repeatable). |
| `--dry-run` |  | Say what would be removed, remove nothing. |


## `litmus unaccept`

Remove a mutant's acceptance from .litmus-accepted.json.

`litmus unaccept <id> [--root <root>] [--accepted-file <accepted-file>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<id>` |  | The accepted mutant id. |

| Options | Default | What it does |
| --- | --- | --- |
| `--root <root>` | `.` | Subject root holding the acceptance file. |
| `--accepted-file <accepted-file>` | `.litmus-accepted.json at the root` | Acceptance file. |


## `litmus store`

Inspect, garbage-collect, pack or unpack a Litmus result store.

`litmus store <subcommand>`


## `litmus store status`

Show record counts, byte usage and age bounds.

`litmus store status <directory> [--json]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<directory>` |  | Result store directory. |

| Options | Default | What it does |
| --- | --- | --- |
| `--json` |  | Emit JSON instead of human-readable text. |


## `litmus store gc`

Remove corrupt records, expired records, and records exceeding a size cap.

`litmus store gc <directory> [--max-age-days <max-age-days>] [--max-size-mib <max-size-mib>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<directory>` |  | Result store directory. |

| Options | Default | What it does |
| --- | --- | --- |
| `--max-age-days <max-age-days>` |  | Remove records not touched within this many days. |
| `--max-size-mib <max-size-mib>` |  | Store size cap in MiB: the oldest records are evicted until the store fits (unpack: 2048 by default). |


## `litmus store pack`

Pack verified store records into a single integrity-checked archive for CI cache upload.

`litmus store pack <directory> --output <output>`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<directory>` |  | Result store directory. |

| Options | Default | What it does |
| --- | --- | --- |
| `--output <output>` |  | Destination archive file path. |


## `litmus store unpack`

Unpack and verify records from a packed archive into a result store.

`litmus store unpack <archive> --into <into> [--max-size-mib <max-size-mib>]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<archive>` |  | Packed store archive file path. |

| Options | Default | What it does |
| --- | --- | --- |
| `--into <into>` |  | Destination result store directory (created if missing). |
| `--max-size-mib <max-size-mib>` |  | Store size cap in MiB: the oldest records are evicted until the store fits (unpack: 2048 by default). |


## `litmus mcp`

Serve Litmus's plan, run, gaps and accept tools to coding agents over MCP (stdio).

`litmus mcp`


## `litmus watch`

Rerun the mutants of the working tree's changes whenever a Swift file is saved. Pass `litmus run` arguments after `--`, such as `-- --trust-project --scheme App`.

`litmus watch [<root>] [--base <base>] [--interval <interval>] [--passes <passes>] -- [<run-arguments> ...]`

| Arguments | Default | What it does |
| --- | --- | --- |
| `<root>` | `.` | Subject root. |
| `<run-arguments>` |  | More `litmus run` arguments. |

| Options | Default | What it does |
| --- | --- | --- |
| `--base <base>` | `HEAD` | Mutate what changed since this git revision. |
| `--interval <interval>` | `1` | Seconds between checks for saved files. |
| `--passes <passes>` | `0` | Stop after this many passes (0: until interrupted). |
