#!/bin/bash
# Use supervised modes only on an unlocked, idle Mac with preexisting grants.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 ]] || { echo 'Choose --offline, --build-only, --supervised or --supervised-read-only.' >&2; exit 2; }
case "$1" in
    --offline|--build-only|--supervised|--supervised-read-only) ;;
    *) echo 'Unknown mode.' >&2; exit 2 ;;
esac
umask 077
out="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-selection.XXXXXXXX")"
out="$(cd "$out" && pwd -P)"
trap 'rm -rf "$out"' EXIT
opts=(-swift-version 5 -module-cache-path "$out/modules" -parse-as-library -whole-module-optimization)
src=(Sources/{TakeoffPalette,Access,AppNavigation,Bar,BarLayout,Core,DisplayNavigation,Draft,Drive,KeyStroke,Overlay,Sight,TextSelection}.swift)
if [[ $1 == --offline ]]; then
    swiftc "${opts[@]}" "${src[@]}" Tests/SelectionTests.swift -o "$out/check"
    "$out/check"
    exit 0
fi
opts+=(-import-objc-header Tests/SelectionIdle.h)
swiftc "${opts[@]}" -DEDITOR Tests/SelectionBenchmark.swift -o "$out/Editor"
swiftc "${opts[@]}" "${src[@]}" Tests/SelectionBenchmark.swift -o "$out/Control"
shasum -a 256 "$out/Editor" "$out/Control"
if [[ $1 != --build-only ]]; then "$out/Control" "$1"; fi
