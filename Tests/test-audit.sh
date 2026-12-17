#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-audit.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
sources=()
for file in Sources/*.swift; do
    if [[ $file != Sources/Application.swift ]]; then sources+=("$file"); fi
done
swiftc -swift-version 5 -parse-as-library -whole-module-optimization "${sources[@]}" Tests/TestAuditTests.swift -o "$scratch/check"
"$scratch/check"
