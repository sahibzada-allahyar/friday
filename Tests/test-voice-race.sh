#!/bin/bash
# Replay generated files locally. Uses an installed Samantha voice, no microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-race.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
/usr/bin/say -v Samantha -r 178 -o "$scratch/repeat.aiff" "Left. [[slnc 410]] Right. [[slnc 410]] Right. [[slnc 410]] Down. [[slnc 410]] Down. [[slnc 410]] Stop. [[slnc 800]]"
/usr/bin/say -v Samantha -r 162 -o "$scratch/stop.aiff" "Stop. [[slnc 1100]]"
swiftc -swift-version 5 -O -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" \
  -target arm64-apple-macos26.0 -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceRace.swift -o "$scratch/race"
"$scratch/race" "$scratch/repeat.aiff" "$scratch/stop.aiff"
