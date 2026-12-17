#!/bin/bash
# Verify the fallback icon even on Macs that normally compile with Icon Composer.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/takeoff-brand.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
swift Tools/Icon.swift "$work/Takeoff.icns"
iconutil -c iconset "$work/Takeoff.icns"
swiftc -swift-version 5 Sources/{TakeoffPalette,BarLayout,Bar,Core,Access}.swift Tests/BrandTests.swift -o "$work/check"
"$work/check" "$work" "$@"
