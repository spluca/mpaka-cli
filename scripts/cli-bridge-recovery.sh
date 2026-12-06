#!/usr/bin/env bash
set -Eeuo pipefail

CLI_BRIDGE_RECOVERY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

die() {
  printf 'cli-bridge-recovery.sh: %s\n' "$*" >&2
  return 1
}

verify_bundle() {
  local release_dir="$1"
  local expected_count
  [[ -d "$release_dir" ]] || die "release directory is missing: $release_dir"
  openssl dgst -sha256 -verify "$CLI_BRIDGE_RECOVERY_ROOT/tests/fixtures/retired-key/public.pem" \
    -signature "$release_dir/manifest.json.sig" "$release_dir/manifest.json" >/dev/null \
    || { die 'v0.2.0 manifest signature verification failed'; return 1; }
  cmp --silent "$CLI_BRIDGE_RECOVERY_ROOT/tests/fixtures/retired-key/manifest.json" "$release_dir/manifest.json" \
    || { die 'manifest differs from the frozen v0.2.0 fixture'; return 1; }
  cmp --silent "$CLI_BRIDGE_RECOVERY_ROOT/tests/fixtures/retired-key/manifest.json.sig" "$release_dir/manifest.json.sig" \
    || { die 'signature differs from the frozen v0.2.0 fixture'; return 1; }
  "$CLI_BRIDGE_RECOVERY_ROOT/scripts/cli-release.sh" verify --version v0.2.0 \
    --release-dir "$release_dir" --public-key "$CLI_BRIDGE_RECOVERY_ROOT/tests/fixtures/retired-key/public.pem" \
    || { die 'one or more v0.2.0 archives do not match the signed manifest'; return 1; }
  expected_count=8
  [[ "$(find "$release_dir" -mindepth 1 -maxdepth 1 -type f | wc -l | tr -d '[:space:]')" == "$expected_count" ]] \
    || { die 'verified bundle must contain exactly a manifest, signature, and six archives'; return 1; }
}

public_get() {
  local url="$1" output="$2"
  curl --silent --show-error --proto '=https' --proto-redir '=https' \
    --output "$output" --write-out '%{http_code}' "$url"
}

put_if_absent() {
  local key="$1" file="$2" content_type="$3" error_file="$4"
  aws s3api put-object --endpoint-url "$R2_ENDPOINT" --bucket mpaka-cli-releases \
    --key "$key" --body "$file" --content-type "$content_type" --if-none-match '*' \
    > "$RUNNER_TEMP/put-$(basename "$file").json" 2> "$error_file"
}

