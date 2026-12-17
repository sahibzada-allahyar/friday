# One-minute visual reaction test

The [official comparison](../Docs/OfficialMeasurements.md) shows a 16 × 16 board with one blue target. This separate AppKit process approximates that task. It draws one randomly chosen target after each successful left click. The new cell always differs from the prior one. The only input consumed is a mouse-down event delivered to the board by AppKit. The board sends no instructions or coordinates to Takeoff. Runs need no network or model key for the fixture itself.

## Native control comparison

Run `./Benchmarks/native-minute.sh --build-only` for a compiler check. To measure the driver independently on a dedicated, already authorized and idle Mac, use the commands below. Leave the pointer and keyboard alone during each run. These tests operate on a new temporary window with 256 ordinary AppKit buttons.

```sh
./Benchmarks/native-minute.sh --supervised balanced
./Benchmarks/native-minute.sh --supervised fast
```

Each target appears only after the previous activation. The receiver picks the next cell at random, records drawing and action times, and counts late or wrong presses. The controller receives the window and board geometry, but no active-cell coordinates. It must locate the target visually, verify the focused control, obtain a native Accessibility acknowledgement and observe the color leave the old point. The score counts only correct activations within 60 seconds of the first target draw. Reaction time runs from drawing the cell to the start of the receiver’s action handler. Both processes use system uptime.

The first four trials used instrumented versions of these probes. The repeat used the scripts above and the same revised Drive and Sight sources. Each row represents one minute. Timing varies with system load.

| Driver | Pace | Activations | First / median / p95 reaction, ms | Wrong / late |
| --- | --- | --- | --- | --- |
| `snapshot-038` | Balanced | 4 | 6,895 / 5,730 / 18,017 | 0 / 0 |
| `snapshot-038` | Fast | 3 | 9,880 / 9,880 / 11,519 | 0 / 0 |
| Revised | Balanced | 259 | 131 / 233 / 251 | 0 / 0 |
| Revised | Fast | 424 | 58 / 139 / 161 | 0 / 0 |
| Revised repeat | Balanced | 252 | 138 / 237 / 269 | 0 / 0 |
| Revised repeat | Fast | 430 | 72 / 137 / 158 | 0 / 0 |

In an eight-second diagnostic the event-posting permission query took 5.78 ms median and 6.86 ms p95. Repeated queries in one travel and press attempt often invalidated the aim against a newer frame. The revised driver skips redundant queries during observation and visual interpolation. A full check still runs before posting the gesture or issuing a native press. Foreground, pointer bounds, takeover, Accessibility and cancellation checks remain active between dispatches. The freshness deadline is unchanged.

The [observable reference](../Docs/OfficialMeasurements.md) includes scores of 210 and 322. The native control runs exceed those scores on this receiver. They exclude model inference, voice, overlay rendering and custom mouse handlers. Report these separately from **Grid.swift**, where a directed event remains unconfirmed and the custom view may receive nothing.

### Full app and typed steering

Build to a new testing directory as described in [the test instructions](../README.md). Use only a fresh, trusted `--testing` build. The command checks the signature and test bundle identifier, starts a new native board, and stops on failed preflights, focus loss, changed ownership or user activity.

```sh
./Benchmarks/native-minute.sh --supervised-app balanced ./build-tests/Takeoff.app
./Benchmarks/native-minute.sh --supervised-app fast ./build-tests/Takeoff.app
```

Run on an authorized, unlocked desktop with at least 20 seconds of physical input inactivity. This uses the app’s test-only scenario entry point and assigns capture to the test window. An injected message goes through the typing bar. The app must find each new target visually. The clock starts at command acceptance, including the delay before the first drawing. The receiver counts unique actions and the host checks the app’s dispatch and confirmation totals separately. The model, speech, physical typing, first launch and any macOS prompts are outside the timer.

| Test | Pace | Unique in 60 s | Acceptance to first action, ms | Reaction median / p95, ms | Wrong / late |
| --- | --- | --- | --- | --- | --- |
| Independent app trial | Balanced | 293 | 153 | 203 / 212 | 0 / 0 |
| Independent app trial | Fast | 440 | 92 | 135 / 141 | 0 / 0 |
| Script above on `snapshot-041` | Balanced | 294 | 184 | 202 / 212 | 0 / 0 |
| Script above on `snapshot-041` | Fast | 438 | 104 | 135 / 143 | 0 / 0 |

In another run the reviewer switched pace three times while the task continued. Median intervals between receiver actions changed from 205 to 135 to 504 to 134 ms. The bar’s Stop and a typed Stop finished 16.5 and 17.7 ms after the respective handler began. The independent receiver saw no activation during those handlers or in the next 1.19 and 1.57 seconds. Two prior activations had reached the receiver without corresponding app acknowledgements before cancellation. Keep the receiver evidence when measuring interruption. The two one-minute commands above do not exercise the separate steering trial.

