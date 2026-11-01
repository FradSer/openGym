#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/swift-env.sh"
swift build --cache-path "$ROOT/.cache/swiftpm" --config-path "$ROOT/.config/swiftpm" --security-path "$ROOT/.security/swiftpm"
BIN="$(swift build --show-bin-path --cache-path "$ROOT/.cache/swiftpm" --config-path "$ROOT/.config/swiftpm" --security-path "$ROOT/.security/swiftpm")"
OUTPUT="$ROOT/.build/native-verification"
mkdir -p "$OUTPUT"
swiftc -I "$BIN" -L "$BIN" -lOpenGymCore     "$ROOT/iOS/OpenGymNative/NativeLocalization.swift" "$ROOT/iOS/OpenGymNative/ExerciseCatalogue.swift"     "$ROOT/scripts/Verification/VerifyCatalogue.swift" -o "$OUTPUT/catalogue"
"$OUTPUT/catalogue"
swiftc -I "$BIN" -L "$BIN" -lOpenGymCore     "$ROOT/iOS/OpenGymNative/NativeLocalization.swift" "$ROOT/iOS/OpenGymNative/ExerciseCatalogue.swift"     "$ROOT/iOS/OpenGymNative/PlanTransfer.swift"     "$ROOT/scripts/Verification/VerifyPlanTransfer.swift" -o "$OUTPUT/plan-transfer"
"$OUTPUT/plan-transfer"

swiftc -I "$BIN" -L "$BIN" -lOpenGymCore "$ROOT/iOS/OpenGymNative/HomeSchedule.swift" "$ROOT/scripts/Verification/VerifyHomeSchedule.swift" -o "$OUTPUT/home-schedule"
"$OUTPUT/home-schedule"

swiftc -I "$BIN" -L "$BIN" -lOpenGymCore "$ROOT/iOS/OpenGymNative/HomeVisualData.swift" "$ROOT/scripts/Verification/VerifyHomeVisual.swift" -o "$OUTPUT/home-visual"
"$OUTPUT/home-visual"

swiftc -I "$BIN" -L "$BIN" -lOpenGymCore "$ROOT/iOS/OpenGymNative/HomeVisualData.swift" "$ROOT/iOS/OpenGymNative/NativeReportData.swift" "$ROOT/scripts/Verification/VerifyNativeReport.swift" -o "$OUTPUT/report-data"
"$OUTPUT/report-data"

node "$ROOT/scripts/localization-check.mjs"
