# Typed arrows on a real game board

**60/60 exact keydowns and 59/60 visible changes** across five supervised runs on [2048](https://play2048.co/). The median request-to-key time was 8 ms, with p95 of 26 ms. The median to first observed change was 40 ms, with p95 of 65 ms over 59 changes. One Down request reached the page without moving the board. Its legality was not determined.

The tests on December 16, 2026 used macOS 26.7.3 on Apple silicon and the regular [local build](FirstRun.md) from `snapshot-007`. Its executable SHA-256 was `321b886d430c3f28f679ef5dedbfbd123103d2a968b1c38df2f36fc5c1f2a074`. Microphone and cloud planning stayed off. The [updated input driver](FirstRun.md#compact-bar-driver) was tested against the current panel. Game delivery still needs to be rerun on the intended ordinary app.

### Live Chrome check on December 17

The supervised `f4b130de6b45` build controlled the public board in an isolated Chrome profile with voice and cloud sharing off. Four separately observed moves covered Left, Up, Right and Down. Each check confirmed the same 16-cell state twice before and twice after the command. The resulting slide or merge matched the requested direction and included one new tile. The observer first recognized the resulting boards in 277–301 ms, including window capture and recognition.

A process-scoped passive event observer counted 20 of 20 ordered arrows from one typed list through the FRIDAY bar. The first reached Chrome 15 ms after submission and the last at 1,272 ms. The mean interval between delivered keys was 66 ms. The board changed visibly. This list test counts process delivery, with individual legal outcomes established by the four separate checks above.

In a second list trial, the Stop button was pressed at 186 ms while the bar still showed Pressing and three arrows had reached Chrome. The bar showed Stopped 28 ms later. The observer received zero later FRIDAY arrows over five seconds, and the settled board stayed unchanged.

Two additional checks submitted `stop` and a replacement arrow in the command bar between a verified first move and a queued second move. The stop appeared at 48 ms and the board stayed unchanged for 5.19 seconds. The replacement produced a board consistent with the newly requested direction at 238 ms. It stayed stable for 5.16 seconds and differed from every outcome of the abandoned direction. These two checks intentionally inserted a wait between moves to establish when the second move was still pending. Fast spoken steering and autonomous game throughput remain open.

## Direct arrow lists

In directions mode FRIDAY starts checking the receiving app, window, document and focused element as it detects the start of speech. It checks again before pressing a key. The first read runs off the main thread. It reads window and field identity without reading the field contents. The app keeps the initial identity locally for up to 1.5 seconds while waiting for recognition. An unavailable or late focus reading can discard a direction. Check the front window before repeating it.

This narrows the time in which a switch can change the destination before a command is resolved. It cannot identify the target before macOS delivers the first sound packet. Tests with simulated 10 and 100 ms packets rejected changes after the initial reading and delivered no keys after Stop. Check this again on live microphone input with a busy application.

With directions mode active, adjacent recognized single directions share the first keyboard destination until the last key finishes. Up to three additional presses can wait behind one in progress. Overflow cancels the remaining sequence. Each press expires 500 ms after acceptance, including time spent checking the destination. A possible Stop, mute, leaving directions mode, taking over or giving a replacement instruction discards outstanding directions. Ordinary speech still replaces the previous task.

During active work, a complete correction addressed to FRIDAY can replace the current instruction without leaving directions mode. For example, say “Friday, actually type the new heading.” FRIDAY requires the same active task and the same focused window, document, and control it observed when you started speaking. A clipped result, competing decoder reading, or a changed focus does not send input. Stop and microphone controls keep priority.

A spoken phrase such as “press left, down, left” can arrive as one final recognition. Directions mode accepts two to four explicit arrows after “press” or “hit” within the same queue and focus checks. Each list shares one 500 ms deadline. At Deliberate speed, ask for at most three from an empty queue. Four would take too long, so FRIDAY declines the list before pressing a key. A slow receiver or a later speed change can still interrupt an accepted list. A bare phrase such as “left or down” does not qualify.

The callback test in `./Tests/test-workspace.sh` delivers repeated words before the main actor can start the first press. It checks order and seven ways to interrupt the sequence, then cancels everything before posting input. Microphone recognition and app response still need separate tests.

In the ordinary command bar, ask “Press up, left, left, down” to request four ordered arrow keys. The list accepts up to 20 directions after “press” or “hit”. Give it as one complete instruction. Repeated directions count separately. FRIDAY checks the initial window, focused element and document before each press. Stop cancels the rest. The target app decides which moves are legal.

An explicit arrow list submitted as one command can also include a highlight. FRIDAY checks the same focused control and document before drawing and before sending each next key. If it cannot find the target to highlight, the list ends and earlier keys stay applied. `./Tests/test-keys.sh` checks which combined instructions qualify. Complete execution on a live receiver still needs verification.

Run `./Tests/test-core.sh` for the offline parser and synthetic keyboard destination checks. The isolated Chrome checks cover order, pace and Stop. A same-app window switch still needs a live receiver check.

Offline capture callbacks reproduced a steering timeout when consecutive presentations contained identical pixels in new buffers. The observer can now confirm no visible change after at least 250 ms of intact evidence. Each newly presented buffer must follow the last serial, originate after the key and exactly match the whole original window. FRIDAY replans for the newest presentation. An alternate from the old response can only go to the same immutable presentation. `Tests/test-workspace.sh` and `Tests/test-arrow-loop.sh` cover these paths. This has yet to be measured on a live game.

The frame verified immediately before a key can start that observation if it is fresh, contiguous with the following captures and exactly matches the window used for the decision. This covers identical redraws during planning. Timing evidence for the result still begins after the key. The original presentation remains the basis for approving any alternate.

When the display invalidates a pending model reply, the verified primary presentation starts a stability timer. Recovery still needs another focus check, a newly started window capture and exact agreement with that capture before sharing the new view. An intervening redraw invalidates the timer. The old request finishes within its original budget and deadline.

A disconnected response can also take this recovery path when the existing capture proves a fresh change. The original attempt still counts toward the approved limit. A local timeout ends the run. During an outstanding response, idle updates for the same verified frame can reuse its pixel comparison. Run `./Tests/test-workspace.sh --measure-arrow-retention` to measure that path. One offline run on this Mac measured 34.921 ms with rescanning and 0.310 ms with reuse across 120 synthetic 1920×1080 checks. These times cover pixel comparison alone.

## On-device steering rules

When you already know a strategy, give FRIDAY a move limit and an explicit direction rule. Speak “Steer for twelve moves, locally cycle left, down and right”, or type one of these commands.

```text
/steer 12 locally repeat right
/steer 30 locally cycle left down right
/steer 30 locally prefer left down right up
```

FRIDAY reviews the receiving window and the requested move limit. It checks the window, document and the visible result of each key. Repeat ends when its arrow produces no visible change. Cycle advances through the given order, and Prefer starts from the highest available priority at each new view. In either rule a direction that produced no visible change is withheld for that view. Every dispatched arrow counts toward the limit. A rule cannot infer whether a visible change advances your goal. Use the ordinary model-assisted steering request when you want FRIDAY to choose the strategy.

The rule runs on this Mac. Status, pace changes, replacement instructions and Stop remain available while it works. A screen question during a local rule gets a local status response. Use an ordinary approved steering request to have the model interpret future views.

## Observe a separate part of the window

When a focused control sends keys to content elsewhere in the same window, tell FRIDAY where to look for the result. For example, say “Steer for three moves, observe the left half of this window, toward the marker,” or type `/steer 3 observe left half, toward the marker`. Choose the top, bottom, left or right half or third. Use `observe center` for the middle three quarters of the width and height. FRIDAY outlines the area in its review.

The original control still receives every key. FRIDAY checks the same control, document and window throughout the task. It checks for a visible response in the outlined area. Playback or animation elsewhere can continue while the area and any separate focused control stay stable. A new capture that shows the same area requires a fresh decision after a key produces no response. For model-assisted steering FRIDAY sends only the cropped image, goal and arrow history. A visible change alone cannot establish that a move was legal or that the goal was reached. The parser and capture evidence have offline regression coverage. A live model-chosen move with the separate area still needs verification.

For a live check, use a disposable document in a split-view app with playback outside the outlined area and an arrow-controlled view inside it. Ask FRIDAY to move toward a visible destination with a one-key limit. Record the app location before and after the key, the scope shown in review, the key count and the result in the receiving app. Repeat from another position where the correct direction differs. Check that ongoing playback alone earns zero visible results. Switch documents and press Stop during separate pending replies. Verify that neither run sends a key after the switch or Stop.

## Model-proposed steering rules

For a goal that may benefit from several verified moves between model decisions, type `/steer-policy 30 move along the visible path` or say “Steer with a rule for thirty moves along the visible path.” Review sharing for the specified window first. FRIDAY then shows the model's proposed repeat or cycle and asks for approval of that exact rule and move limit.

FRIDAY checks the same receiving document and the visible result of every key. After at most six keys, or when you ask a screen question, the model checks a fresh view. It may continue the approved rule or stop. A change to the approved view before the first key or a key with no visible response ends the run. Stop and replacement instructions cancel outstanding moves. Use ordinary steering for goals that need a new choice after each move, including precise stops or changing obstacles. A visible response alone cannot establish a legal or successful move.

## Method

The [WebKit receiver](../Benchmarks/WebKeys.swift) opens the public game in a new nonpersistent session. It accepts navigation to the game page only. Website content can still load third-party resources. The probe checks the foreground app, window, page URL and visible canvas. It waits for three stable comparisons before starting. The [driver](../Benchmarks/FirstRun.swift) enters one direction at a time into the regular Takeoff bar and submits it. The previous build exposed Send. The compact build expands Small via **Type a command** and uses the field’s advertised Accessibility confirm action for Return. Takeoff posts input. The receiver records its own arrow keydowns and compares rendered canvas samples in memory. It neither reads game state nor supplies commands to the game through JavaScript.

Timing starts immediately before scheduling the Accessibility submission. Report bar expansion and entry separately from submission to keydown. The observer samples the central 74% of the canvas at 96 × 96 in grayscale, excluding surrounding controls. A change requires more than 65 samples differing by over 18 levels after an arrow arrives. The driver checks the settled image again 450 ms later. It waits up to 1.1 seconds for first motion and reports a missing observation separately. The p95 is the nearest rank. Sampling and event dispatch contribute latency. Typing the request, live speech, microphone buffering, physical display scanout and choosing a move are outside this interval. Stabilization waits deliberately limit throughput.

For every trial the directions were left, up, right, down, left, up, left, down, right, up, left, down. Each fresh board started independently. The first two runs were independent review runs. All five reported no receiver focus loss during the monitored interval and closed normally. A passing driver exit requires exact key order and some measured board response. Inspect changes per key to assess game outcomes.

| Run | Typed keys | Visible changes | Keydown median | First change median | First change p95 |
|---|---:|---:|---:|---:|---:|
| 1 | 12/12 | 11/12 | 10 ms | 40 ms | 64 ms |
| 2 | 12/12 | 12/12 | 8 ms | 39 ms | 65 ms |
| 3 | 12/12 | 12/12 | 8 ms | 39.5 ms | 95 ms |
| 4 | 12/12 | 12/12 | 7.5 ms | 40 ms | 73 ms |
| 5 | 12/12 | 12/12 | 7.5 ms | 40.5 ms | 62 ms |

<details><summary>Timing samples in milliseconds, in direction order</summary>

| Run | Keydown | First observed change |
|---|---|---|
| 1 | 26, 9, 6, 28, 8, 9, 10, 10, 10, 11, 12, 9 | 64, 38, 38, 63, 40, 38, 40, —, 41, 38, 48, 39 |
| 2 | 22, 7, 5, 8, 9, 9, 3, 7, 9, 8, 4, 13 | 65, 39, 38, 39, 38, 42, 38, 40, 39, 41, 37, 49 |
| 3 | 23, 9, 5, 6, 49, 9, 8, 13, 8, 7, 6, 8 | 65, 39, 36, 41, 95, 38, 38, 52, 39, 39, 41, 40 |
| 4 | 28, 6, 5, 9, 7, 9, 6, 8, 10, 8, 7, 6 | 73, 38, 38, 39, 38, 40, 41, 40, 41, 44, 40, 40 |
| 5 | 20, 7, 12, 6, 5, 5, 8, 7, 10, 12, 7, 8 | 62, 39, 55, 38, 41, 38, 41, 59, 38, 40, 40, 41 |

</details>

## Failures and interpretation

Initial probes stopped before sending any commands on a redirect, a page with no text-based tiles and an unstable animation. An early synchronous driver completed two runs with 12/12 changes each, but an independent run stopped on the first direction with a focus warning and zero received keys. The specific cause was unobserved. The test window and the Accessibility driver share a process. Waiting on Send on the main thread can delay that window’s replies to Takeoff’s focus checks. A first revision moved Send off that thread, yielded 12/12 changes and reduced median key latency, but still waited for Send to return before measuring pixels. The final version also samples while Send is pending, and latches receiver focus loss. Only the five trials using that version are pooled above. The app executable stayed the same.

The [launch stream](https://www.youtube.com/watch?v=suIHOhNhgao&t=164s) measured spoken word end to visible movement. Its [timings and inferred move rates](Demonstrations.md) have different boundaries. This probe demonstrates typed manual directions. It does not establish voice accuracy, automatic strategy, legal-move throughput or parity with Skydive. A changed region establishes a visible response. Verifying a legal move requires separate evidence about the board.

## Reproduce

Use an idle desktop and a trusted regular build that already has screen and control access. Close other FRIDAY or Takeoff instances and disable cloud sharing and the microphone in advance. The host running the probe needs Accessibility access. Running this opt-in test contacts the external game website and temporarily brings its window forward. Never use it during permission setup. No downloads, credentials, accounts or game assets are needed in the checkout.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -O -parse-as-library -D WEB_KEYS -module-cache-path "$scratch/cache" \
  Benchmarks/FirstRun.swift Benchmarks/WebKeys.swift -o "$scratch/BoardCheck"
app="$PWD/build/FRIDAY.app"
codesign --verify --strict "$app"
"$scratch/BoardCheck" "$app" --web-arrows
```

To verify a previously reviewed binary, export `TAKEOFF_EXPECTED_SHA256` with its executable digest before running the driver. On loss of focus or a permission prompt, stop and inspect the result. Preserve failed runs. Keep trial files outside the repository.

## Scoring observed board moves

Run `python3 -B Tests/test-board-score.py` for synthetic tests or `python3 -B Benchmarks/board_score.py /path/to/trial.jsonl` on independent receiver observations. The existing grayscale change probe cannot supply tile values. Keep these receipts private and outside the checkout.

Use one JSON object per line on the same monotonic millisecond clock. Every record has `event` and `ms`. Start with `start` at instruction acceptance and set `source` to `receiver` or `synthetic`. Log every received keydown as `move` with its lowercase direction in `key` and visible `before` and `after` readings. Each reading has its own `ms`, a row-major 4×4 integer `board` (zero means empty), `stable`, `playing` and optional displayed `score`. Mark stable only after repeated matching reads and playing only while the same board accepts input. Use null for unreadable cells. Record an observed `stop` at cancellation onset when available. Finish with `end` and an independent cumulative `keydown_count`.

A valid move must slide and merge once per tile and add exactly one 2 or 4 in an empty cell, with matching score gains when available. A blocked direction counts as an eligible no-op only if another direction is legal and the unchanged active board is confirmed at least 250 ms later. Missing, overlapping, terminal, inconsistent or illegal results invalidate throughput. Rates count settled valid results in the full active interval and the [first 6.80 seconds, next 7.95 seconds and combined 14.75 seconds](Demonstrations.md) from acceptance. Short windows remain unscored. Stop needs five seconds of continued observation with no keydown at or after Stop. A pre-Stop key settling later earns no pre-Stop credit. These checks cannot authenticate the observer or establish autonomous play.

## Collecting live receiver evidence

The passive WebKit receiver opens the public board in its own nonpersistent window. Start the authorized FRIDAY build separately. The test window binds its document identity to the verified public URL. Reloads and focus changes invalidate the trial. The receiver counts delivered keydowns and timestamps the beginning and end of every snapshot request. It reads tile labels on-device after the run. The JSONL contains tile values and times. Image crops stay in memory.

Use an observed, square grid rectangle as fractions of the visible canvas, measured from the upper left. Include the tile gutters and choose an independently observed empty tile, numbered 0–15 left to right from the top row. Calibration needs two matching, readable observations. The receiver withholds results when a tile is ambiguous or a snapshot crosses a keydown.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -O -parse-as-library -D BOARD_RECEIVER \
  Benchmarks/{BoardReceiver,BoardReceipts,BoardTiles,WebKeys}.swift -o "$scratch/BoardReceiver"
"$scratch/BoardReceiver" --observe-board "$grid_x" "$grid_y" "$grid_width" "$grid_height" "$empty_cell" >"$scratch/trial.jsonl"
python3 -B Benchmarks/board_score.py "$scratch/trial.jsonl"
```

Keep the board focused. Use Ctrl–Shift–S to mark the observed start of the FRIDAY instruction and Ctrl–Shift–X to mark observed Stop. The marker records the operator’s timing. Compare it with independently recorded speech, task acceptance and cancellation before making latency claims. Ctrl–Shift–A aborts and preserves an incomplete receipt if recording began. The receiver observes up to 30 seconds of play. If Stop is marked, leave the board focused for the five-second hold. Focus loss, capture gaps, crop movement or excessive keydowns invalidate the trial. A missing Stop marker leaves only rate evidence. When the board stays identical after a key, this passive receiver leaves the outcome unresolved. Crediting an eligible no-op requires independent evidence that the game processed that key.

Run the separate Vision fixture with `--ocr` to check the on-device label reader. The fixtures use generated tiles. Coverage on the live receiver must be measured separately.
