# Privacy Policy

`litmus` is an open-source mutation testing tool for Swift packages and Xcode projects, licensed under the MIT License.

## What litmus itself does

- **No network access of its own.** `litmus` imports no networking framework and contacts no external API, license
  server or update endpoint.
- **No telemetry or analytics.** It collects, stores and transmits no usage data, crash reports, source code or personal
  data.
- **No accounts.** It needs no account, API key or external service.

## What it runs on your behalf

`litmus run`, `litmus watch` and `litmus mcp`'s `litmus_run` build and test the project you point them at, and refuse to
unless you pass `--trust-project` (or `trust_project: true`). They run your toolchain with your project's own
configuration:

- **Your build and tests can use the network.** `swift build`, `swift test` and `xcodebuild` resolve package
  dependencies (unless you pass `-disableAutomaticPackageResolution` or a resolved cache), run build plugins, and run
  your tests: whatever they do, including network access, happens with litmus as with any other build. Run untrusted
  projects in a sandbox or a disposable CI runner.
- **A probe in simulator test processes.** Under `xcodebuild` on an iOS Simulator, litmus builds a small library from
  source it ships (`XcodeTestProbe`) and inserts it into the test processes of control runs
  (`DYLD_INSERT_LIBRARIES`). It reports, to a file in the run directory, which test was running when a mutant's code
  ran. It reads only XCTest's and Swift Testing's own state, sends nothing anywhere, and is never added to the project.
- **Simulators.** With `--simulators` it creates simulator devices, which `litmus clean` removes.

## Data written locally

Run directories (`--output`), the result store (`--result-store`), persistent workspaces (`--workspace persistent:`)
and the caches of `litmus watch` and `litmus mcp` (`~/Library/Caches/litmus/`) contain copies of your source, build
products, test logs and verdicts. They stay on the machine or CI runner; delete them as you would build products.
`LITMUS_STORE_KEY` signs result-store records so a shared store cannot be tampered with.

## GDPR and enterprise compliance

litmus transmits no data off the host. What your build and tests do is governed by your project.

## Contact

For privacy or security inquiries, see [`SECURITY.md`](SECURITY.md).
