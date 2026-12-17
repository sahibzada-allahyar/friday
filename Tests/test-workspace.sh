#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-workspace.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
sources=()
for file in Sources/*.swift; do
    if [[ $file != Sources/Application.swift && $file != Sources/Session.swift ]]; then sources+=("$file"); fi
done
# A same-file extension exercises the private dispatch and accounting boundary.
{
    cat Sources/Session.swift
    printf '\n#sourceLocation(file: "Tests/WorkspaceTests.swift", line: 1)\n'
    cat Tests/WorkspaceTests.swift
} > "$scratch/Session.swift"
swiftc -swift-version 5 -parse-as-library -whole-module-optimization "${sources[@]}" "$scratch/Session.swift" Tests/DraftEditorTests.swift -o "$scratch/check"
"$scratch/check" "$@"
