#!/bin/bash
# Pure decision tests. No playback, microphone, network or user preferences.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp Tests/loop.swift "$tmp/main.swift"
swiftc -O -warnings-as-errors Sources/HomeSoundsSync/CalibrationLoop.swift "$tmp/main.swift" -o "$tmp/loop"
"$tmp/loop"
