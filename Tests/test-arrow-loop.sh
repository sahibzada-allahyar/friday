#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/friday-arrow-loop.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -parse-as-library -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift Sources/ArrowLoop.swift Tests/ArrowLoopTests.swift -o "$scratch/check"
"$scratch/check"
