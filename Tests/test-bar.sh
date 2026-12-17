#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-bar.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 Sources/{TakeoffPalette,BarLayout,Bar,Core,Access}.swift Tests/BarTests.swift -o "$scratch/check"
"$scratch/check" "$@"
