#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
CCW_BUILD_MODE=preview bash "$root/scripts/build.sh"
"${CCW_OUTPUT_ROOT:-$root/dist/guard}/fuck-anthropic guard Preview.app/Contents/MacOS/CCWPreview" --self-test
python3 "$root/scripts/check_scope.py"
mkdir -p "$root/dist/XcodeTests"
xcrun clang "$root/scripts/test-audit-liveness.c" "$root/NetworkFilter/Sources/AuditToken.c" -lbsm -o "$root/dist/XcodeTests/audit-liveness-tests"
"$root/dist/XcodeTests/audit-liveness-tests"
