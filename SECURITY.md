# Security

## Running project code

`plan` reads source and project files without executing a package manifest for classification. `run --trust-project` executes manifests, plugins, build scripts, and tests with the invoking user's permissions.

A copied workspace is not an operating-system sandbox. For untrusted projects, use a disposable restricted runner without credentials, signing material, production data, or unrelated workspaces. Enforce network and secret policies outside Litmus.

## Workspace safety

The default copied workspace leaves original source untouched. Persistent workspaces synchronize a separate copy. In-place execution deliberately rewrites the checkout, with backups, locking, and restoration. Avoid concurrent modification, and use `litmus restore` if an interrupted run leaves pending restoration.

Symlinks are skipped rather than followed during snapshots, and unsupported special files are refused. These checks do not protect against all hostile filesystem races or malicious scripts.

## Artifacts and result stores

Content hashes and protobuf framing detect changed or corrupt inputs. Unsigned records do not establish authenticity. Set `LITMUS_STORE_KEY` to authenticate shared result-store records and keep it unavailable to untrusted writers. Use read-only store access where appropriate.

Pin toolchains and dependencies in CI. Evidence validation does not cover every environmental input, filesystem metadata, or external service. Mutation outcomes should complement code review and other testing, not serve as the sole basis for release approval.

## Process controls

Commands have output limits and deadlines. Cancellation terminates supervised processes and preserves incomplete evidence. Simulator services have separate lifecycles; Litmus does not perform global simulator cleanup. Resource sampling is not a security boundary.

## Reporting vulnerabilities

Report security concerns privately through [GitHub security advisories](https://github.com/g-cqd/litmus/security/advisories/new) when private reporting is available. Do not include credentials or sensitive project data in public issues. If private reporting is unavailable, open a minimal issue requesting a private contact without disclosing exploit details.

## Response targets (best-effort, solo maintainer)

This project is maintained by a single developer on a best-effort basis; the targets below are realistic guidelines
rather than contractual SLAs:

| Milestone | Best-effort target |
| --- | --- |
| Private acknowledgement | Within **7–14 days** |
| Initial triage & severity confirmation | Within **30 days** |
| Fix & advisory — **Critical** | Within **30 days** (sooner when actively exploited) |
| Fix & advisory — **High** | Within **60–90 days** |
| Fix — **Medium / Low** | Next scheduled release, as time permits |

Security fixes in released versions are published with a GitHub Security Advisory (and CVE identifier where applicable)
and named in the release notes.

## Release Verification & Supply-Chain Integrity

All commits on `main` and all release tags are signed with GPG key `9FE7C7E8522EE497` (fingerprint:
`1BF1 901A 8C67 2E9B C12E 1B31 9FE7 C7E8 522E E497`).

Each release of `litmus` carries, per platform, an archive (`litmus-<version>-<platform>.tar.gz`), a SwiftPM artifact bundle
(`litmus-<version>.artifactbundle.zip`), a CycloneDX SBOM of the resolved dependencies with their licenses
(`litmus-<version>.sbom.cdx.json`), and a `.sha256` file for each. GitHub build-provenance attestations (SLSA) cover the
archives and the bundle.

Verify a release before use:

```sh
git tag -v <tag>                                     # the signed tag
shasum -a 256 -c litmus-<version>-macos-arm64.tar.gz.sha256
gh attestation verify litmus-<version>-macos-arm64.tar.gz --owner g-cqd   # built by this repository's workflow
```

The macOS binaries are not yet signed with a Developer ID or notarized: Gatekeeper quarantines a downloaded binary until
you remove the attribute (`xattr -d com.apple.quarantine <binary>`) after checking the attestation above.

## Dependencies

- Every dependency is pinned by `Package.resolved`; [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md) lists each one with
  its version, revision, whether `Package.swift` names it, and the license its own license file states. CI regenerates
  that file (`swift-ci licenses`) and fails when it differs, or when a license cannot be read.
- GitHub Actions are pinned by commit SHA. Dependabot proposes updates after a cooling-off period, and the advisory check
  runs on every push.

## Repository Protection

- `main`: only signed commits, never deleted; a pull request merges only once the CI gate (`Checks / Gate`) passes.
- Release tags (`v*`): never moved or deleted once pushed.
- Secret scanning with push protection, and private vulnerability reporting, are enabled.
