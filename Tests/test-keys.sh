#!/bin/bash
# Translation only. Never select an input source or post an event.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/takeoff-keys.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -O -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift Sources/KeyStroke.swift Tests/Keys.swift -o "$scratch/keys"
"$scratch/keys"