restore_bundle() {
  local release_dir="$1" active_file="$RUNNER_TEMP/latest-v2.before"
  local active_before active_after file name url public http error_file latest_file
  verify_bundle "$release_dir" || return 1
  test -n "${AWS_ACCESS_KEY_ID:-}" || { die 'R2 access key is not configured'; return 1; }
  test -n "${AWS_SECRET_ACCESS_KEY:-}" || { die 'R2 secret access key is not configured'; return 1; }
  test -n "${R2_ENDPOINT:-}" || { die 'R2 endpoint is not configured'; return 1; }
  mkdir -p "$RUNNER_TEMP"

  http="$(public_get "$CLI_PUBLIC_BASE_URL/latest-v2" "$active_file")"
  [[ "$http" == 200 ]] || { die "unexpected public GET status $http for latest-v2"; return 1; }
  active_before="$(tr -d '\r\n' < "$active_file")"
  [[ "$active_before" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { die 'latest-v2 has an invalid value'; return 1; }
  printf 'latest-v2 before recovery: %s\n' "$active_before"

  for file in "$release_dir"/*; do
    name="$(basename "$file")"
    url="$CLI_PUBLIC_BASE_URL/releases/v0.2.0/$name"
    public="$RUNNER_TEMP/public-$name"
    error_file="$RUNNER_TEMP/put-$name.err"
    http="$(public_get "$url" "$public")"
    case "$http" in
      200)
        cmp --silent "$file" "$public" || { die "existing immutable object differs: $name"; return 1; }
        ;;
      404)
        if ! put_if_absent "releases/v0.2.0/$name" "$file" application/octet-stream "$error_file"; then
          http="$(public_get "$url" "$public")"
          if [[ "$http" != 200 ]] || ! cmp --silent "$file" "$public"; then
            cat "$error_file" >&2
            die "conditional create failed or concurrent object differs: $name"
            return 1
          fi
        fi
        ;;
      *) die "unexpected public GET status $http for $name"; return 1 ;;
    esac
    http="$(public_get "$url" "$public")"
    [[ "$http" == 200 ]] || { die "public object did not return 200 after restore: $name"; return 1; }
    cmp --silent "$file" "$public" || { die "public object differs after restore: $name"; return 1; }
    sha256sum "$public"
  done

  http="$(public_get "$CLI_PUBLIC_BASE_URL/latest-v2" "$active_file")"
  [[ "$http" == 200 ]] || { die "unexpected public GET status $http for latest-v2 after object restore"; return 1; }
  active_after="$(tr -d '\r\n' < "$active_file")"
  [[ "$active_after" == "$active_before" ]] || { die "latest-v2 changed during recovery: $active_before -> $active_after"; return 1; }

  latest_file="$RUNNER_TEMP/latest-v0.2.0"
  printf 'v0.2.0\n' > "$latest_file"
  public="$RUNNER_TEMP/latest-current"
  http="$(public_get "$CLI_PUBLIC_BASE_URL/latest" "$public")"
  if [[ "$http" == 200 ]]; then
    [[ "$(tr -d '\r\n' < "$public")" == v0.2.0 ]] || { die 'legacy latest already points to a different version'; return 1; }
  elif [[ "$http" == 404 ]]; then
    error_file="$RUNNER_TEMP/put-latest.err"
    if ! put_if_absent latest "$latest_file" 'text/plain; charset=utf-8' "$error_file"; then
      http="$(public_get "$CLI_PUBLIC_BASE_URL/latest" "$public")"
      if [[ "$http" != 200 ]] || [[ "$(tr -d '\r\n' < "$public")" != v0.2.0 ]]; then
        cat "$error_file" >&2
        die 'legacy latest changed concurrently or has an unexpected value'
        return 1
      fi
    fi
  else
    die "unexpected public GET status $http for latest"
    return 1
  fi

  http="$(public_get "$CLI_PUBLIC_BASE_URL/latest" "$public")"
  [[ "$http" == 200 && "$(tr -d '\r\n' < "$public")" == v0.2.0 ]] || { die 'legacy latest verification failed'; return 1; }
  http="$(public_get "$CLI_PUBLIC_BASE_URL/latest-v2" "$active_file")"
  [[ "$http" == 200 ]] || { die "unexpected public GET status $http for latest-v2 after pointer write"; return 1; }
  active_after="$(tr -d '\r\n' < "$active_file")"
  [[ "$active_after" == "$active_before" ]] || { die "latest-v2 changed during recovery: $active_before -> $active_after"; return 1; }
  printf 'legacy_pointer=v0.2.0; latest-v2 unchanged=%s\n' "$active_after"
}

main() {
  local command="${1:-}" release_dir=''
  shift || true
  while (($#)); do
    case "$1" in
      --release-dir) release_dir="${2:-}"; shift 2 ;;
      --public-base-url) CLI_PUBLIC_BASE_URL="${2:-}"; shift 2 ;;
      --r2-endpoint) R2_ENDPOINT="${2:-}"; shift 2 ;;
      *) die "unknown argument: $1" ;;
    esac
  done
  [[ -n "$release_dir" ]] || die '--release-dir is required'
  case "$command" in
    verify) verify_bundle "$release_dir" ;;
    restore)
      [[ -n "${CLI_PUBLIC_BASE_URL:-}" ]] || die '--public-base-url is required'
      [[ -n "${R2_ENDPOINT:-}" ]] || die '--r2-endpoint is required'
      : "${RUNNER_TEMP:?RUNNER_TEMP is required}"
      restore_bundle "$release_dir"
      ;;
    *) die 'usage: cli-bridge-recovery.sh verify|restore --release-dir DIR [--public-base-url URL --r2-endpoint URL]' ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
