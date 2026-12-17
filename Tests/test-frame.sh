#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-frames.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -O -swift-version 5 -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift Sources/Access.swift Sources/Sight.swift Sources/SelectionRoute.swift Tests/FrameTests.swift -o "$scratch/check"
"$scratch/check" "$@"
