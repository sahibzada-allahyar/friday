#!/bin/bash
# Build and exercise the checkout without opening, replacing or authorizing any app.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-offline.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export CLANG_MODULE_CACHE_PATH="$scratch/modules"

./Tests/test-core.sh
./Tests/test-stream.sh
./Tests/test-arrow-loop.sh
./Tests/test-movie-trim.sh
swiftc -swift-version 5 -parse-as-library Sources/Core.swift Sources/Revision.swift Sources/Router.swift Benchmarks/RevisionBench.swift -o "$scratch/revisions"
"$scratch/revisions"
./Tests/test-drawing.sh
swiftc -swift-version 5 -parse-as-library Sources/{Core,Vector,VectorRender,Drawing,DrawingPreview}.swift \
    Tests/DrawingMenuTests.swift -o "$scratch/drawing-menu"
"$scratch/drawing-menu"
swiftc -swift-version 5 -parse-as-library Sources/{Core,Router,Vector,VectorRender,Drawing}.swift \
    Benchmarks/Drawings/*.swift -o "$scratch/drawing-probe"
"$scratch/drawing-probe"
./Tests/test-voice-decisions.sh
swiftc -swift-version 5 -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoicePacing.swift -o "$scratch/voice-pacing"
swiftc -swift-version 5 -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceMixture.swift -o "$scratch/voice-mixture"
python3 -B Tests/test-voice-score.py
python3 -B Tests/test-voice-pacing.py
python3 -IBS Tests/voice-boundaries.py "$scratch/spoken-plans" --plans-only
python3 -IBS Tests/voice-interleaved.py "$scratch/mixed-plans" --plans-only
python3 -B Tests/voice-conversation.py --help >/dev/null
python3 -B Benchmarks/interleaved.py --help >/dev/null
python3 -B Tests/test-fusion.py
python3 -B Tests/test-motion.py
python3 -B Tests/test-overlap.py
swiftc -swift-version 5 Benchmarks/MotionNotebook.swift -o "$scratch/motion-notebook"
./Tests/test-frame.sh
swiftc -swift-version 5 -parse-as-library Benchmarks/Selection.swift -o "$scratch/arrow-receiver"
python3 -B Tests/test-arrow-score.py
bash Tests/test-selection.sh --offline
bash Tests/test-selection.sh --build-only
./Tests/test-task-question.sh
./Tests/test-access.sh
./Tests/test-app-navigation.sh
./Tests/test-keys.sh
./Tests/test-bar.sh
./Tests/test-brand.sh
./Tests/test-workspace.sh
./Tests/test-audit.sh
python3 -B Tests/test-audit-tools.py
swiftc -swift-version 5 Benchmarks/PressureNotebook.swift -o "$scratch/pressure-notebook"
swiftc -swift-version 5 Benchmarks/PressureProof.swift -o "$scratch/pressure-proof"
python3 -B Benchmarks/visual_pressure.py --help >/dev/null
for mode in fast stop steer offline dismiss; do
    python3 -B Benchmarks/snapshot_question.py "$mode" >/dev/null
done
./Tests/test-native-scroll.sh --build-only
./Tests/test-native-targets.sh --build-only
./Benchmarks/native-minute.sh --build-only
# These drivers need supervised sessions to run. Compile both entry points here.
swiftc -swift-version 5 -parse-as-library Benchmarks/FirstRun.swift -o "$scratch/first-run"
swiftc -swift-version 5 -parse-as-library -D WEB_KEYS Benchmarks/{FirstRun,WebKeys}.swift -o "$scratch/web-keys"
swiftc -swift-version 5 -parse-as-library -D BOARD_RECEIVER Benchmarks/{BoardReceiver,BoardReceipts,BoardTiles,WebKeys}.swift -o "$scratch/board-receiver"
swiftc -swift-version 5 -parse-as-library Benchmarks/BoardReceipts.swift Tests/BoardReceiptsTests.swift -o "$scratch/board-receipts"
"$scratch/board-receipts"
"$scratch/board-receipts" --emit | python3 -B Benchmarks/board_score.py /dev/stdin > /dev/null
swiftc -swift-version 5 -parse-as-library Benchmarks/BoardTiles.swift Tests/BoardTilesTests.swift -o "$scratch/board-tiles"
"$scratch/board-tiles"
swiftc -swift-version 5 Benchmarks/WebTrail.swift -o "$scratch/Takeoff Notebook"
python3 -B Tests/test-web-trail.py
python3 -B Tests/test-board-score.py
python3 -B Tests/test-custom-score.py
swiftc -swift-version 5 -parse-as-library Benchmarks/EditorGuard.swift -o "$scratch/editor-guard"
swiftc -swift-version 5 -parse-as-library Benchmarks/TextWindow.swift -o "$scratch/text-window"
swiftc -swift-version 5 -parse-as-library Benchmarks/ReadPanel.swift -o "$scratch/review-panel"
python3 -IBS Benchmarks/text_window.py --help >/dev/null
python3 -B Benchmarks/editor_cases.py --help >/dev/null
python3 -B Benchmarks/editor_flow.py --help >/dev/null
python3 -B Benchmarks/web_entry.py --help >/dev/null
echo "Compact-bar and WebKit drivers built."
./Tests/test-setup.sh
./Tests/test-release.sh
swiftc -swift-version 5 -parse-as-library Sources/DebugLog.swift Tests/DebugLogTests.swift -o "$scratch/debug"
"$scratch/debug"
swiftc -swift-version 5 -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceCancellation.swift -o "$scratch/cancellation"
"$scratch/cancellation"
swiftc -swift-version 5 -parse-as-library Sources/Core.swift Sources/Router.swift Benchmarks/PlanProbe.swift -o "$scratch/planner"
"$scratch/planner"
for layout in pair strip sequence; do
    "$scratch/planner" --temporal "$layout" --seed 814081
done

./build.sh "$scratch/apps"
./build.sh --testing "$scratch/tests"
local_app="$scratch/apps/FRIDAY.app"
test_app="$scratch/tests/Takeoff.app"
swiftc -swift-version 5 Tools/CheckUpdate.swift -o "$scratch/check-update"
"$scratch/check-update" "$local_app" "$local_app"
expect_code() {
    local expected="$1" result=0
    shift
    "$scratch/check-update" "$@" > /dev/null 2>&1 || result=$?
    [[ "$result" == "$expected" ]] || { echo "Unexpected identity result $result" >&2; exit 1; }
}
expect_code 1 "$local_app" "$test_app"
# A parent component after a symlink must refer to the actual parent.
mkdir -p "$scratch/link-test" "$scratch/apps/nested"
ln -s "$scratch/apps/nested" "$scratch/link-test/alias"
ln -s "$test_app" "$scratch/link-test/FRIDAY.app"
(cd "$scratch" && expect_code 1 "$test_app" "link-test/alias/../FRIDAY.app")
(cd "$scratch" && expect_code 0 "$local_app" "link-test/alias/../FRIDAY.app")
expect_code 2 "$local_app" "$scratch/missing.app"
echo "Isolated builds and offline tests passed. No app was launched."
