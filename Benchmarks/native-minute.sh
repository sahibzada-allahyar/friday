#!/bin/bash
# Foreground component and app trials. Build-only never starts a process under test.
set -euo pipefail
case "${1:-}:$#" in
    --build-only:1|--supervised:2|--supervised-app:2|--supervised-app:3|--supervised-view:2|--supervised-view:3) ;;
    *) echo "Use --build-only, --supervised balanced|fast, --supervised-app balanced|fast or --supervised-view MODE [testing bundle] (see Grid.md)" >&2; exit 2 ;;
esac
if [[ "$1" == --supervised-view ]]; then
    command -v python3 >/dev/null || exit 2
elif [[ "$1" != --build-only && "${2:-}" != balanced && "${2:-}" != fast ]]; then exit 2; fi
root="$(cd "$(dirname "$0")/.." && pwd -P)"
if [[ "$1" == --supervised-app || "$1" == --supervised-view ]]; then
    app="${3:-$root/build-tests/Takeoff.app}"
    app="$(cd "$app" && pwd -P)"
    /usr/bin/codesign --verify --strict "$app"
    if [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" != org.takeoff.desktop.tests ]]; then
        echo 'Use an isolated --testing build.' >&2
        exit 2
    fi
    set -- "$1" "$2" "$app"
fi
cd "$root"
out="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-native.XXXXXXXX")"
trap 'rm -rf "$out"' EXIT
flags=(-swift-version 5 -O -whole-module-optimization -module-cache-path "$out/modules")
if [[ "$1" != --supervised-view ]]; then
    swiftc "${flags[@]}" -parse-as-library -D NATIVE_RECEIVER Benchmarks/NativeMinute.swift -o "$out/NativeReceiver"
fi
if [[ "$1" == --build-only || "$1" == --supervised-view ]]; then
    # Swift requires a multi-file entry point with top-level statements to be named main.swift.
    cp Benchmarks/Grid.swift "$out/main.swift"
    swiftc "${flags[@]}" -D CUSTOM_RECEIVER Benchmarks/{NativeMinute,CustomView}.swift "$out/main.swift" -o "$out/CustomReceiver"
fi
swiftc "${flags[@]}" -parse-as-library Sources/{TakeoffPalette,Access,AppNavigation,Core,DisplayNavigation,Draft,Drive,KeyStroke,Overlay,PermissionState,Sight}.swift \
    Benchmarks/NativeMinute.swift -o "$out/NativeHost"
if [[ "$1" == --build-only ]]; then echo 'Built benchmark host and both receivers.'; exit; fi
cd "$out"
./NativeHost "$@"
if [[ "$1" == --supervised-view ]]; then python3 -B "$root/Benchmarks/score_custom.py"; fi
