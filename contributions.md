# Where FRIDAY needs help

Try this with a throwaway document. Ask FRIDAY to format a long list. While the first few lines are changing, say “Leave the heading alone. Actually, make the rest a numbered list.” Ask how much is left. Then say “Stop.”

Watch the document. Does work continue while you talk? Does the next edit reflect your correction? Does FRIDAY answer without losing its place? How much more text lands after you say Stop?

That’s the experience we want across Mac apps. **Full Skydive parity is still open.** This is the list of problems to work on. [CONTRIBUTING.md](CONTRIBUTING.md) covers setup, development principles and pull requests.

[Pick a problem](#pick-a-problem) · [Compare the timing](#compare-the-timing) · [Report a result](#report-a-result) · [Browse the acceptance tests](Docs/Acceptance.md)

## Pick a problem

Start with the first four if you want to improve how FRIDAY feels from one second to the next. Each item includes a way to tell whether a change helped. The examples are replaceable. Try a second app or layout that the implementation hasn’t seen.

### 01 · Keep working while listening and planning

**Partly working.** FRIDAY can take corrections during some actions. A slow model reply, a new instruction and a change on screen can all arrive in a different order.

- Give a six-second spoken request with a clear, reversible first step. In at least four of five trials, show the right first step before the speaker finishes. Check the final result in all five. Try an ambiguous first clause too. FRIDAY should wait for the detail that makes it safe.
- Delay a planning reply while a verified edit runs. Keep independent work moving. Correct one part by voice, then another by typing. Preserve the parts that still apply. After a correction takes effect, no superseded action should reach the app, even when the old reply arrives.
- Ask for a speed change halfway through a batch. Measure when the receiving app’s pace changes. A new speed label alone tells us very little.

Start with [Session](Sources/Session.swift), [planner context](Sources/PlannerContext.swift) and [overlap tests B3–B5](Docs/Interaction.md).

### 02 · Make clicks land in real apps

**Partly working.** The [Reflex clip](Benchmarks/Reflex/README.md) shows real button presses using local color tracking. A moving yellow dot is much easier to identify than the right handle on a crowded canvas. [Earlier editor trials](Docs/Status.md#drawing-through-the-command-bar) hit coordinate and selection problems.

- Give a goal in ordinary language. Let the model identify a control from the current view. Try a native app, a browser and a canvas with no useful accessibility labels. Verify the receiving app registered the intended click, double-click, drag, scroll, shortcut and text entry.
- Move the window off the screen origin, change scale, enter full screen and repeat on a second display. Put a second control with the same label nearby. Record wrong clicks, missed clicks and safe refusals separately.
- Move or cover the target between planning and input. Recheck the actual window and object before acting. A drawn pointer is useful feedback. Inspect the selection, field or saved file to prove what changed.

Start with [Drive](Sources/Drive.swift), [screen coordinates](Docs/Workspace.md), [selection](Docs/Selection.md) and [browser keys](Docs/WebKeys.md).

### 03 · Notice changes in video as they happen

**Partly working.** Screen capture runs locally. The connected planner sees selected images, up to four in a timed request. It can miss events between them.

- Play a local clip with two brief, randomly timed changes. During playback say “Go back to the one just before that.” Check the chosen frame against the clip’s known timeline. Vary the speaking speed, playback rate and timing of the changes.
- Repeat while a second window animates. Measure frame age at decision and dispatch, dropped changes, time to visible feedback and the error in the final playhead position. Discard stale observations when the window changes.
- Try to improve the result without sending extra personal content. Report CPU, memory, bytes shared and cost. Keep window-only requests scoped to that window and preserve the user’s sharing choice.

Start with [Sight](Sources/Sight.swift), [model requests](Sources/Router.swift), [timed questions](Docs/TaskQuestions.md) and [moving-window tests](Benchmarks/Motion.md).

### 04 · Hear corrections and Stop reliably

**Observed misses.** An [earlier microphone trial](Docs/Status.md#interruption-and-steering-follow-up) ended with the observer intervening. A quiet repeat showed Stopped 538 ms after the speaker finished. The receiver still changed during that interval. Test the current build with a live mic.

- Keep one listening session open. Mix rapid directions, repeated words, pauses, background speech and corrections. Include “type bus stop” and a separate, explicit “Stop.” Count dropped, repeated and unintended commands.
- Interrupt typing, a held drag, a pending model call and a review. Repeat with the button, two Escape presses, typed Stop and physical takeover. Release held keys and buttons. Check for late input for five seconds and again when the delayed reply arrives.
- Our targets are ≤100 ms from a direct or recognized stop and ≤500 ms from the end of a spoken stop. Record the last input, last visible change and idle indicator separately.

Start with [Voice](Sources/Voice.swift), [speech tests](Docs/Speech.md) and [C3–C7](Docs/Acceptance.md#feedback-takeover-and-cancellation).

### 05 · Answer out loud without losing the task

**New capability.** FRIDAY can display answers during some tasks. We want a two-way spoken conversation during work.

Ask “Which part are you changing?” during a long edit. The answer should describe the current state while the edit continues. Interrupt the answer with a correction. Stop speaking promptly, apply the correction once and keep listening. Check that speaker audio never becomes a command, that mute works and that sensitive text stays private. Measure time to the first audible word and to silence after interruption.

Start with [task questions](Sources/TaskQuestion.swift) and [voice input](Sources/Voice.swift). Treat spoken replies as a FRIDAY goal. The reference clips alone don’t establish the audio implementation.

### 06 · Finish long jobs across apps

**Open.** The general [screen planner](Sources/Session.swift) has a 12-turn loop. A turn can include several actions. Increasing the limit alone won’t help FRIDAY remember which parts succeeded.

Try a ten-minute job with at least 30 verifiable steps across three apps. Collect data from disposable local files, update a chart, revise a draft and export a copy. Introduce a delayed dialog, a failed step and two corrections. Switch to a side question and return.

Check the final files against the revised request. Preserve earlier work, retry only when the previous outcome is known, and ask before repeating an uncertain side effect. Show what remains when the budget expires. Verify that resuming after review causes no duplicate edits or exports.

Start with [navigation](Docs/Navigation.md), [draft revision](Docs/DraftRevision.md) and [207 candidate workflows](Benchmarks/Workflows/README.md).

### 07 · Move from guided actions to independent work

**Needs live evidence.** The demo used supplied directions and diagram syntax. The operator handled file dialogs. The movie export used a local media tool. Here are harder tests for the general assistant.

| Task | Give FRIDAY only the goal | Verify independently |
| --- | --- | --- |
| Changing board | Start with spoken directions, then hand over play. Change pace and take back control. | Use a new layout. Check legal moves, board progress, repeated states and when the last key landed. |
| Drawing | Describe a diagram, add a branch while it grows, move one object and undo just that move. | Reopen the canvas. Check individual objects, connectors, labels and untouched neighbors. |
| Video editing | Find a moment by sight, adjust a cut and change one effect in an editor. Correct the choice midway. | Inspect the timeline, play the exported file, check audio sync and compare the source with the original. |
| Guidance | Ask where a control is, then ask to use it. Move the window and restyle the note. | The arrow stays on target, feedback updates as the screen changes and no edit occurs until requested. |

See [board steering](Sources/ArrowLoop.swift), [drawing](Docs/Drawings.md), [movie export](Sources/MovieTrim.swift) and [overlays](Sources/Overlay.swift).

### 08 · Keep the user in control on a second Mac

**Release work.** Test a [signed download](Docs/Distribution.md), a first launch with partial permissions and an [upgrade](Docs/Updates.md). Check actual screen capture, event delivery and microphone use on that copy. Keep Stop visible on every display. After a permission is withdrawn, verify that the associated operation stops.

Use a local counter for send or delete actions. Cancel, approve once, change the destination and try to reuse an old approval. Only the unchanged, approved action should increment the counter. Check that instructions inside a document cannot redirect the task. Keep secure fields, private accounts and other people’s data out of trials.

## Compare the timing

The [launch footage](Docs/Demonstrations.md) and [grid measurements](Docs/OfficialMeasurements.md) give us a few observable reference points. They don’t tell us the model’s internal latency.

| Reference | What to measure in FRIDAY |
| --- | --- |
| [Browser opens during speech](https://www.youtube.com/watch?v=suIHOhNhgao&t=207s), about 2.1 seconds before the speaker finishes | First correct visible action relative to the end of speech. Keep negative times. |
| [Board directions](https://www.youtube.com/watch?v=suIHOhNhgao&t=164s), median 143–238 ms across two audio encodings | End of each direction to visible movement. Include ignored, repeated and impossible moves. |
| [60-second grid](Benchmarks/Grid.md), 210 hits at 276 ms mean reaction on Default and 322 at 178 ms on Fastest | Run three full minutes per mode as separate trials. Report hits, misses, reaction time and intervals between hits. Keep local tracking and model-led clicking separate. |

For a slow response, separate speech recognition, waiting for a fresh frame, image encoding, model response, input dispatch and the receiving app’s redraw. Measure the first useful text or pointer update and the largest gap between visible updates. A fast model can still leave a user staring at a frozen screen. Test a slow connection while the document scrolls.

For general tasks, time the first useful change, successful steps per second, the longest unexplained pause and completion. Compare the same task before and after the patch. Keep cold starts separate. Report the median, p95 and sample count alongside failures. Five short runs are a starting point. A cut in a video leaves the elapsed time unknown.

## Report a result

1. Pick an item above and check for overlapping work. Follow the [contribution guide](CONTRIBUTING.md). Run `./Tests/test-offline.sh` for local checks. Use the [supervised test guide](Benchmarks/README.md) for live work.
2. Reproduce the problem with disposable data. Change one thing and try an unfamiliar variation. Keep the harness thin. Improve a reusable tool, the observation or the model’s decision. Keep fixture answers, coordinates and demo scripts out of the app.
3. Include the following in your issue or pull request. Keep raw recordings, transcripts, personal details, logs and keys off GitHub.

```text
Item and goal
Build, macOS, app, display scale
Input (live mic, typed, replay) and route (local or model)
Starting state and interruption
Expected result and observed receiving-app state
Attempts, successes, misses, late actions and timings
Second app or layout, remaining failures and untested cases
```

A small reproducible failure is a useful contribution. Mark a capability verified only after an independent run on a real app. Keep the wider [acceptance matrix](Docs/Acceptance.md) open until the evidence covers it.
