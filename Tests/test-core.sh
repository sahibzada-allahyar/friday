#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" Sources/Core.swift Sources/Access.swift Sources/Revision.swift Tests/Policy.swift -o "$scratch/checks"
"$scratch/checks"