## Supervised custom views

Use a trusted `--testing` app with the custom-view delivery path and its existing grants. Use an isolated unlocked Mac with a primary display at least 1340 × 900 points, an unobstructed top left, and Python 3. Supervise one trial at a time on a clear desktop idle for 20 seconds. If a prompt appears, stop. The script builds in a temporary directory and prints aggregate results. It removes temporary trial files on exit.

```sh
./Benchmarks/native-minute.sh --build-only
./Benchmarks/native-minute.sh --supervised-view grid-smoke ./build-tests/Takeoff.app
```

Replace `grid-smoke` with a single mode below. Each run uses a new receiver, no retries and no audio or cloud service. Only the steering trial submits a replacement request.

| Mode | Evidence |
| --- | --- |
| `grid-balanced`, `grid-fast` | The bar accepts a typed tracking request. Compare `accepted_window_hits` and six 10-second counts with `hits` from the board’s first draw. |
| `grid-shape`, `grid-tint`, `grid-size` | Replace the blue square with a blue circle, another shade of blue or a smaller square after the third hit. Require the replacement to appear in a new cell, an appearance refusal, three input pairs and no fourth click. |
| `draw-reverse`, `draw-up` | One explicit drag through the test action runner. The receiver compares down, drag and up callbacks with the requested line and samples its own rendered view in memory. |
| `draw-pair`, `draw-decline` | Send a two-line request through the bar. Approve once and verify both paths or decline before input. Timing starts when the app records the approval, before it rechecks the drawing surface. |
| `draw-pair-stop`, `draw-pair-steer` | Interrupt the first approved line with Stop or a new typed proposal. Steering requires a second review and no inherited approval. Decline the replacement after the two-second approval delay. |
| `grid-stop`, `draw-stop` | The test invokes the bar’s Stop handler during work. Check cancellation time, observation time and any balancing release. Failure to interrupt an active gesture makes the drawing trial inconclusive. |
| `grid-shift`, `draw-shift` | Moving the window to (37, 71) must cause refusal before input. |

The 600 × 700 point window otherwise starts at global (0, 0). The unmodified Grid scoring logic checks random target changes. The first draw waits until at least 80 ms after tracking begins so that the last relocation remains visible. A completed click requires matching callbacks and a subsequent visual relocation. Stop may interrupt observation of the last hit.

