# CLI v0.2.0 Compatibility Bridge Recovery Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a manually dispatched, reviewer-gated workflow that reconstructs and restores only the signed v0.2.0 bridge objects and legacy `/latest` pointer.

**Architecture:** Build the six binaries from the fixed `v0.2.0` tag with tool versions recorded in the historical run. Package them with the deterministic release script and verify them against the committed signed manifest before the protected job receives Cloudflare credentials. Publish only missing, hash-matching immutable bridge objects, then write `/latest`; preserve `/latest-v2`, installers, and Worker configuration.

**Tech Stack:** GitHub Actions, Rust stable toolchain `1.99.1`, cross `0.2.5`, cargo-xwin `0.23.1`, Zig `0.16.0`, cargo-zigbuild `0.24.0`, Bash, Wrangler, existing CLI release scripts.

**Spec:** `docs/superpowers/specs/2026-12-06-cli-bridge-recovery-design.md`

## Global Constraints

- Recovery is a manual dispatch from a `v0.2.0-recovery-*` tag and is restricted to repository owner ID `70755911`.
- The R2 write job requires the protected `release` environment and reviewer approval before credentials are available.
- The recovery tag pattern must be excluded from the normal semver release workflow.
- Any mismatch against the committed v0.2.0 signature, manifest, archive names, sizes, or hashes stops before Cloudflare credentials.
- Never write `latest-v2`, `install`, `install.ps1`, or Worker configuration.
- Never overwrite an existing versioned object unless its public bytes exactly match the verified bundle.
- Never open invitations; private-beta acceptance stays NO-GO.

## Review Focus

- Recovery tag accidentally triggers a normal product release — contract test proves the normal workflow excludes the recovery pattern.
- A manifest/archive mismatch reaches a Cloudflare step — package job verifies the signed manifest before the protected job can start.
- Existing immutable object has conflicting bytes — restore logic fails closed before any pointer update.
- Active `latest-v2` changes during recovery — restore logic snapshots it and rechecks before and after the legacy pointer write.
- A successful recovery overwrites current installers or active pointer — static contract asserts the workflow never writes those keys.
- Signature or archive hash mismatch — the recovery helper must fail before making any public GET or R2 request.

---

### Task 1: Add recovery workflow safety contract

**Files:**
- Create: `scripts/cli-bridge-recovery-workflow-test.sh`
- Modify: `Makefile`

**Interfaces:**
- The test reads `.github/workflows/cli-bridge-recovery.yml` and `.github/workflows/release.yml`.
- `make workflow-test` runs the new test alongside `cli-release-workflow-test.sh`.

- [x] **Step 1: Write the failing contract test** asserting manual dispatch only, repository-owner guard, release environment, reviewer-gated publish job, exact `v0.2.0` source, pinned historical tool versions, explicit confirmation input, recovery-tag exclusion from normal release, immutable object checks, and absence of writes to `latest-v2`, `install`, `install.ps1`, or Worker deployment.
- [x] **Step 2: Run `bash scripts/cli-bridge-recovery-workflow-test.sh` and confirm it fails because the recovery workflow does not exist.**
- [x] **Step 3: Add the test to the existing `workflow-test` Make target.**
- [x] **Step 4: Re-run the focused test and confirm it still fails only on missing workflow assertions.**

### Task 2: Implement the protected recovery workflow

**Files:**
- Create: `.github/workflows/cli-bridge-recovery.yml`
- Modify: `.github/workflows/release.yml`
- Test: `scripts/cli-bridge-recovery-workflow-test.sh`

**Interfaces:**
- Build jobs upload `cli-bridge-raw-<target>` artifacts.
- A package job uses `scripts/cli-release.sh package` and `verify`, the committed retired key fixture, and committed v0.2.0 manifest/signature; it uploads one verified bridge bundle.
- A restore job downloads that bundle, enters environment `release`, uses `MPAKA_CLI_CLOUDFLARE_API_TOKEN` and `MPAKA_CLI_CLOUDFLARE_ACCOUNT_ID`, and writes only the v0.2.0 prefix and legacy `latest` pointer.

- [x] **Step 1: Run the new workflow contract test and verify RED.**
- [x] **Step 2: Add `!v0.2.0-recovery-*` after the `v*` include in normal release tag filters.**
- [x] **Step 3: Add manual-dispatch workflow with a literal confirmation input, exact tag/ref validation, actor ID guard, and a six-target build matrix pinned to Rust `1.99.1`, cross `0.2.5`, cargo-xwin `0.23.1`, Zig `0.16.0`, and cargo-zigbuild `0.24.0`.**
- [x] **Step 4: Package the artifacts with the committed v0.2.0 manifest/signature and verify the full bundle before publishing the verified bundle artifact.**
- [x] **Step 5: Add a protected restore job that verifies public or absent immutable objects, uploads only absent objects, byte-compares every public object, snapshots/rechecks `latest-v2`, and writes `latest = v0.2.0` last.**
- [x] **Step 6: Run the focused workflow contract test and require PASS.**
- [x] **Step 7: Exercise signature mismatch, same-size archive hash mismatch, conflicting existing object, changing `latest-v2`, and successful latest-last ordering through the recovery helper behavior tests.**

### Task 3: Document recovery operation and stop conditions

**Files:**
- Modify: `docs/release.md`
- Test: `scripts/cli-docs-test.sh`

**Interfaces:**
- The operator procedure uses the recovery tag and manual dispatch in GitHub Actions.
- Existing release-environment reviewer approval and secrets are required; the operator verifies reviewer protection before dispatch.

- [x] **Step 1: Add failing docs assertions for recovery tag, manual dispatch, exact source tag, protected release environment, reviewer approval, legacy pointer only, and preservation of `latest-v2` and current installers.**
- [x] **Step 2: Run `bash scripts/cli-docs-test.sh` and confirm RED.**
- [x] **Step 3: Document pre-dispatch checks, expected verified artifact evidence, failure behavior, post-publish public GET checks, and the restriction to create the next semver release only after recovery passes.**
- [x] **Step 4: Run docs and workflow contract tests and require PASS.**

### Task 4: Verify release tooling and prepare review

**Files:**
- All files above.

- [x] **Step 1: Run `make workflow-test release-test` and require PASS, including the loopback fixtures.**
- [x] **Step 2: Run `cargo fmt --all -- --check`, `cargo nextest run --locked`, and `cargo clippy --locked --all-targets -- -D warnings`.**
- [x] **Step 3: Run `git diff --check`, inspect the final diff for any mutation of active production pointers/installers, and commit the recovery workflow.**
- [x] **Step 4: Open a draft PR. Do not tag or dispatch the recovery workflow until the PR is merged and the `release` environment is confirmed to require reviewer approval.**
