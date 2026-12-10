#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
version="2.7.0"
expected_sha256="09fed60cca507d2dc542c86c22e525598af5483954a5c66366ce039647ec88e9"
url="https://github.com/sparkle-project/Sparkle/releases/download/${version}/Sparkle-${version}.tar.xz"
vendor="${CCW_SPARKLE_CACHE:-$root/dist/vendor}"
archive="$vendor/Sparkle-${version}.tar.xz"
dest="$vendor/Sparkle-${version}"
stamp="$dest/.verified-${expected_sha256}"

mkdir -p "$vendor"

if [[ -f "$stamp" && -d "$dest/Sparkle.framework" && -x "$dest/bin/sign_update" ]]; then
  echo "$dest"
  exit 0
fi

verify_sha256() {
  local file="$1"
  [[ -f "$file" ]] || return 1
  local actual
  actual="$(shasum -a 256 "$file" | awk '{print $1}')"
  [[ "$actual" == "$expected_sha256" ]]
}

tmp=""
dest_tmp=""
cleanup() {
  if [[ -n "$tmp" ]]; then rm -f "$tmp"; fi
  if [[ -n "$dest_tmp" ]]; then rm -rf "$dest_tmp"; fi
}
trap cleanup EXIT

if ! verify_sha256 "$archive"; then
  tmp="${archive}.tmp.$$"
  curl --proto '=https' --tlsv1.2 --retry 3 --retry-delay 2 --connect-timeout 30 -fsSL "$url" -o "$tmp"
  verify_sha256 "$tmp" || { echo "Sparkle archive SHA-256 mismatch" >&2; exit 1; }
  mv -f "$tmp" "$archive"
  tmp=""
fi

dest_tmp="${dest}.extract.$$"
rm -rf "$dest_tmp"
mkdir -p "$dest_tmp"
tar -xJf "$archive" -C "$dest_tmp"
[[ -d "$dest_tmp/Sparkle.framework" && -x "$dest_tmp/bin/sign_update" ]] || { echo "Sparkle archive missing expected artifacts" >&2; exit 1; }
: > "$dest_tmp/.verified-${expected_sha256}"
rm -rf "$dest"
mv "$dest_tmp" "$dest"
dest_tmp=""
echo "$dest"
