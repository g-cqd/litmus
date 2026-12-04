# Threat model

litmus mutates a Swift project's sources and runs the project's own tests against each mutant. Running a project's
tests runs its code: litmus executes untrusted code by design. It refuses to unless `--trust-project` is given, and
untrusted pull requests belong on an isolated, disposable runner. Everything a pull request can change is untrusted:
the sources, the tests, `.litmus.json`, accept directives, baselines and the manifests. The runner, its environment,
the toolchain and litmus's own binary are trusted.

## Inputs

| Input | Source | Trust | Limit | Tests |
|---|---|---|---|---|
| Running the project's tests | pull request | untrusted | refused without `--trust-project`; each mutant run has a deadline from observed timings (95th percentile, between a minimum and a cap) and a memory limit, past which it is stopped | `the observed deadline follows the 95th percentile within the minimum and the cap`, `a command past the memory limit is stopped and says so`, `a nonzero process exit without a test failure is never a kill` |
| The package and its manifests | pull request | untrusted | a manifest missing or a link leading out of the package is refused; local dependencies outside the root are diagnosed, not followed | `package validation refuses missing manifests and symlink escape`, `a manifest's local dependencies are read, and those outside the root are diagnosed with the command to run` |
| Test results (xcresult, journals) | the project's test run | untrusted | hostile counters are rejected before any arithmetic; a journal frame cut short or corrupt is rejected | `xcresult rejects hostile counters before arithmetic`, `the journal survives a frame cut short and rejects a corrupt one` |
| `.litmus.json`, plans and accept directives | pull request | untrusted | unknown plans, malformed plans and corrupt artifacts fail configuration checks; unknown accept directives are reported | `explicit plan selection rejects unknown plans and validates only the selected plan`, `disabled targets malformed plans and corrupt artifacts cannot pass configuration checks`, `aridCalls, excludeDeclarations and unknown accept directives work end-to-end` |
| The output directory | operator | partly trusted | existing output is refused before anything runs or changes it | `existing output is rejected before executing or changing its files` |
| The MCP and wire protocols | local client | partly trusted | unknown versions, duplicate payloads, malformed and unknown requests get errors | `wire rejects unknown versions duplicate payloads and corruption`, `notifications get no reply, and malformed or unknown requests get JSON-RPC errors` |
| CI annotations | litmus → the runner | trusted output | workflow-command characters in paths and messages are escaped | `GitHubReport escapes workflow-command characters and duration-balanced sharding balances heavy units` |
| The runner environment and toolchain | CI image | trusted | — | |

## Trust boundaries

- **Operator → litmus.** `--trust-project` is the operator's statement that the project's code may run on this machine;
  without it nothing of the project executes.
- **Project → runner.** With it, each mutant runs under a deadline and a memory limit; litmus treats a crash or a
  non-test exit as a non-kill, never as a pass of the gate.
- **Test results → report.** Everything the project's test run writes (xcresult bundles, journals) is parsed as
  hostile.
- **litmus → CI log.** Annotations escape workflow-command characters.

## Residual risks

- `--trust-project` on a pull request from a fork runs that fork's code with the runner's privileges: use an isolated,
  disposable runner without secrets for untrusted changes.
- The memory and time limits bound one mutant run, not the whole job; CI's job timeout bounds the run.
