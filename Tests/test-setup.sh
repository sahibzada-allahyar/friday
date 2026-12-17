#!/bin/bash
# Isolate the zsh snippet in a disposable home. Optional local speech replay uses no microphone.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-setup.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
swiftc -swift-version 5 -parse-as-library Sources/{TakeoffPalette,Core,Access,Router,SavedPreferences,Connection,Instructions,Voice}.swift Tests/SetupTests.swift -o "$scratch/check"
if [[ ${1:-} == --speech ]]; then
    say -v Samantha -r 166 -o "$scratch/mail.aiff" "Use Apple Mail for email. [[slnc 900]]"
    "$scratch/check" "$scratch/install" "$scratch/mail.aiff"
else
    "$scratch/check" "$scratch/install"
fi
cd "$scratch"
# Exercise the copied command with disposable input, never the real home file.
run_prompt() { HOME="$scratch" zsh -f install <<< "$1"; }
run_prompt "wrong"
run_prompt 'sk-or-example$(echo nope)'
test ! -e .env
sample=sk-or-1
trace=$(HOME="$scratch" zsh -fx install <<< "$sample" 2>&1)
[[ "$trace" != *"$sample"* ]]
test "$(stat -f %Lp .env)" = 600
grep -Fxq "OPENROUTER_API_KEY=$sample" .env
cp .env original
run_prompt "sk-or-other"
cmp .env original
printf 'OTHER=keep' >.env
run_prompt "$sample"
grep -qx 'OTHER=keep' .env
grep -Fxq "OPENROUTER_API_KEY=$sample" .env
# Match the app's handling of a UTF-8 byte order mark. Refuse other objects
# before reading, changing permissions or appending unusable input.
printf '\357\273\277export OPENROUTER_API_KEY=%s\r\n' sk-or-2 >.env
cp .env existing
run_prompt "sk-or-other"
cmp .env existing
refuse_file() {
    if run_prompt "$sample"; then
        echo "Expected setup to refuse this file" >&2
        exit 1
    fi
}
mv .env saved
mkdir .env
mode=$(stat -f %Lp .env)
refuse_file
test "$(stat -f %Lp .env)" = "$mode"
mv .env directory
ln -s saved .env
refuse_file
mv .env symbolic
ln saved .env
refuse_file
cmp saved existing
mv .env linked
printf '\377' >.env
refuse_file
test "$(stat -f %z .env)" = 1
printf '%1048575s' '' >.env
refuse_file
test "$(stat -f %z .env)" = 1048575
echo "Terminal setup passed"
