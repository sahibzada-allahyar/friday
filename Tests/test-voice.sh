#!/bin/bash
# Generate all speech locally. This test never opens a microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-speech.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
/usr/bin/say -v Samantha -r 168 -o "$scratch/sentence.aiff" "Open text edit and then type hello world. [[slnc 580]] Scroll down. [[slnc 510]] Click the blue button. [[slnc 700]] Stop. [[slnc 1100]]"
/usr/bin/say -v Samantha -r 180 -o "$scratch/directions.aiff" "Left. [[slnc 350]] Up. [[slnc 350]] Right. [[slnc 350]] Down. [[slnc 350]] Up. [[slnc 350]] Stop. [[slnc 800]]"
/usr/bin/say -v Samantha -r 162 -o "$scratch/stop.aiff" "Stop. [[slnc 1100]]"
swiftc -swift-version 5 -O -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" -target arm64-apple-macos26.0 -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
"$scratch/probe" "$scratch"
