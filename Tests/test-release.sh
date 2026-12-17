#!/bin/bash
# Offline rejections only. No identity lookup, launch, signing or submission.
set -euo pipefail
cd "$(dirname "$0")/.."
bash -n Tools/release.sh
count=0
reject() {
    local expected=$1 message
    shift
    if message=$(./Tools/release.sh "$@" 2>&1) || [[ "$message" != *"$expected"* ]]; then
        echo "Unexpected result for $expected ($message)" >&2
        exit 1
    fi
    count=$((count+1))
}
example='Developer ID Application: Example (0123456789)'
reject 'Usage:'
reject 'Usage:' --submit "$example"
reject 'Usage:' --testing
reject 'full Developer ID' --submit - fake .
reject 'full Developer ID' --submit 'Apple Development: Example (0123456789)' fake .
reject 'profile name' --submit "$example" '' .
reject 'profile name' --submit "$example" --password .
reject 'new output directory' --submit "$example" fake .
reject 'new output directory' --submit "$example" fake Info.plist
reject 'regular ZIP' --verify Tools bad 0123456789
reject 'lowercase SHA-256' --verify LICENSE bad 0123456789
reject 'SHA-256 mismatch' --verify LICENSE "$(printf %064d 0)" 0123456789
# No valid signing invocation. All of these must fail before looking up an identity.
bash -n build.sh
bash -n Tools/OutputDirectory.sh
scratch=$(mktemp -d "${TMPDIR:-/tmp}/takeoff-dev-guards.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/empty" "$scratch/occupied" "$scratch/Nested.App"
touch "$scratch/occupied/.hidden"
ln -s "$scratch/empty" "$scratch/link"
ln -s "$scratch/Nested.App" "$scratch/alias"
mkdir "$scratch/Nested.App/sub"
development='Apple Development: Example (0123456789)'
invalid_build() {
    local message=$1 result
    shift
    if result=$(./build.sh --development "$@" 2>&1) || [[ $result != *"$message"* ]]; then
        echo "Unexpected development guard result for $message" >&2
        exit 1
    fi
    count=$((count+1))
}
invalid_build 'Usage:' "$development"
invalid_build 'Usage:' "$development" --rebuild "$scratch/empty"
invalid_build 'full Apple Development' - "$scratch/empty"
invalid_build 'full Apple Development' "$example" "$scratch/empty"
invalid_build 'full Apple Development' "$development"$'\n' "$scratch/empty"
invalid_build 'existing empty directory' "$development" "$scratch/missing"
invalid_build 'existing empty directory' "$development" "$scratch/link"
invalid_build 'empty destination' "$development" "$scratch/occupied"
invalid_build 'outside an app' "$development" "$scratch/alias/sub"
mkdir "$scratch/Nested.App/target" "$scratch/target"
touch "$scratch/target/.hidden" "$scratch/Nested.App/target/.hidden"
invalid_build 'outside an app' "$development" "$scratch/alias/sub/../target"
ln -s "$scratch/Nested.App/sub" "$scratch/child"
invalid_build 'outside an app' "$development" "$scratch/child/../target"
reject_output() {
    local result
    if result=$(./build.sh "$@" 2>&1) || [[ $result != *'outside an app'* ]]; then
        echo "Expected to reject a nested build destination." >&2
        exit 1
    fi
    count=$((count+1))
}
reject_output --rebuild "$scratch/Nested.App/ordinary"
reject_output --preview --rebuild "$scratch/child/../preview/nested"
reject_output --candidate "$scratch/alias/candidate"
reject_output --isolated "$scratch/alias/isolated"
if result=$(./build.sh --isolated --rebuild "$scratch/empty" 2>&1) || [[ $result != *'Usage:'* ]]; then
    echo "Isolated exports must reject --rebuild." >&2
    exit 1
fi
count=$((count+1))
reject_output --testing --rebuild "$scratch/alias/tests/"
reject_output --rebuild "$scratch/new/Parent.app/sub"
test ! -e "$scratch/Nested.App/ordinary"
test ! -e "$scratch/Nested.App/preview"
test ! -e "$scratch/Nested.App/tests"
test ! -e "$scratch/new"
test -z "$(find "$scratch/empty" -mindepth 1 -print -quit)"
test -f "$scratch/occupied/.hidden"
echo "Passed $count offline release and development guard checks."
