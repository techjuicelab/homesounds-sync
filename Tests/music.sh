#!/bin/bash
# Offline synthetic waveforms only. No tap, microphone or playback.
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'if [ -f "$temp/music" ]; then unlink "$temp/music"; fi; rmdir "$temp"' EXIT
swiftc -swift-version 5 -O -parse-as-library Sources/HomeSoundsSync/MusicAnalysis.swift Tests/music.swift -o "$temp/music"
"$temp/music"
