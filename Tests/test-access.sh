#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-access.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 Sources/Core.swift Sources/Access.swift Sources/PermissionState.swift Tests/DesktopAccessTests.swift -o "$scratch/access"
"$scratch/access"
swiftc -swift-version 5 Sources/{Core,Access,ControllerLaunch}.swift Tests/ControllerLaunchTests.swift -o "$scratch/launch"
"$scratch/launch" "$scratch"
