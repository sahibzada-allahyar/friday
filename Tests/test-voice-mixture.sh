#!/bin/bash
# Optional, adversarial recognition test. Generates only temporary synthetic files.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/friday-voices.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
python3 -IBS Tests/voice-mixture.py "$scratch/samples"
swiftc -swift-version 5 -parse-as-library -module-cache-path "$scratch/modules" \
    Sources/Core.swift Sources/Voice.swift Tests/VoiceMixture.swift -o "$scratch/probe"
"$scratch/probe" "$scratch/samples"
