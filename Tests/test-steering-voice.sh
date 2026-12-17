#!/bin/bash
# Deliberately retain difficult and negative examples in both modes.
# Uses only installed speech engines and generated sound files. No audio I/O.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/friday-steering-voice.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
python3 -IBS - "$scratch" <<'PY'
import json
from pathlib import Path
import subprocess
import sys

folder = Path(sys.argv[1])
cases = [
    ("Steer for three moves toward the yellow marker", "3 toward the yellow marker"),
    ("Steer up to four moves towards the green circle", "4 towards the green circle"),
    ("Steer for one move toward the left edge", "1 toward the left edge"),
    ("Steer for up to seven moves toward the exit", "7 toward the exit"),
    ("Please steer for two moves toward the top corner", "2 toward the top corner"),
    ("Don't steer for two moves toward the top corner", ""),
    ("Steer for twenty moves toward the yellow marker", ""),
    ("Take over for three moves toward the top corner", "3 toward the top corner"),
    ("Do not take over for three moves toward the top corner", ""),
    ("Stop", "stop"),
]
plan = []
for n, (phrase, expected) in enumerate(cases):
    for rapid in (False, True):
        name = ("directions-" if rapid else "regular-") + str(n)
        subprocess.run(["/usr/bin/say", "-v", "Samantha", "-r", "173", "-o",
                        str(folder / (name + ".aiff")), phrase + " [[slnc 1250]]"], check=True)
        plan.append(dict(name=name, expected=[expected], rapid=rapid, steering=True))
(folder / "cases.json").write_text(json.dumps(plan))
PY
swiftc -swift-version 5 -O -target arm64-apple-macos26.0 -module-cache-path "$scratch/modules" \
    -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
"$scratch/probe" "$scratch" "$scratch/cases.json"
