#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-stream.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -parse-as-library -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift Sources/Router.swift Sources/Strokes.swift Tests/StreamTests.swift -o "$scratch/check"
"$scratch/check"
