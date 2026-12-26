#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d)"
trap 'rm -rf "$temp"' EXIT
swiftc -D DEBUG -D STUDIO_TEST -parse-as-library Sources/HomeSoundsSync/*.swift Tests/StudioFixture.swift -o "$temp/preview"
"$temp/preview" "$@"
