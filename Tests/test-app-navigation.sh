#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-navigation.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -module-cache-path "$scratch/modules" \
    Sources/Core.swift Sources/AppNavigation.swift Tests/AppNavigationTests.swift -o "$scratch/navigation"
"$scratch/navigation" "$scratch"
