#!/bin/bash
# Uses the Mac's native codecs on disposable frames and generated audio only.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/friday-trim.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library \
  -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
  Sources/Core.swift Sources/MovieTrim.swift Sources/TrimCommand.swift Tests/MovieTrimTests.swift -o "$scratch/check"
"$scratch/check"
