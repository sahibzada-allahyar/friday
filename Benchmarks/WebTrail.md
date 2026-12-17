# Test keyboard control in an offline WebKit puzzle

A disposable `WKWebView` loads an inline puzzle with no remote assets. Arrow keys move a marker one cell on a 7 by 7 grid. The edges wrap. A second process checks the receiver's PID, native executable, window and focused Accessibility group. The receiver accepts only tagged, unmodified arrows while it is the active application and the puzzle is the native first responder. Any unexpected activation, modal sheet, movement of the mouse or lost ownership invalidates the run. The browser uses a nonpersistent store, a local-only content policy and no event injection. A signed test build and the standard `Benchmarks/run.py` launch the scenario.

The score compares the complete sequence of key presses and releases, trusted DOM moves and the marker positions sampled from the rendered board. The scorer independently reconstructs each move and the number of uncollected seeds. Input that reaches a native window but never changes the board fails. A board snapshot shows browser rendering. It cannot establish physical display time or the speed of strategy selection.

## Run on an idle test Mac

Use Apple silicon, macOS 26, Swift and Python 3.10 or newer. Allow at least 20 seconds without input. The host and isolated test app must already have the necessary Accessibility, posting and screen access. Defer if setup, access or an unexpected dialog is required. No microphone, speaker, model, prompt approval or network connection is needed. The optional speech cases need the installed US English recognition assets and FFmpeg. For `echo`, the Samantha voice must already be present.

Start at the checkout root with the prebuilt isolated app. Supply the executable SHA-256 of the build you mean to test. A new `./build.sh --testing` build can have a different hash. Never replace an authorized ordinary app for this test.

```bash
set -eu
umask 077
trial="$(mktemp -d)"
app="$PWD/build-tests/Takeoff.app"
sha="$(shasum -a 256 "$app/Contents/MacOS/Takeoff" | cut -d ' ' -f 1)"
swiftc -O Benchmarks/WebTrail.swift -o "$trial/Takeoff Notebook"
run_web_trail() {
    python3 -B Benchmarks/web_trail.py "$trial/$1" --supervised --case "$1" \
        --layout "$2" --app "$app" --sha256 "$sha" --fixture "$trial/Takeoff Notebook"
}
run_web_trail survey 0
run_web_trail relay 0
run_web_trail dash 0
run_web_trail echo 871
python3 -B Benchmarks/web_trail.py "$trial/survey"
```

The first three cases exercise 12, 16 and 18 generated directions at 460, 210 and 141 ms intervals. `echo` replays twelve local synthesized words at one-second intervals with four adjacent pairs of repeated words. The final line scores existing evidence offline. The script prints aggregate measurements and exits with a failure code on an incomplete trial or mismatch. Keep all temporary media and raw logs private.

## Optional launch replay

A local English AAC copy of the launch video (`suIHOhNhgao`) and the existing reference-analysis tools are needed. Set `video` to your local file. Run after the setup above. Different audio tracks and encoder versions may generate a different PCM or header. The runner only accepts the verified reference WAV digest. Synthetic cases remain usable if that comparison fails.

```bash
python3 -B Benchmarks/voice_cases.py "$trial/cues" --only-directions --launch "$video" > "$trial/generation.log"
python3 -B Benchmarks/web_trail.py "$trial/launch" --supervised --case directions \
    --replay "$trial/cues/directions.json" --layout 0 --app "$app" --sha256 "$sha" \
    --fixture "$trial/Takeoff Notebook"
```

Use fresh output directories to repeat with layouts `871` and `1934`. All cues count toward accuracy. For `directions` alone the scorer additionally reports ten matched intervals, omitting the fifth cue because the published board showed no motion on that request. Typed times start at command acceptance. Spoken times start at the recorded phrase end. Both end at a real key event or the first matching snapshot. The synthetic and reference trials test file replay. Live microphone performance remains a separate criterion.

## Observed on December 16, 2026

A test executable with SHA-256 `95bdb552ac41f58a3e05e98d6684ce5aa13862fd7cc04773be597cfb592c6dc3` ran one survey and one echo trial through the standard runner. Both used the independent read-only owner observer. The observer verified identity 99 times during survey and 210 times during echo. No model requests or cursor movement were observed in either trial.

| Trial | Exact key pairs, trusted DOM moves and matching board positions | Median to keydown | Median to render | p95 to render |
|---|---:|---:|---:|---:|
| survey, layout 0 | 12/12 | 4.09 ms | 12.16 ms | 85.66 ms |
| echo, layout 871 | 12/12 | 152.11 ms | 160.77 ms | 266.43 ms |

Echo preserved all four repeated pairs. The twelve phrases lasted 200 to 350 ms each. File preparation took an additional 261.5 ms before the replay clock started. Twelve directions from a single synthesized voice at fixed one-second spacing leave natural speech, other voices, interrupting noise and higher command rates open.

A later build from the source of `snapshot-049` passed two more guarded trials with the committed runner. Layout 1934 at 141 ms spacing matched all 18 moves, with medians of 4.91 ms to keydown and 11.83 ms to a matching snapshot (p95 91.19 ms). Layout 871 at 210 ms spacing matched 16/16 with medians of 4.54 and 13.07 ms (p95 79.33 ms). The key schedule was supplied. Neither result measures autonomous reasoning.

An earlier cold start stopped the observer during its identity check, with zero accepted commands and zero received input. The observer now waits up to 1.4 seconds while an existing child PID registers with macOS. The receiver accepts no keys until the observer has independently verified the test app and keyboard destination. The specific cause of that initial failure was not conclusively identified.

## Earlier comparison with recorded speech

A prior isolated run with the same file-replay path and a separate observer matched 46/46 typed moves across the three schedules. Median keydown was 4.83 ms and median snapshot was 11.68 ms (p95 76.24 ms). Three layouts then received the eleven [published directions](../Docs/OfficialMeasurements.md) at original speed. All 33 key pairs, trusted moves and visual transitions matched. No extra commands appeared.

| Layout | Correct | Replay setup | Median keydown, comparable | Median snapshot, comparable | p95 snapshot, comparable | Median snapshot, all |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Original | 11/11 | 283 ms | 194 ms | 203 ms | 340 ms | 237 ms |
| 871 | 11/11 | 267 ms | 195 ms | 203 ms | 345 ms | 245 ms |
| 1934 | 11/11 | 192 ms | 197 ms | 205 ms | 332 ms | 239 ms |

For the 30 comparable movements, the pooled median to a matching WebKit snapshot was 203.15 ms, p95 340.05 ms. This was 60.65 ms slower at the median than the published AAC timing and 34.35 ms faster than the Opus estimate. Including every cue gave a median of 238.63 ms. The 30 observations repeat ten audible cues from one recording. Board rendering, audio alignment, room acoustics and physical display delay differ. These numbers cannot establish parity. The repository excludes the recording and trial logs.
