#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -parse-as-library -O Sources/HomeSoundsSync/{OwnToneClient,AirPlayManager}.swift \
    Tests/airplay.swift -o "$scratch/airplay"
"$scratch/airplay"