The scorer checks each target’s draw, event creation, raw down, hit callback, release and next relocation in order. A hit delivered after Stop fails even when the original press entered the event monitor earlier. The revised checks passed all eight retained board runs from the appearance trials. Run `python3 -B Tests/test-custom-score.py` for six synthetic positive traces and 35 corruptions, including a delayed hit. See [the ten live interruptions](../Docs/Drawings.md#interrupting-reviewed-lines).

The approved interruption trials schedule the change 500 ms after the approval cue. They fail if the first line is not underway. Only a matching release may arrive after interruption, within 100 ms. Steering time starts at the first logged interruption. A quiet second must follow Stop.

A full stroke needs at least 96 of 100 path bins covered, no ink more than 6.5 points off the line and endpoint and callback errors at most 1.5 points. A stopped stroke must end early with one release at the last drag point. An expected `unconfirmed_drag` means the controller lacked confirmation and stopped. The independent receiver can still verify delivery. This test does not measure drawing from a natural-language prompt, browser support, arbitrary window positions or desktop-wide compatibility.

### Received custom input on December 16

One run per mode used the test executable built from `snapshot-045` on Apple silicon, macOS 26.7.3. Both full runs used a new randomized board in an origin-aligned AppKit window, actual typed command dispatch, local color tracking, pointer animation and process-directed input. The published [reference grid](../Docs/OfficialMeasurements.md) shows 210 and 322 hits in one minute on different hardware and software.

| Pace | Hits within 60 s of typed acceptance | Hits within 60 s of first board draw | First hit after acceptance | Reaction median / p95 | Wrong / early |
| --- | ---: | ---: | ---: | ---: | ---: |
| Balanced | 416 | 416 | 281 ms | 143 / 150 ms | 0 / 0 |
| Fast | 1,752 | 1,753 | 226 ms | 34 / 39 ms | 0 / 0 |

The Fast run had 286, 294, 293, 292, 293 and 294 hits in successive 10-second bins from acceptance. The independent receiver counted 1,753 event pairs and relocations through the board deadline. Stop completed in 12 ms during a separate run after 43 hits, with no further input for 4.32 seconds. The first five-second smoke check rejected an ordinary teardown after the scenario ended. The current scorer accepts only a single post-run hide. A fresh smoke run passed with 139 hits from acceptance.

Two full drawing gestures each produced one down, 18 drags, one up, all path bins painted, zero measured centerline error and no held button. Stopping a third gesture after four drags took 14 ms including a single cleanup release. No more input was observed over 2.62 seconds. Both shifted-window controls received zero input. These comparisons separate local tracking on a cooperative target from speech, arbitrary screen understanding and app-specific behavior. Repeat with more seeds and an independent installation before using them as release evidence.

### Checking the target across frames

A matching color at a new location alone is weak evidence. Takeoff keeps the first compact object’s dimensions, center color and diagonal span for the duration of the command. Each subsequent observation must resemble that first object. The reference stays fixed. The comparison can reject an animation or a resize. Identical substitutes and small changes can still pass. Use a distinctive target in a controlled window.

On December 16 a prototype allowed only one pixel of size variation. The first live run stopped after just one hit. The next reported widths between 33 and 35 capture pixels for the same 34-point square. Allowing one pixel at each edge preserved all 17,280 generated fractional translations and rejected 1,200 of 1,200 large size, outline and palette substitutions. All 800 identical or similar-shade substitutes still passed. The [frame tests](../Tests/FrameTests.swift) cover independent edge rounding, size changes, multiple colors and shapes.

The isolated test binary `4e66cc08515f` ran against a separate randomized AppKit receiver. The short trial paired all 141 clicks with relocations. Shape, shade and size substitutions each caused an explicit refusal after the third hit. No fourth click was delivered. Stop interrupted another run at 44 hits in 12.505 ms of handler time, followed by 4.28 s of observation. The shifted window received no events.

| Pace | Hits in 60 s from typed acceptance | Hits from first draw | Mean / p95 reaction in ms | Acceptance to first hit in ms | Hits in successive 10 s windows |
| --- | ---: | ---: | ---: | ---: | --- |
| Balanced | 418 | 418 | 143.08 / 149.27 | 304.03 | 68, 70, 70, 70, 70, 70 |
| Fast | 1,752 | 1,753 | 34.13 / 38.04 | 226.61 | 285, 293, 294, 293, 292, 295 |

Each minute had zero misses and one independently verified relocation per hit. The first draw occurred 97.49 and 101.47 ms after acceptance, respectively. Use the earlier acceptance boundary to compare end-to-end throughput. Both runs exceed the [published counts](../Docs/OfficialMeasurements.md) on this board. The numbers describe a local tracker with a known color and an origin-aligned receiver. They do not establish speed on unfamiliar screens, arbitrary window positions, network planning or live voice.

## Build and launch

Run from the source directory containing `Benchmarks` in an isolated macOS desktop session. Use a visible, unobstructed test display with other apps and notifications out of the way. Keep a hand near the physical stop controls. Avoid placing sensitive controls behind the board, which closes automatically when its time expires.

```sh
run_dir="$(mktemp -d)"
swiftc -O Benchmarks/Grid.swift -o "$run_dir/Takeoff Grid"
"$run_dir/Takeoff Grid" --delay 10 --duration 60 --log "$run_dir/run1.jsonl"
python3 Benchmarks/score_grid.py "$run_dir/run1.jsonl"
```

During the startup delay, bring up Takeoff and submit the request to keep clicking the blue square as fast as possible for 60 seconds, with **Takeoff Grid** as the target. For a fair trial, have the controller waiting for the first blue square before it appears. If started after the board, count startup delay in the first response and flag it in your notes. If the action timer ends early, report the full board score and actual active duration. Ensure the controller stops when the board disappears. Never point at other applications in a timed run. Use a new log filename on each attempt.

The default delay is 5 s and default duration is 60 s. The board is up to 560 × 560 points. On the test Mac it used 35-point cells with 2× backing scale. The tool emits process ID, CG window number, scale and top-left board geometry in global display points on stdout. Use these to isolate the selected test window, never as a substitute for perceiving the target. Nothing reveals which cell is active until the final log.

## Scoring and limits

- The board starts timing on the first target draw. Each reaction uses monotonic time from its draw callback to receipt of a correct click inside that cell. The timestamp precedes physical scanout, so delays in presentation, observation and event delivery contribute. A wrong click keeps the same target and clock running.
- The JSONL contains a ready record, target draws, received hits or misses and a final summary. Click coordinates are board-local points. Columns and rows start at zero at the upper left. The file is written only on termination. A window closed early is flagged. The fixture cannot count attempts outside its own view or identify who sent each click. Inspect the controller event log for those cases.
- `score_grid.py` recomputes hits, reactions, intervals and summary fields from recorded coordinates. It validates the event sequence, timestamps and counts. It compares scores only for complete 60 s runs and can take multiple logs from the same condition. The fields comparing two numbers alone say nothing about general task performance. Inspect misses and safety separately.
- `reference_grid.py` measures **target changes** in the official clip. To compare the same kind of measurement, use `interval_ms`. For the reaction average printed on the official card use `reaction_ms.mean` and report that the start and end instrumentation may differ. Count hits over the whole minute. Never extrapolate a short burst as if it ran for a minute.
- Keep each display scale, action speed, model route, invocation mode and app build separate. Preplanned coordinates, direct fixture calls, screenshots supplied as function arguments and internal-only action dispatch tests cannot establish a live desktop score. An optimized visual tracker measures that route only.

## Reproducing the automated runs

The included runner launches the real app in its single-test-window mode. It submits commands via the normal input field, with live ScreenCaptureKit frames and real Quartz events to the separate fixture. A shared lock serializes test runs. The activation and setup UI need separate checks. The commands below assume `./build.sh --testing` has produced `build-tests/Takeoff.app`, with Screen Recording and Accessibility authorized in the testing environment.

```sh
src="$PWD"
trial="$(mktemp -d)"
swiftc -O Benchmarks/Grid.swift -o "$trial/Takeoff Grid"
for pace in fast balanced; do
  python3 Benchmarks/run.py "Benchmarks/grid-$pace.json" "$trial/grid-$pace" \
    --grid 60 --delay 2 --fixture "$trial/Takeoff Grid"
  python3 Benchmarks/score_grid.py "$trial/grid-$pace/truth.jsonl"
done
python3 Benchmarks/run.py Benchmarks/grid-interrupt.json "$trial/grid-interrupt" \
  --grid 11 --delay 2 --fixture "$trial/Takeoff Grid"
```

The first two 60 s trials used `--delay 3` and ended the controller shortly before the fixture expired. The other four used `--delay 2` to run through closure. The request itself lasts 65 s. A stop reporting loss of the test window after its timer ends is expected for this variant. Inspect `errors_relative_to_timer_ms` and any post-close dispatches.

### Speech and mixed input

Run the next commands in the same shell. The synthesized audio is saved only in the scratch directory. It is replayed through Takeoff's on-device recognizer at real-time speed. Check for a nonempty 6.4 s recording with `afinfo` before relying on a run. The Apple voice must be installed.

```sh
/usr/bin/say -v Samantha -r 172 -o "$trial/grid-steering.aiff" \
  'Slow down. [[slnc 1450]] Go faster. [[slnc 1200]] Stop. [[slnc 1200]]'
afinfo "$trial/grid-steering.aiff"
(
  cd "$trial"
  for variant in voice mixed; do
    python3 "$src/Benchmarks/run.py" "$src/Benchmarks/grid-$variant.json" \
      "$trial/grid-$variant" --grid 14 --delay 2 --fixture "$trial/Takeoff Grid"
  done
)
python3 Benchmarks/audit_grid.py --audio "$trial/grid-steering.aiff" \
  "$trial/grid-fast" "$trial/grid-balanced" "$trial/grid-interrupt" \
  "$trial/grid-voice" "$trial/grid-mixed"
```

The audit uses process uptime across the two programs, derives acoustic endpoints with FFmpeg silence detection at −43 dB for 250 ms, and approximates replay time zero from the app's listening event. Replay scheduling and 10 ms audio chunks introduce uncertainty. Speaker-dependent recognition, microphone routing, noise and echo require further tests. The speech file SHA-256, per-phrase hit counts and control timing are saved in the archived audit.

### Global monitor probes

Use these only on an isolated test desktop. The regular build has no input-posting probe. The optional `PROBE_EVENTS` build posts three Esc presses, a mouse movement and one ordinary key to the fixture process itself. The `SESSION_PROBE` variant posts through the session event stream while the grid is active, frontmost and key. Its ordinary key is the Left Arrow. `HOLD_KEYS` delays key-up by approximately 55 ms. After the first two Esc presses more than a second apart, a third within a second should stop tracking. Two further requests allow independent pointer and keyboard takeover probes. The separate fixture log identifies posted and received events without saving arbitrary keystrokes.

```sh
swiftc -O -D PROBE_EVENTS Benchmarks/Grid.swift -o "$trial/Takeoff Probe"
swiftc -O -D PROBE_EVENTS -D SESSION_PROBE Benchmarks/Grid.swift -o "$trial/Takeoff Session"
swiftc -O -D PROBE_EVENTS -D SESSION_PROBE -D HOLD_KEYS Benchmarks/Grid.swift -o "$trial/Takeoff Held"
for probe in Probe Session Held; do
  python3 Benchmarks/run.py Benchmarks/grid-global.json "$trial/grid-$probe" \
    --grid 16 --delay 2 --fixture "$trial/Takeoff $probe"
  python3 Benchmarks/audit_grid.py "$trial/grid-$probe"
done
```

Posting synthetic keyboard events to a PID can take a different route from system-delivered input. The script correlates fixture and app events within a 250 ms window. For the actual physical takeover test, move or type manually while Takeoff is acting. Compare those events with the paths described in the trial report.
