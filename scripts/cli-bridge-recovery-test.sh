#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/cli-bridge-recovery.sh
source "$root/scripts/cli-bridge-recovery.sh"

temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
RUNNER_TEMP="$temp"
CLI_PUBLIC_BASE_URL='https://cli.test.invalid'
R2_ENDPOINT='https://r2.test.invalid'
export RUNNER_TEMP CLI_PUBLIC_BASE_URL R2_ENDPOINT
AWS_ACCESS_KEY_ID='test'
AWS_SECRET_ACCESS_KEY='test'
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY

declare -A objects=()
scenario=''
active_reads=0
versioned_puts=0
latest_puts=0
versioned_at_latest=0
printf '0\n' > "$RUNNER_TEMP/active-read-count"
: > "$RUNNER_TEMP/external-calls"

curl() {
  local output='' url='' arg status_code=404 content='' source_file=''
  while (($#)); do
    arg="$1"
    case "$arg" in
      --output) output="$2"; shift 2 ;;
      --write-out) shift 2 ;;
      https://*) url="$arg"; shift ;;
      *) shift ;;
    esac
  done
  printf 'curl\n' >> "$RUNNER_TEMP/external-calls"
  case "$url" in
    */latest-v2)
      active_reads="$(( $(cat "$RUNNER_TEMP/active-read-count") + 1 ))"
      printf '%s\n' "$active_reads" > "$RUNNER_TEMP/active-read-count"
      content=v0.5.3
      if [[ "$scenario" == active-pointer-changes && "$active_reads" -ge 2 ]]; then content=v0.5.4; fi
      status_code=200
      ;;
    */latest)
      if [[ -n "${objects[latest]:-}" ]]; then content="$(cat "${objects[latest]}")"; status_code=200; fi
      ;;
    */releases/v0.2.0/*)
      local name="${url##*/}" key="releases/v0.2.0/${url##*/}"
      if [[ "$scenario" == conflict && "$versioned_puts" == 0 ]]; then
        content='conflicting public bytes'
        status_code=200
      elif [[ -n "${objects[$key]:-}" ]]; then
        source_file="${objects[$key]}"
        status_code=200
      fi
      ;;
    *) printf 'unexpected test URL: %s\n' "$url" >&2; return 2 ;;
  esac
  if [[ -n "$output" ]]; then
    if [[ -n "$source_file" ]]; then cp "$source_file" "$output"; else printf '%s' "$content" > "$output"; fi
  elif [[ -n "$source_file" ]]; then
    cat "$source_file"
  else
    printf '%s' "$content"
  fi
  printf '%s' "$status_code"
}

aws() {
  local key='' body='' arg
  while (($#)); do
    arg="$1"
    case "$arg" in
      --key) key="$2"; shift 2 ;;
      --body) body="$2"; shift 2 ;;
      *) shift ;;
    esac
  done
  printf 'aws\n' >> "$RUNNER_TEMP/external-calls"
  [[ -n "$key" && -s "$body" ]]
  objects["$key"]="$body"
  if [[ "$key" == latest ]]; then
    latest_puts=$((latest_puts + 1))
    versioned_at_latest="$versioned_puts"
  else
    versioned_puts=$((versioned_puts + 1))
  fi
}

assert_fails_with() {
  local expected="$1"
  shift
  if "$@" > "$temp/failure-output" 2>&1; then
    printf 'expected failure containing %s: %s\n' "$expected" "$*" >&2
    exit 1
  fi
  grep -Fq -- "$expected" "$temp/failure-output"
}

make_test_bundle() {
  local dir="$1" name size
  mkdir -p "$dir"
  cp "$root/tests/fixtures/retired-key/manifest.json" "$dir/manifest.json"
  cp "$root/tests/fixtures/retired-key/manifest.json.sig" "$dir/manifest.json.sig"
  while IFS=$'\t' read -r name size; do head -c "$size" /dev/zero > "$dir/$name"; done \
    < <(jq -r '.artifacts[] | [.filename, (.size | tostring)] | @tsv' "$dir/manifest.json")
}

invalid_signature="$temp/invalid-signature"
make_test_bundle "$invalid_signature"
printf ' ' >> "$invalid_signature/manifest.json"
assert_fails_with 'manifest signature verification failed' verify_bundle "$invalid_signature"
test ! -s "$RUNNER_TEMP/external-calls"

invalid_hash="$temp/invalid-hash"
make_test_bundle "$invalid_hash"
assert_fails_with 'SHA-256 mismatch' verify_bundle "$invalid_hash"
test ! -s "$RUNNER_TEMP/external-calls"

test_bundle="$temp/test-bundle"
mkdir -p "$test_bundle"
# Storage policy tests stub only the verifier after real signature and hash rejection checks above.
for name in \
  manifest.json manifest.json.sig \
  mpaka-aarch64-apple-darwin.tar.gz \
  mpaka-aarch64-unknown-linux-musl.tar.gz \
  mpaka-armv7-unknown-linux-musleabihf.tar.gz \
  mpaka-x86_64-apple-darwin.tar.gz \
  mpaka-x86_64-pc-windows-msvc.zip \
  mpaka-x86_64-unknown-linux-musl.tar.gz; do
  printf '%s\n' "$name" > "$test_bundle/$name"
done
verify_bundle() { :; }

scenario=conflict
assert_fails_with 'existing immutable object differs' restore_bundle "$test_bundle"
test "$latest_puts" -eq 0
test "$versioned_puts" -eq 0

objects=()
scenario=active-pointer-changes
active_reads=0
versioned_puts=0
latest_puts=0
printf '0\n' > "$RUNNER_TEMP/active-read-count"
assert_fails_with 'latest-v2 changed during recovery' restore_bundle "$test_bundle"
test "$latest_puts" -eq 0
test "$versioned_puts" -eq 8

objects=()
scenario=success
active_reads=0
versioned_puts=0
latest_puts=0
versioned_at_latest=0
printf '0\n' > "$RUNNER_TEMP/active-read-count"
restore_bundle "$test_bundle" >/dev/null
test "$latest_puts" -eq 1
test "$versioned_puts" -eq 8
test "$versioned_at_latest" -eq 8
printf 'cli bridge recovery behavior tests passed\n'
