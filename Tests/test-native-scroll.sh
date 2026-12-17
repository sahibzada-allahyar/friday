#!/bin/bash
# Run only while supervising an unlocked, idle Mac with existing input access.
set -euo pipefail
if [[ $# -ne 1 || ( "$1" != --supervised && "$1" != --build-only ) ]]; then
    echo 'Choose --build-only or explicitly opt into desktop activity with --supervised.' >&2
    exit 2
fi
cd "$(dirname "$0")/.."
out="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-scroll.XXXXXXXX")"
trap 'rm -rf "$out"' EXIT
flags=(-swift-version 5 -parse-as-library -whole-module-optimization -module-cache-path "$out/modules")
test=Tests/NativeScroll.swift
swiftc "${flags[@]}" -DSCROLL_RECEIVER "$test" -o "$out/Receiver"
swiftc "${flags[@]}" Sources/{TakeoffPalette,Access,AppNavigation,Bar,BarLayout,Core,DisplayNavigation,Draft,Drive,KeyStroke,Overlay,Sight}.swift "$test" -o "$out/Probe"
if [[ "$1" == --build-only ]]; then echo 'Compiled both scroll test processes.'; exit 0; fi
cd "$out"
for ((i=0; i<8; i++)); do
    idle=$(/usr/sbin/ioreg -c IOHIDSystem | /usr/bin/awk '/HIDIdleTime/ && !seen {print int($NF/1000000000); seen=1}')
    if [[ ! "$idle" =~ ^[0-9]+$ ]]; then echo 'Cannot check idle state.' >&2; exit 2; fi
    if ((idle >= 20)); then ./Probe --supervised; exit; fi
    sleep 4
done
echo 'Desktop still in use. Skipping live test.' >&2
exit 2
