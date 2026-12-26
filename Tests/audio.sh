#!/bin/bash
# Hardware-free checks. No Music, system audio, server or installation needed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp Tests/audio.swift "$tmp/main.swift"
src=Sources/HomeSoundsSync
swiftc -O "$tmp/main.swift" "$src"/{FifoFeed,RingBuffer,ProcessTapCapture,Diagnostics,SyncEngine,OutputRenderer,CalibrationDSP,LiveTones,CalibrationPlayer,MusicProbe}.swift -o "$tmp/test"
(cd "$tmp" && ./test)
