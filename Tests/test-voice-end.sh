#!/bin/bash
# Reproduce a file ending near a pending short-speech boundary. No live audio I/O.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/takeoff-eof.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
/usr/bin/say -v Samantha -r 180 -o "$scratch/source.aiff" \
    'Left. [[slnc 350]] Up. [[slnc 350]] Right. [[slnc 350]] Down. [[slnc 350]] Up. [[slnc 350]] Stop. [[slnc 800]]'
ffmpeg -nostdin -loglevel error -i "$scratch/source.aiff" -t 1.56 -c:a pcm_s16be "$scratch/nearend.aiff"
python3 -c 'import json; print(json.dumps([dict(name="nearend",expected=["left","up"])]*4))' >"$scratch/cases.json"
swiftc -swift-version 5 -O -parse-as-library -target arm64-apple-macos26.0 \
    -module-cache-path "${TMPDIR:-/tmp}/takeoff-modules-$UID" Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
"$scratch/probe" "$scratch" "$scratch/cases.json" > "$scratch/results.json" || result=$?
python3 - "$scratch/results.json" <<'PY'
import json,sys
with open(sys.argv[1]) as data:
    report = json.load(data)
late = sum(t["lateCallbacks"] for t in report["trials"])
print("End of file", report["matchedCommands"], "of 8 commands matched,", late, "late callbacks")
if late or not report["passed"] or report["matchedCommands"] != 8:
    sys.exit(1)
PY
exit "${result:-0}"
