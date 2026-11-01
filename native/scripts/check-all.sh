#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/swift-env.sh"
bash "$ROOT/scripts/test.sh"
bash "$ROOT/scripts/verify-native-models.sh" 2>&1 | tee "$ROOT/docs/native-model-verification.log"
swiftc -frontend -parse "$ROOT"/iOS/OpenGymNative/*.swift
printf '%s\n' "All iOS Swift source syntax parsed. This script does not perform an Apple SDK build or simulator test." | tee "$ROOT/docs/swiftui-parse.log"
