#!/bin/bash
# Runs the unit tests. With only Command Line Tools installed, SwiftPM's default build
# system sometimes forgets the Swift Testing macro plugin for one of the test targets;
# passing the plugin path explicitly makes the build deterministic.
set -euo pipefail
cd "$(dirname "$0")/.."
TOOLCHAIN_BIN="$(dirname "$(xcrun --find swift)")"
PLUGIN_DIR="$TOOLCHAIN_BIN/../lib/swift/host/plugins/testing"
SERVER="$TOOLCHAIN_BIN/swift-plugin-server"
EXTRA=()
if [[ -d "$PLUGIN_DIR" && -x "$SERVER" ]]; then
  EXTRA=(-Xswiftc -external-plugin-path -Xswiftc "$PLUGIN_DIR#$SERVER")
fi
swift build --product gecit-engine
swift test "${EXTRA[@]}" "$@"
