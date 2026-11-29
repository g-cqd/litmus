# Recipes

What to run for a given goal. Every option is described in [options](options.md); what a run does is in
[execution](execution.md).

## See which tests a change lacks, before pushing

```sh
litmus run . --trust-project --diff-base origin/main --output .litmus/run --report markdown
```

Mutates the changed lines with the stable operators and prints each survivor: a change to the code that no test noticed.
Write the missing test, or accept an equivalent mutant (`litmus accept`, with the reason).

## Gate a pull request (Swift package)

```sh
litmus run . --trust-project --diff-base origin/main --diff-scope lines \
  --operator-tier standard --result-store .litmus/store \
  --output "$RUNNER_TEMP/litmus" --report sarif > litmus.sarif
```

`--result-store` reuses the verdicts of unchanged mutants between pushes; keep it in a CI cache (`litmus store pack` and
`unpack` make one archive of it). See [CI](ci.md) for a complete workflow.

## Gate a pull request (iOS app with Xcode)

```sh
litmus run . --trust-project --harness xcodebuild \
  --project App.xcodeproj --scheme AppUnitTests \
  --destination "platform=iOS Simulator,name=iPhone 17 Pro,OS=latest" \
  --diff-base "$BASE" --diff-scope files --operators all \
  --simulators 2 --reuse-simulators --workspace persistent:"$CACHE"/workspace \
  --result-store "$CACHE"/verdicts --timeout 300 \
  --output "$RUNNER_TEMP/litmus" --report markdown
```

A persistent workspace keeps the build between runs (an incremental build of a mutant is seconds, the first one
minutes). Narrowing runs each mutant against the suites that reached it, found by a probe in the test process; survivors
are rechecked against every test target that can run the code, so verdicts are those of a full run.

## Faster, at the cost of possibly missed kills

```sh
litmus run … --package-tests-only --assume-independent-tests --kill-confirmation none
```

Only the mutated package's tests, no recheck of survivors, no confirmation of kills. Useful as a quick extra leg beside
the full one; the report says which shortcuts were on.

## Measure a whole package on a schedule

```sh
litmus run . --trust-project --operator-tier standard --shard 1/4 --output run-1   # one job per shard
litmus merge run-1/run.json run-2/run.json run-3/run.json run-4/run.json --output merged.json
litmus analyze . --results merged.json --format markdown
```

## While editing, with an agent

```sh
litmus watch . -- --trust-project          # reruns the changed code's mutants on every save
litmus mcp                                 # tools for coding agents: plan, run, gaps, accept
litmus agent-guide --install               # the workflow an agent follows to close gaps
```

## Before the first run

```sh
litmus check .                    # what Litmus would build and test, without running anything
litmus plan . --diff-base main    # the mutants it would make
```
