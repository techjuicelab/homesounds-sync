#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cp Tests/probe.swift "$tmp/main.swift"
swiftc -O "$tmp/main.swift" Sources/HomeSoundsSync/MusicProbe.swift -o "$tmp/probe"
"$tmp/probe"
