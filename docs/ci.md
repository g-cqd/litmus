# CI and incremental runs

## Changed-line checks

Fetch enough Git history to resolve the chosen base revision, then run:

```sh
litmus run . --trust-project --diff-base origin/main --budget 600 \
  --result-store /tmp/litmus-store --output /tmp/litmus-pr --report json
```

For a merge commit, `HEAD^1` can identify its target parent if the checkout includes that parent. Choose the base explicitly for other checkout strategies.

Add `--include-test-changes` so a pull request that only edits tests plans the code those tests decide, and `--reach-from NIGHTLY/run.json` (a nightly run, which records per-test reach by default) to narrow that to the mutants the changed tests reached. Accepted mutants (`.litmus-accepted.json`) are left out of every run; a nightly `--verify-accepted` run reports stale acceptances.

## Score gates in CI

```sh
litmus run . --trust-project --operator-tier standard --budget 1500 \
  --minimum-score 70 --maximum-score-drop 3 --baseline-run /tmp/main-run/run.json \
  --output /tmp/litmus-run
```

`--baseline-run` is a whole-subject run on the target branch with the same operators; on a changed-lines run the drop gate refuses to compare, because a pull request's score measures only its change. Use `--minimum-score` there, or `--gate new-survivors`.

## GitHub Action

`action/action.yml` is a composite action for macOS runners: it builds the chosen Litmus ref, runs `litmus run` on a pull request's changed lines, writes the Markdown report to the job summary, and exports the report path, run directory and score.

```yaml
- uses: actions/checkout@v4
  with: { fetch-depth: 0 }
- uses: g-cqd/litmus/action@v0.4.1
  with:
    operator-tier: standard
    minimum-score: "70"
    budget-seconds: "1500"
```

Inputs: `path`, `package-path`, `scheme`, `destination`, `operator-tier`, `base`, `budget-seconds`, `minimum-score`, `baseline`, `gate`, `result-store`, `extra-arguments`. The action has been run as a script against a fixture; it has not been run on a GitHub-hosted runner.

## Workspaces

- `--workspace copy` creates a fresh copy and leaves the original source unchanged.
- `--workspace persistent:DIR` synchronizes a reusable copy and retains its build output: unchanged files keep their modification times, so the next run's build is incremental. Give it, and the package checkouts the build reads, paths that stay the same across runs; a path that changes per run makes every build cold. A run that finds the workspace held by another run builds in a fresh copy instead of failing.
- `--workspace in-place` backs up originals before rewriting the checkout and restores them after each batch, on handled errors, and on termination signals.

A workspace lock prevents simultaneous runs from sharing a persistent or in-place workspace. Use `litmus restore DIR` after an interruption if restoration is still required. Do not run builds or editors that rewrite files concurrently with in-place mutation.

Copied workspaces must include required local package dependencies. Copying only a package with sibling path dependencies does not copy those siblings. Use the containing repository as root with `--package-path relative/package` to preserve siblings and run from the package directory, or use in-place execution. `--build-directory DIR` retains Xcode DerivedData separately.

## Verdict reuse

`--result-store DIR` stores verified verdict records outside the source root. The default `--reuse closure` keys results on the package and its local dependencies, toolchain, and execution options. External dependencies outside an in-place subject root conservatively disable reuse. `--reuse declaration` provides narrower reuse and should be evaluated against the project's dependency model.

Set `LITMUS_STORE_KEY` to authenticate records with HMAC-SHA256. Keep the key private to trusted jobs. Use `--store-read-only` for jobs that must not modify a shared store. Unsigned records detect corruption, not an attacker controlling the store. The default size limit is 1024 MiB; `--store-limit` changes it. Use `litmus store status DIR`, `litmus store gc DIR [--max-age-days N] [--max-size-mib N]`, `litmus store pack DIR --output cache.pack`, and `litmus store unpack cache.pack --into DIR` to inspect, prune, and exchange verified store archives across CI jobs.

`--resume RUN` reuses matching verdicts from a prior run. `--reach-from RUN` (a `run.json` or a run directory) imports flaky-test information and matching per-test reach evidence. Neither option makes incompatible verdicts reusable.

## Baselines

Generate a baseline from a completed run on the target branch:

```sh
litmus analyze . --results /tmp/litmus-full/run.pb --write-baseline /tmp/litmus-baseline.json
```

Compare a pull request against it:

```sh
litmus run . --trust-project --diff-base origin/main \
  --baseline /tmp/litmus-baseline.json --gate new-survivors \
  --output /tmp/litmus-pr --report json
```

Keep baselines separated by project and update them only from trusted runs. A baseline suppresses known findings; it does not prove those behaviors are correct.

## Budgets and sharding

`--budget SECONDS` stops starting new work after the budget, rather than killing work already running. `--max-mutants N` limits mutations tested. Both report untested mutations explicitly.

`--shard k/n` assigns whole-module units to workers (balanced by historical runtime when `--reach-from` supplies a prior run, else by mutant count); `--shard-strategy mutant` assigns single mutants instead, for plans whose modules are few or uneven. Each shard still builds the whole project: which test modules a mutant needs is known only after the baseline. Combine compatible shard results with `litmus merge`; incompatible runs are rejected. `litmus analyze --format github` emits GitHub Actions `::warning` and `::error` workflow annotations directly on pull request diffs. `--format github-summary` writes a step summary for `$GITHUB_STEP_SUMMARY`: logic and UI scores, one collapsible diff per survivor and uncovered mutant, and with `--compare <earlier run>` the change in points and the mutants that run detected and this one does not.

## Housekeeping

`litmus clean` deletes simulators left by pools of killed runs; `litmus clean --run DIR` removes a finished run's workspace copy and build products while keeping its evidence. Both accept `--dry-run`.
