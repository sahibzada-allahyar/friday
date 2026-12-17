#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-drawing.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 \
    -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift Sources/Vector.swift Sources/VectorRender.swift Sources/Drawing.swift \
    Tests/DrawingTests.swift -o "$scratch/check"
"$scratch/check" "$scratch"
