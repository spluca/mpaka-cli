#!/usr/bin/env bash
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
base_url="${MPAKA_CLI_PUBLIC_BASE_URL:-https://cli.mpaka.dev}"
public_key="$root/tests/fixtures/retired-key/public.pem"

while (($#)); do
  case "$1" in
    --base-url) base_url="${2:-}"; shift 2 ;;
    --public-key) public_key="${2:-}"; shift 2 ;;
    *) echo "unexpected argument: $1" >&2; exit 2 ;;
  esac
done

[[ -r "$public_key" ]] || { echo "retired public key is unreadable: $public_key" >&2; exit 1; }
base_url="${base_url%/}"
case "$base_url" in
  https://*) curl_protocol=(--proto '=https' --proto-redir '=https') ;;
  http://127.0.0.1:*|http://localhost:*|http://\[::1\]:*)
    [[ "${MPAKA_CLI_ALLOW_LOOPBACK_HTTP:-0}" == 1 ]] || { echo 'loopback HTTP is allowed only for tests' >&2; exit 1; }
    curl_protocol=(--proto '=http' --proto-redir '=http')
    ;;
  *) echo 'base URL must use HTTPS' >&2; exit 1 ;;
esac

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
release_dir="$work/release"
mkdir -p "$release_dir"

fetch_public() {
  local url="$1" destination="$2"
  curl --silent --show-error --fail --max-time 60 --max-redirs 0 \
    "${curl_protocol[@]}" "$url" --output "$destination"
}

fetch_public "$base_url/latest" "$work/latest"
pointer="$(tr -d '\r\n' < "$work/latest")"
[[ "$pointer" == v0.2.0 ]] || { echo "expected frozen compatibility pointer v0.2.0, got $pointer" >&2; exit 1; }

assets=(
  manifest.json
  manifest.json.sig
  mpaka-x86_64-unknown-linux-musl.tar.gz
  mpaka-armv7-unknown-linux-musleabihf.tar.gz
  mpaka-aarch64-unknown-linux-musl.tar.gz
  mpaka-x86_64-pc-windows-msvc.zip
  mpaka-x86_64-apple-darwin.tar.gz
  mpaka-aarch64-apple-darwin.tar.gz
)
for asset in "${assets[@]}"; do
  fetch_public "$base_url/releases/v0.2.0/$asset" "$release_dir/$asset"
done

bash "$root/scripts/cli-release.sh" verify \
  --version v0.2.0 \
  --release-dir "$release_dir" \
  --public-key "$public_key"
printf 'CLI v0.2.0 compatibility bridge preflight passed\n'
