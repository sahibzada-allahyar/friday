#!/bin/bash
# Local builds only. Apple Development signing requires an explicit request.
set -euo pipefail
unset CDPATH
cd -P -- "$(dirname "$0")"
fail() { echo "$*" >&2; exit 1; }
source Tools/OutputDirectory.sh
name="FRIDAY"
bundle="FRIDAY.app"
identifier=org.takeoff.desktop.friday
default=build
flags=(-swift-version 5 -target arm64-apple-macos26.0 -O -whole-module-optimization -parse-as-library)
executable=FRIDAY
signing=-
if [[ ${1:-} == --development ]]; then
    # The working app is never a target. Produce one candidate for inspection.
    [[ $# == 3 ]] || fail "Usage: ./build.sh --development 'Apple Development: …' empty-directory"
    export PATH=/usr/bin:/bin:/usr/sbin:/sbin
    identity=$2
    [[ $identity == "Apple Development: "?* && $identity != *[[:cntrl:]]* ]] ||
        fail "Provide the full Apple Development identity."
    [[ -n $3 && $3 != -* && -d $3 && ! -L $3 ]] || fail "Supply an existing empty directory."
    directory=$(output_directory "$3")
    first=$(find "$directory" -mindepth 1 -maxdepth 1 -print -quit)
    [[ -z $first ]] || fail "Choose an empty destination."
    signing=$(security find-identity -v -p codesigning |
        awk -F'"' -v wanted="$identity" '$2 == wanted {print $1}' | awk '{print $2}')
    [[ $signing =~ ^[0-9A-Fa-f]{40}$ ]] || fail "Expected exactly one valid Apple Development identity."
    name="FRIDAY Development"
    bundle="$name.app"
    identifier=org.takeoff.desktop.development
    set -- "$directory"
elif [[ ${1:-} == --testing ]]; then
    shift
    name="FRIDAY Tests"
    executable=Takeoff
    bundle=Takeoff.app
    identifier=org.takeoff.desktop.tests
    default=build-tests
    flags+=(-D TAKEOFF_TESTING)
elif [[ ${1:-} == --isolated ]]; then
    shift
    [[ $# -le 1 && ${1:-} != -* ]] || fail "Usage: ./build.sh --isolated [dest]"
    # Give each supervised export one distinct identity for its entire lifetime.
    stamp=$(/usr/bin/uuidgen | tr -d '-' | tr 'A-F' 'a-f' | cut -c1-12)
    [[ $stamp =~ ^[0-9a-f]{12}$ ]] || fail "Invalid local build identifier."
    name="FRIDAY $stamp"
    bundle="$name.app"
    identifier="org.takeoff.desktop.friday.build.$stamp"
elif [[ ${1:-} == --local ]]; then
    shift
    # Independent of the release app and every pre-rename Takeoff build.
    name="FRIDAY Local"
    bundle="$name.app"
    identifier=org.takeoff.desktop.friday.local
elif [[ ${1:-} == --candidate ]]; then
    shift
    # A separate ordinary identity for supervised updates alongside a trusted Preview.
    name="FRIDAY Candidate"
    bundle="$name.app"
    identifier=org.takeoff.desktop.candidate
elif [[ ${1:-} == --preview ]]; then
    shift
    # A separate ordinary app for testing without replacing a trusted local build.
    name="FRIDAY Preview"
    bundle="FRIDAY Preview.app"
    identifier=org.takeoff.desktop.preview
fi
mode=RENAME_EXCL
if [[ ${1:-} == --rebuild ]]; then shift; mode=RENAME_SWAP; fi
[[ $# -le 1 && ${1:-} != -* ]] || fail "Usage: ./build.sh [--testing | --local | --preview | --candidate] [--rebuild] [dest] or ./build.sh --isolated [dest]"
dest=$(output_directory "${1:-$default}")
if [[ $mode == RENAME_EXCL ]]; then mkdir -p "$dest"; fi
target="$dest/$bundle"

check_target() {
    if [[ $mode == RENAME_EXCL ]]; then
        [[ ! -e "$target" && ! -L "$target" ]] || fail "$bundle already exists. Use --rebuild for a local build."
        return
    fi
    local plist="$target/Contents/Info.plist" signature
    [[ -d "$target" && -O "$target" && ! -L "$target" ]] || fail "Expected a local $bundle to rebuild."
    codesign --verify --strict "$target"
    signature=$(codesign -dv "$target" 2>&1)
    [[ $signature == *"Signature=adhoc"* &&
       $(plutil -extract TakeoffLocalBuild raw "$plist") == true &&
       $(plutil -extract CFBundleIdentifier raw "$plist") == "$identifier" ]] ||
        fail "Only a matching local ad hoc build can be replaced."
    if pgrep -x "$executable" >/dev/null; then
        fail "Quit FRIDAY before rebuilding."
    else
        [[ $? == 1 ]] || fail "Unable to check whether Takeoff is running."
    fi
}
check_target
stage=$(mktemp -d "$dest/.takeoff.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
contents="$stage/Takeoff.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
cache="$dest/.takeoff-modules"
if [[ $signing != - ]]; then cache="$stage/modules"; fi
[[ ! -L "$cache" ]] || fail "Choose a destination without a linked module cache."
swiftc "${flags[@]}" -module-cache-path "$cache" Sources/*.swift -o "$contents/MacOS/$executable"
cp Info.plist "$contents/"
cp LICENSE "$contents/Resources/LICENSE.txt"
plist="$contents/Info.plist"
# Prefer the layered asset on Xcode 26. Command Line Tools alone can render a static icon.
icon_developer=${DEVELOPER_DIR:-$(xcode-select -p)}
if [[ ! -x "$icon_developer/usr/bin/actool" && -z "${DEVELOPER_DIR:-}" ]]; then
    icon_developer=/Applications/Xcode.app/Contents/Developer
fi
if [[ -x "$icon_developer/usr/bin/actool" ]]; then
    # actool can fail to resolve its working directory inside a Documents
    # checkout. Compile just the icon in scratch space and surface diagnostics.
    (
        icons=$(mktemp -d "${TMPDIR:-/tmp}/takeoff-icons.XXXXXXXX")
        trap 'rm -rf "$icons"' EXIT
        cp -R Resources/Takeoff.icon "$icons/"
        mkdir "$icons/compiled"
        cd -P -- "$icons"
        icons=$PWD
        DEVELOPER_DIR="$icon_developer" xcrun actool --compile "$icons/compiled" --app-icon Takeoff \
            --output-partial-info-plist "$icons/icon.plist" --platform macosx --target-device mac \
            --minimum-deployment-target 26.0 "$icons/Takeoff.icon" > "$icons/result" || {
                cat "$icons/result" >&2
                exit 1
            }
        cp -R "$icons/compiled/." "$contents/Resources/"
    )
    plutil -insert CFBundleIconName -string Takeoff "$plist"
else
    swift -module-cache-path "$cache" Tools/Icon.swift "$contents/Resources/Takeoff.icns"
fi
plutil -replace CFBundleExecutable -string "$executable" "$plist"
plutil -replace CFBundleIdentifier -string "$identifier" "$plist"
plutil -replace CFBundleName -string "$name" "$plist"
plutil -replace CFBundleDisplayName -string "$name" "$plist"
plutil -insert TakeoffLocalBuild -bool YES "$plist"
if [[ $signing == - ]]; then
    codesign --force --sign - --timestamp=none "$stage/Takeoff.app"
else
    plutil -create xml1 "$stage/audio.plist"
    /usr/libexec/PlistBuddy -c 'Add :com.apple.security.device.audio-input bool true' "$stage/audio.plist"
    codesign --force --sign "$signing" --options runtime --timestamp=none \
        --entitlements "$stage/audio.plist" "$stage/Takeoff.app"
    codesign --verify --strict -R="anchor apple generic and identifier \"$identifier\"" "$stage/Takeoff.app"
    metadata=$(codesign -dvvv "$stage/Takeoff.app" 2>&1)
    grep -Fxq -- "Authority=$identity" <<< "$metadata" &&
        grep -Eq '^TeamIdentifier=[A-Z0-9]{10}$' <<< "$metadata" ||
        fail "The development signature did not match the requested identity."
fi
codesign --verify --strict "$stage/Takeoff.app"
check_target
# A same-volume atomic rename leaves the existing app intact on build failure.
swift -module-cache-path "$cache" -e "
import Darwin
if renamex_np(CommandLine.arguments[1], CommandLine.arguments[2], UInt32($mode)) != 0 {
    perror(\"Installing local build\")
    exit(1)
}" "$stage/Takeoff.app" "$target"
printf '%s\n' "$target"
