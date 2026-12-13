# What narrowing is proved to keep

Litmus runs a mutant against fewer tests than the whole suite: the test targets that can run its code, then the suites
that reached it. This page says why that loses no kill, what is proved, what is assumed, and which code each statement
is about. The proofs are in [`proofs/`](../proofs), in Lean 4 without libraries, and CI checks them
([`proofs.yml`](../.github/workflows/proofs.yml)): `cd proofs && lake build --wfail`.

`--package-tests-only` is outside this page: it leaves out test targets on purpose, and may miss kills. Without the
recheck (`--assume-independent-tests`), `no_lost_kill` no longer applies, and a survivor's verdict is the full one only
under isolation (A3, `narrowed_exact`).

## The argument

1. A test that never evaluates the mutated code cannot detect the mutant (assumption A1, below).
2. Every test that can evaluate it belongs to a covering test target (assumption A2 for the graph, theorem
   `close_exact` for the closure).
3. So every run that detects the mutant holds a covering test (`detecting_run_meets_covering`): the test targets Litmus
   leaves out of the build could not have killed it.
4. Within the covering targets, Litmus first runs the suites that reached the mutant. A failure there is a kill only
   when the same suites pass without the mutant (`narrowed_kill_genuine`: Litmus controls each distinct run). When they
   pass, the survivor is rechecked against every covering target, so no kill of the full run is lost (`no_lost_kill`).
5. When tests do not depend on one another (A3), the reaching suites alone decide as the full run would
   (`reaching_units_exact`, `narrowed_exact`); the recheck is what keeps the verdict right when they do.

## Proved

| Theorem | File | Statement | Code |
| --- | --- | --- | --- |
| `close_exact` | `Covering.lean` | The closure of the sources holds a node if and only if a source is reachable from it. | analyzerkit `ReverseClosure.close` |
| `covers_mono` | `Covering.lean` | More edges never make the covering set smaller: an edge added where a dependency is unknown is safe. | analyzerkit `dependencyEdges()` |
| `no_lost_kill` | `Narrowing.lean` | What the full covering run kills, narrowing kills. | `Judge` survivor recheck (`RunSession+Judging.swift`) |
| `narrowed_kill_genuine` | `Narrowing.lean` | A narrowed kill comes from a run that passes without the mutant and fails with it. | `Judge.controlSelections`, `Judge.selectionStages` |
| `detecting_run_meets_covering` | `Narrowing.lean` | With a sound covering set, every detecting run holds a covering test. | `PackageTestNarrowing.swift`, build narrowing |
| `covering_decides_suite` | `Narrowing.lean` | Under A3, the covering tests decide the mutant as the whole suite would. | |
| `reaching_units_exact`, `narrowed_exact` | `Narrowing.lean` | Under A3, the reaching suites decide as the covering tests do, and narrowing's verdict is the full one. | `Judge.stagedRun` |

## Assumed

- **A1, inertness.** A run in which no test evaluates the mutant's site behaves as the run without the mutant. The
  schema makes an inactive or unreached switch the original code; the flaky probe and the controls leave out tests that
  are not deterministic.
- **A2, the graph.** The dependency graph over-approximates "running this target can execute that target's code":
  target dependencies, hosts (`TEST_HOST`, `BUNDLE_LOADER`, `TEST_TARGET_NAME`), linked package products, and local
  package dependencies at package level (analyzerkit ADR-0033). Where the project cannot say (a manifest whose targets
  are computed, a project that cannot be read, several Xcode projects), the coverage is reported incomplete and Litmus
  narrows nothing for that file. Code reached only dynamically (loaded by name, plugins) is outside the graph.
- **A3, isolation** (exactness only, not soundness). A run fails exactly when one of its tests fails alone.

## How the code is tied to the proofs

- **SMT-LIB 2 contracts (`@Spec` / `@Proof` via `Contracts`):** Litmus also verifies its core arithmetic and scheduling invariants in-process with zero external Z3: `clampedMutationBatchSize` (clamps batch size into `1...1024`), `untestedMutantCount` (remaining mutants `total - tested` without underflow), `isNarrowingSafe` (narrowed selection never exceeds total mutant count), `isValidShardSelection` (1-based shard selection `1 <= index <= count <= 1024`), `floorDurationNanos` (enforces the 100 ms lower floor on recorded mutant cost), `unitCostMilliseconds` (converts accumulated nanosecond cost into milliseconds with a 100 ms floor), `isBelowDiskFloor` (free-space floor guard before starting work), `mebibytes` (overflow-free byte-to-MiB conversion), and `hasMeasuredMutants` (overflow-free check that `detected + undetected > 0`).
- **Citations.** Each declaration a statement is about carries a compile-time `@Proof(.<role>, .lean("<name>"))` macro (`realizes`,
  `establishes`, `relies`, `checked`); analyzerkit's `ReverseClosure` and `dependencyEdges` carry theirs. CI runs
  [`fcheck proofs`](https://github.com/g-cqd/fcheck/blob/main/docs/proofs.md) (`--strict`): every cited name is
  declared, rests only on Lean's standard axioms, and has the statement recorded in `.fcheck-proofs.json`; every
  theorem `.fcheck.json` requires is cited and explained on this page. A changed statement fails until the code citing
  it is read against it again and the lock is rewritten (`fcheck proofs Sources Tests --write-lock`).
- **Differential test.** `proofs/Vectors.lean` runs the proved closure on 500 generated graphs;
  `ProofVectorTests` checks the Swift closure against them, and CI regenerates them from the proofs.
- **Kernel replay and axioms.** CI builds with warnings as errors, replays the compiled proofs with `leanchecker`, and
  `proofs/Litmus/Audit.lean` pins the axioms of each headline theorem.

## Per-test reach

The suites that reached a mutant come from the control run: under `xcodebuild`, a probe library inserted into the test
processes names the running test when the mutated code is first evaluated on a task or thread (`XcodeTestProbe.swift`);
Swift Testing's `Test.current` is task-local, XCTest's current case comes from an `XCTestObservation`. Code evaluated
where no test is current (app launch, a detached task, another thread) records no test, and that mutant is not narrowed:
it runs its covering targets.
