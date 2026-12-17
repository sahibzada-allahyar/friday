#!/bin/bash
# --submit is the only mode that signs or uploads. Neither mode launches FRIDAY.
set -euo pipefail
unset CDPATH
export PATH=/usr/bin:/bin:/usr/sbin:/sbin LC_ALL=C
fail() { echo "$*" >&2; exit 1; }
usage() {
    fail "Usage: $0 --submit 'Developer ID Application: Name (TEAMID)' stored-profile [new-output-dir]
       $0 --verify FRIDAY.zip expected-sha256 expected-team-id"
}
root=$(cd -P -- "$(dirname "$0")/.." && pwd -P)
source "$root/Tools/OutputDirectory.sh"
digest() { shasum -a 256 < "$1" | cut -d' ' -f1; }
check_app() {
    local app=$1 info="$1/Contents/Info.plist" exe="$1/Contents/MacOS/FRIDAY"
    [[ ! -L "$app" && -f "$exe" && ! -L "$exe" && -s "$app/Contents/Resources/LICENSE.txt" &&
       $(plutil -extract CFBundleIdentifier raw "$info") == org.takeoff.desktop &&
       $(plutil -extract CFBundleExecutable raw "$info") == FRIDAY &&
       $(lipo -archs "$exe") == arm64 ]] || fail "Expected the arm64 production app."
    if grep -aFq -e 'Scenario requires --scenario' -e 'Visual evidence requires the isolated Notebook fixture' "$exe"; then
        fail "Test harness found in the executable."
    else
        [[ $? == 1 ]] || fail "Cannot inspect executable."
    fi
}
check_signature() {
    local app=$1 metadata
    # Require a Developer ID Application certificate from the expected team.
    codesign --verify --deep --strict -R="anchor apple generic and identifier \"org.takeoff.desktop\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\"" "$app"
    metadata=$(codesign -dvvv "$app" 2>&1)
    [[ $metadata == *"(runtime)"* && $metadata == *"Timestamp="* ]] ||
        fail "Missing Hardened Runtime or secure timestamp."
    codesign -d --xml --entitlements - "$app" > "$stage/signed.plist"
    [[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$stage/signed.plist") == true ]] ||
        fail "Missing microphone entitlement."
}
verify_zip() {
    local app="$stage/expanded/FRIDAY.app"
    ditto -x -k "$1" "$stage/expanded"
    [[ -z $(find "$stage/expanded" -mindepth 1 -maxdepth 1 ! -name FRIDAY.app -print) ]] ||
        fail "Unexpected item alongside FRIDAY.app."
    check_app "$app"
    check_signature "$app"
    xcrun stapler validate "$app"
    syspolicy_check distribution "$app"
    spctl --assess --type execute --verbose=4 "$app"
}
case ${1:-} in
    --verify)
        [[ $# == 4 ]] || usage
        [[ -f "$2" && ! -L "$2" && "$2" != -* ]] || fail "Expected a regular ZIP file."
        [[ $3 =~ ^[a-f0-9]{64}$ && $4 =~ ^[A-Z0-9]{10}$ ]] || fail "Expected lowercase SHA-256 and ten-character Team ID."
        team=$4
        [[ $(digest "$2") == "$3" ]] || fail "SHA-256 mismatch."
        ;;
    --submit)
        [[ $# == 3 || $# == 4 ]] || usage
        identity=$2
        profile=$3
        pattern='^Developer ID Application: .+ \(([A-Z0-9]{10})\)$'
        [[ $identity =~ $pattern ]] || fail "Provide the full Developer ID Application identity."
        team=${BASH_REMATCH[1]}
        [[ $profile =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || fail "Provide an existing notarytool Keychain profile name."
        version=$(plutil -extract CFBundleShortVersionString raw "$root/Info.plist")
        build=$(plutil -extract CFBundleVersion raw "$root/Info.plist")
        [[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $build =~ ^[0-9]+$ ]] || fail "Invalid release version."
        base="FRIDAY-$version-$build-arm64"
        out=${4-"$root/build/releases/$base"}
        [[ -n "$out" && "$out" != -* && ! -e "$out" && ! -L "$out" ]] || fail "Choose a new output directory."
        out=$(output_directory "$out")
        ;;
    *) usage ;;
esac
for tool in codesign ditto lipo shasum syspolicy_check spctl xcrun; do
    command -v "$tool" >/dev/null || fail "Missing $tool."
done
xcrun --find stapler >/dev/null || fail "Select Xcode with stapler."
stage=$(mktemp -d "${TMPDIR:-/tmp}/takeoff-release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
if [[ $1 == --verify ]]; then
    cp "$2" "$stage/download.zip"
    [[ $(digest "$stage/download.zip") == "$3" ]] || fail "Download changed during verification."
    verify_zip "$stage/download.zip"
    echo "Verified $2 for $team"
    exit 0
fi

xcrun --find notarytool >/dev/null || fail "Select Xcode with notarytool."
fingerprint=$(security find-identity -v -p codesigning |
    awk -F'"' -v wanted="$identity" '$2 == wanted {print $1}' | awk '{print $2}')
[[ $fingerprint =~ ^[0-9A-Fa-f]{40}$ ]] || fail "Expected exactly one valid matching signing identity and private key."
"$root/build.sh" "$stage"
app="$stage/FRIDAY.app"
info="$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw "$info") == org.takeoff.desktop.friday &&
   $(plutil -extract TakeoffLocalBuild raw "$info") == true ]] || fail "Expected the staged local app."
for key in CFBundleIdentifier CFBundleName CFBundleDisplayName; do
    plutil -replace "$key" -string "$(plutil -extract "$key" raw "$root/Info.plist")" "$info"
done
plutil -remove TakeoffLocalBuild "$info"
cmp -s "$root/LICENSE" "$app/Contents/Resources/LICENSE.txt" || fail "License mismatch."
check_app "$app"
plutil -create xml1 "$stage/audio.plist"
/usr/libexec/PlistBuddy -c 'Add :com.apple.security.device.audio-input bool true' "$stage/audio.plist"
codesign --force --sign "$fingerprint" --options runtime --timestamp --entitlements "$stage/audio.plist" "$app"
check_signature "$app"
ditto -c -k --keepParent "$app" "$stage/submission.zip"
xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$profile" --wait --output-format json > "$stage/result.json"
id=$(plutil -extract id raw "$stage/result.json")
echo "Apple submission $id"
[[ $(plutil -extract status raw "$stage/result.json") == Accepted ]] || fail "Notarization failed. Check the notarytool log for $id."
xcrun stapler staple "$app"
zip="$base.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$stage/$zip"
verify_zip "$stage/$zip"
(cd "$stage" && shasum -a 256 "$zip" > "$zip.sha256" && shasum -a 256 -c "$zip.sha256")
mkdir -p "$(dirname "$out")"
mkdir "$out"
mv "$stage/$zip" "$stage/$zip.sha256" "$out/"
echo "Verified assets in $out for team $team"
