#!/bin/bash
# Feed synthetic callbacks to the real speech decision code without starting a recognizer.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-decisions.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT

# Same-file extensions can access private state. Keep the app's interface unchanged.
{
    cat Sources/Voice.swift
    printf '\n#sourceLocation(file: "Tests/VoiceDecisions.swift", line: 1)\n'
    cat Tests/VoiceDecisions.swift
} > "$scratch/Voice.swift"
swiftc -swift-version 5 -parse-as-library -target arm64-apple-macos26.0 \
    -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift "$scratch/Voice.swift" -o "$scratch/decisions"
"$scratch/decisions"
