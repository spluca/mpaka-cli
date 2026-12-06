# CLI v0.2.0 Compatibility Bridge Recovery Design

## Intent

Restore the frozen mPaka CLI v0.2.0 compatibility bridge so the signed CLI
release pipeline can validate new releases again. The legacy `/latest` pointer
and all seven public objects under `/releases/v0.2.0/` currently return 404.
The signed manifest and signature remain in the CLI source tree, but the six
original archives and their expired GitHub Actions artifact are unavailable.
The prior v0.2.0 publisher workflow is unsafe to replay because it also moves
`latest-v2` back to v0.2.0 and replaces the current installers.

## Goals

- Rebuild the six v0.2.0 release archives from the exact historical `v0.2.0`
  source tag using the tool versions recorded in the original successful build.
- Verify the existing retired-key signature, manifest identity, archive names,
  sizes, and SHA-256 values before making any public write.
- Use a manually dispatched workflow and the protected `release` environment
  for the R2 recovery step.
- Restore only absent or byte-identical immutable objects under
  `releases/v0.2.0/`, then set the legacy `latest` pointer to `v0.2.0` last.
- Preserve the active `latest-v2` pointer, current `install` and `install.ps1`
  objects, and current Worker deployment.
- Keep beta invitations closed and the admission decision at NO-GO until the
  new CLI release and remaining acceptance gates pass.

## Non-goals

- Do not issue a new signature or change any bytes in the signed v0.2.0
  manifest.
- Do not re-run the old publisher workflow or alter its historical run record.
- Do not publish a new CLI version as part of bridge recovery.
- Do not change API production, tenant state, beta admission, installers,
  `latest-v2`, or the distribution Worker route.

## Constraints and evidence

- Public checks at `2026-12-06T22:14:55Z`: `/latest` and all seven bridge
  objects returned 404; `/latest-v2` returned 200.
- The committed v0.2.0 manifest SHA-256 is
  `761d42ee104a741c7897b0cea0f57856e5b9a495101a82a6450d15fdd1dd9e9a`; its
  detached signature SHA-256 is
  `f99dbe802c8841fce38d5ade36905c2091a6e612b7ed102afb48b4705fb04ae2`; local
  verification against the retained retired public key passed.
- The original successful preparation run `41283304577` has no retained
  Actions artifacts. GitHub rejects re-running it because it is over one month
  old.
- Historical build logs record Rust `1.99.1`, `cross 0.2.5`,
  `cargo-xwin 0.23.1`, Zig `0.16.0`, and `cargo-zigbuild 0.24.0`.
- The recovery workflow must fail before credentials are exposed if any
  rebuilt archive differs from the signed manifest.
- The special manual-dispatch tag must be excluded from the normal semver
  release workflow so it cannot start an unrelated product release.

## Approaches considered

1. **Restore from the original prepared bundle.** This is the least risky
   option, but the exact bundle has expired from Actions and is not present in
   the local workspace. It remains viable if an operator supplies an approved
   backup.
2. **Build a protected recovery workflow.** This reconstructs the six files
   from the fixed source tag, verifies them against the already signed
   manifest, and publishes only the bridge prefix plus the legacy pointer.
   It costs a new auditable workflow and fails closed on any mismatch. This is
   the selected approach because the bundle is unavailable.
3. **Relax or remove the normal release preflight.** This would let new
   releases proceed while permanently breaking v0.1.0 upgrade behavior and is
   rejected.

## Proposed design

Add a recovery workflow in `spluca/mpaka-cli` with no automatic trigger. An
authorized operator manually dispatches it from a dedicated recovery tag on
the merged commit. The recovery tag uses a distinct `v0.2.0-recovery-*` pattern
accepted by the existing release environment and explicitly excluded from the
normal semver release workflow. The R2 write job is gated by a required
reviewer approval in that protected `release` environment. Do not dispatch the
recovery until that approval rule is verified in GitHub settings; if the
environment has no required reviewer, an administrator must configure it
before use. The workflow restricts the actor to repository owner ID `70755911`.

The build job checks out the recovery workflow source and separately checks
out the immutable `v0.2.0` source tag. It builds all six historical targets
with the recorded tool versions, packages them deterministically, attaches the
committed v0.2.0 manifest and signature, and verifies the whole bundle with
`scripts/cli-release.sh verify`. This job has no Cloudflare credentials.

Only after that succeeds does a second job enter the protected `release`
environment and waits for reviewer approval before accessing Cloudflare
credentials. It snapshots and records the current `latest-v2`, verifies each
public bridge path, and uploads an object only when it is absent. If an object
already exists, its bytes must match exactly or the workflow stops. It then
downloads every public bridge object and compares it byte-for-byte with the
verified bundle. The final write is `latest = v0.2.0`; the workflow never
writes `latest-v2`, `install`, `install.ps1`, or Worker configuration. It
rechecks that `latest-v2` still equals the initial snapshot.

## Acceptance

- Workflow contract tests prove the recovery trigger is manual, the exact
  source tag and tool versions are pinned, the restore job uses the protected
  release environment, and normal release jobs ignore recovery tags.
- Local/unit fixtures prove a hash mismatch, signature mismatch, unexpected
  pre-existing object, and changed `latest-v2` all stop before the legacy
  pointer write.
- The recovery workflow passes all six builds and exact signed-manifest
  verification before it exposes any Cloudflare credentials.
- After the protected restore job succeeds, anonymous GET verifies the signed
  manifest, signature, six archives, `/latest = v0.2.0`, and the unchanged
  `/latest-v2` value; current installer hashes remain unchanged.
- Then `v0.5.4` can be prepared through the ordinary release workflow. The
  private-beta acceptance report remains NO-GO until the signed CLI artifact
  and every other required gate are validated.
