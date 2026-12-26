#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp Tests/ringtest.swift "$tmp/main.swift"
swiftc -O "$tmp/main.swift" Sources/HomeSoundsSync/RingBuffer.swift -o "$tmp/ring"
"$tmp/ring"
for check in audio calibration loop music probe airplay studio packaging; do bash "Tests/$check.sh"; done
