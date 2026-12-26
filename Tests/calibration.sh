#!/bin/bash
# Synthetic calibration only. No microphone, sound output or services.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp Tests/calibration.swift "$tmp/main.swift"
swiftc -O Sources/HomeSoundsSync/CalibrationDSP.swift "$tmp/main.swift" -o "$tmp/test"
"$tmp/test"
