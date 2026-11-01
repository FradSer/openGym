#!/usr/bin/env bash
source "$(dirname "$0")/swift-env.sh"
swift test --cache-path "$ROOT/.cache/swiftpm" --config-path "$ROOT/.config/swiftpm" --security-path "$ROOT/.security/swiftpm" 2>&1 | tee "$ROOT/docs/swift-test.log"
