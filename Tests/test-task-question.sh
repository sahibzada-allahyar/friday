#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-questions.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -D TAKEOFF_TESTING -swift-version 5 -parse-as-library -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
    Sources/Core.swift Sources/Access.swift Sources/Sight.swift Sources/Router.swift Sources/TaskQuestion.swift Sources/SnapshotReplay.swift \
    Sources/TakeoffPalette.swift Sources/Overlay.swift Tests/TaskQuestionTests.swift -o "$scratch/check"
"$scratch/check"
