#!/usr/bin/env bash
# Source this script; set SWIFT_BIN only when using a non-default Swift toolchain.
set -euo pipefail
ROOT="$(CDPATH= cd -- "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ -n "${SWIFT_BIN:-}" ]]; then
    export PATH="$SWIFT_BIN:$PATH"
fi
export CLANG_MODULE_CACHE_PATH="$ROOT/.cache/clang"
export XDG_CACHE_HOME="$ROOT/.cache"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$ROOT/.cache/swiftpm" "$ROOT/.config/swiftpm" "$ROOT/.security/swiftpm"
cd "$ROOT"
