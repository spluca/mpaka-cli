#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
recovery="$root/.github/workflows/cli-bridge-recovery.yml"
helper="$root/scripts/cli-bridge-recovery.sh"
release="$root/.github/workflows/release.yml"
test -s "$recovery"
test -x "$helper"
grep -Fq 'workflow_dispatch:' "$recovery"
grep -Fq 'I understand this restores only the v0.2.0 compatibility bridge' "$recovery"
grep -Fq "github.actor_id == '70755911'" "$recovery"
grep -Fq "startsWith(github.ref_name, 'v0.2.0-recovery-')" "$recovery"
grep -Fq "environment: release" "$recovery"
grep -Fq "ref: v0.2.0" "$recovery"
grep -Fq 'EXPECTED_SOURCE_COMMIT: cc2e664fd026305565b7a9f64be5615ad22c31d9' "$recovery"
grep -Fq 'cross 0.2.5' "$recovery"
grep -Fq 'cargo-xwin 0.23.1' "$recovery"
grep -Fq 'cargo-zigbuild 0.24.0' "$recovery"
grep -Fq 'Zig 0.16.0' "$recovery"
grep -Fq 'Rust 1.99.1' "$recovery"
grep -Fq 'CARGO_HOME/bin' "$recovery"
grep -Fq 'GITHUB_PATH' "$recovery"
grep -Fq 'scripts/cli-bridge-recovery.sh restore' "$recovery"
grep -Fq 'latest-v2' "$helper"
grep -Fq 'legacy_pointer=v0.2.0' "$helper"
grep -Fq 'MPAKA_CLI_R2_ACCESS_KEY_ID' "$recovery"
grep -Fq 'MPAKA_CLI_R2_SECRET_ACCESS_KEY' "$recovery"
grep -Fq 'environment: release' "$recovery"
grep -Fq 'Verify the bundle and restore the legacy bridge' "$recovery"
grep -Fq 'needs: verify-bundle' "$recovery"
restore_step_line="$(grep -nF 'Verify the bundle and restore the legacy bridge' "$recovery" | cut -d: -f1)"
access_key_line="$(grep -nF "AWS_ACCESS_KEY_ID: \${{ secrets.MPAKA_CLI_R2_ACCESS_KEY_ID }}" "$recovery" | cut -d: -f1)"
secret_key_line="$(grep -nF "AWS_SECRET_ACCESS_KEY: \${{ secrets.MPAKA_CLI_R2_SECRET_ACCESS_KEY }}" "$recovery" | cut -d: -f1)"
test "$access_key_line" -gt "$restore_step_line"
test "$secret_key_line" -gt "$restore_step_line"
pre_restore="$(sed -n "1,$((restore_step_line - 1))p" "$recovery")"
if grep -Fq 'secrets.MPAKA_CLI_R2_' <<<"$pre_restore"; then
  printf 'R2 credentials are exposed before the verified restore step\n' >&2
  exit 1
fi
grep -Fq 'manifest.json.sig' "$recovery"
grep -Fq -- "--if-none-match '*'" "$helper"
grep -Fq "has(\"IfNoneMatch\")" "$recovery"
grep -Fq 'sha256sum' "$helper"
if grep -Eq -- '--key ([^ ]*/)?(latest-v2|install\.ps1?|worker)( |$)' "$recovery" "$helper"; then
  printf 'recovery workflow writes a protected active object\n' >&2
  exit 1
fi
grep -Fq -- "- '!v0.2.0-recovery-*'" "$release"

unpinned="$(grep -E '^[[:space:]]+(-[[:space:]]+)?uses:' "$recovery" | grep -Ev 'uses:[[:space:]]+[^[:space:]]+@[0-9a-f]{40}([[:space:]]+#[[:space:]].+)?$' || true)"
if [[ -n "$unpinned" ]]; then
  printf 'every third-party Action must be pinned to a commit SHA:\n%s\n' "$unpinned" >&2
  exit 1
fi
printf 'cli bridge recovery workflow static checks passed\n'
