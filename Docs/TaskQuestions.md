# Questions during a task

## Ask about one window while idle

With **Connect FRIDAY** already enabled, focus the app you want to inspect. Type `/window Which item is selected?` in FRIDAY. This sends the question and one image of the focused window to the configured OpenRouter model. The full window can include private text. Close sensitive content first. The request excludes other windows, the desktop and previous conversation. The answer is read-only and clears automatically. Stop cancels any remaining work. Information already sent cannot be recalled.

This command requires typing, screen capture and Accessibility. A missing, moved or ambiguous window can prevent an answer. An unavailable window never triggers a desktop request. Use `/status` for local progress. While another task is running, use `/ask` instead. An idle `/ask` starts no request.

## During a desktop task

If a slash command is unrecognized, FRIDAY asks you to check the spelling and spacing before proceeding. It does not turn that command into a general desktop plan. A slash inside a normal instruction, such as a URL or text to type, remains part of that instruction.

When macOS starts capturing a single window it can add an accessory over that window’s title-bar buttons. Only after the initial window check and stream binding, FRIDAY can recognize one nonmodal accessory in that region. It verifies the same owner, the button and dialog hierarchy, absence of a document and the live geometry of the standard window controls. A focus ring can extend beyond the panel but must stay inside the same control area. The independent stream excludes child windows. This exception grants no input and never permits a fallback to the desktop.

Use the normal typing bar or regular voice mode while a desktop task is running.

An explicit `/ask` or “screen question” stays on the question path even when it follows “please” or “keep going.” At idle it cannot start an ordinary desktop plan. If FRIDAY cannot parse the separator it declines the question. A direct Stop or microphone instruction following the cue still takes priority. Quoted control names are part of the question.

| Purpose | Type | Say |
| --- | --- | --- |
| Local progress | `/status` | “Task status”, “What’s happening?” or “What are you working on?” |
| Ask about the visible window | `/ask Which section is selected?` | “Screen question, which section is selected?” |

During a task you can also say “While you work, which tab is active?” or type “Keep going. What changed?” The request to continue distinguishes a parallel question from new instructions. This uses the same focused-window sharing, read-only answer path and Stop behavior as `/ask`. Avoid including sensitive content. Use a separate instruction to redirect the task.

A direct question about visible state can start with “Is”, “Has” or “Did”. For example, “While you work, has the number changed?” asks alongside the current task. With sequence sharing on, “Keep going. Watch for three seconds. Did the line move?” asks about a timed observation. A separate Stop clause takes priority, including after `/ask` or “Screen question”. “While you work, stop listening” mutes voice and leaves the task running. Quoted labels, decimal points and periods within host names stay part of the question. Speech can omit punctuation. A list of bare command names separated by commas can be interpreted as a command. Quote the label when typing. For a reliable interruption, say “Stop” on its own or use the red Stop button. Instructions such as “Would you open another window?” can redirect the task.

A question introduced with “While you work” or “Keep going” can arrive just after the task finishes. FRIDAY then reports that no action is running. It keeps the question local and sends no new image. A separate instruction, such as “Then click the second item,” can still start new work.

Local progress includes elapsed time, the current activity and completed steps. It works while Takeoff waits for a plan. A short answer appears separately from the main task and clears automatically. Ordinary instructions can still replace the task. Stop cancels both. A new screen question replaces the previous question. You can ask for progress during a pending screen question without canceling it. The progress summary gives way to the requested answer when it arrives. A review or app picker takes priority.

A screen question requires existing DeepSeek screen sharing, screen capture and Accessibility access. An ordinary question sends the question and one image from a separate capture of the focused window to the configured OpenRouter model. Snapshots, timed questions and change questions all require a matching process, window number, size and position. A browser page exposed through Accessibility is bound to the question as well. A tab change or loss of that page identity cancels the question. FRIDAY excludes child windows and never substitutes the display if the separate capture is unavailable.

Keep the window completely on the selected display and unobstructed. A popup can cancel the question. For each overlapping surface, FRIDAY checks whether Accessibility still reaches the focused window at the center of the overlap. A transparent or noninteractive overlay can pass this check. The isolated stream excludes that overlay, so the answer can refer to content behind it. Another document with the same size, position and owner can make the window ambiguous. The ownership checks run periodically and before submission. A brief popup can fall between checks. Content inside the target window, including new edits and embedded views, can be shared. This restriction applies to the parallel question. The original task can still share the selected display if it uses the desktop planner. Both count toward the session request and spending limits. Already transmitted bytes cannot be recalled.

The answer starts with the snapshot’s time relative to the beginning of the task. It describes that instant. Typing, animation and updated pixels in the same window can continue during the request. The answer does not update automatically. Each question makes at most one request.

### While FRIDAY steers a changing window

After approving a bounded steering run, use `/ask` or say “Screen question” followed by one short question about the current view in normal voice mode. Directions mode can take the same cue, but its shorter pauses can split the question. FRIDAY includes the latest question in an upcoming steering request. The original approval still governs the window, number of images and move limit. The question uses just that one image. Questions that require a separate watch sequence need an ordinary task or an idle window inspection. A replacement question suppresses the older answer. Stop or a detected loss of the approved target cancels both the steering and readout.

If the scene changes during that reply, FRIDAY discards the old action and observes again. A complete answer may still appear with the original snapshot time if the same approved window and document remain focused. A newer question, Stop or loss of that scope suppresses it. FRIDAY never adds the same question to the replacement request.

These cases are covered with synthetic frames and responses. The timing and accuracy of a connected run still need a supervised live check.

### Check the capture boundary

Run `./Tests/test-task-question.sh` for generated buffers, overlapping windows, document substitutions and late occlusion. In a supervised desktop trial, use a disposable document on one display and a different throwaway document in another app. Keep outside content private. During local typing, ask a question about the first document, then place a floating control over a corner while the document remains focused. A clean trial should issue one request. A covered trial should issue none. Repeat with a timed watch, document replacement and Stop. Check the request count separately from the answer and confirm typing continues in the original document until interrupted. Run any test involving transmission only with permission to share the disposable window.

## Watch a moving scene

For playback, scrolling or another view that keeps moving, choose **Connect FRIDAY** after checking the key in **Settings → OpenRouter**. During a task use `/ask Watch this video for three seconds. Which way did the object move?` or say “Screen question, watch for three seconds and describe the motion.” The main task keeps working. Stop ends both tasks. A bare watch instruction starts a new task and can replace the previous one.

Timed observation covers 1 to 30 seconds. Use digits or say one through ten. The four samples target the beginning, one third, two thirds and end of the requested interval. To avoid sampling a loop at the same position every time, Takeoff looks for one more display update at the third view, up to 80 ms past its target. This does not add a fifth image or delay a final-only request. Each caption gives the actual sample time. Idle confirmations can show the same picture again. A capture more than 160 ms behind a target is too late for that sample. Missed intervals, invalid access, a moved window, a replaced document or a focus change can prevent a response. A new question or Stop discards the pending observation. Anything sent before cancellation may still be billed.

On December 16, a generated 24/30 fps target completed 0 to 9 turns over 1, 3 or 5 seconds. With equal spacing, 95/108 loops synchronized to the thirds looked stationary. With the offset, all 108 showed two positions. All 360 moving cases showed movement and all 36 static controls remained still. From the requested end to sampler return, median and p95 were 21 and 56 ms. These are buffer tests, not live playback or answer timings. Four samples still cannot reliably show direction or every change: a two-frame loop looked stationary when every selected frame was even.

`./Tests/test-task-question.sh` exercises periodic updates, shifted timestamps, a slow validation on a 6 fps source, transient geometry changes and single-image limits. “Share a single screenshot” and “Only share the last snapshot” previously allowed a sequence. Both now limit sharing to the final image, including when sequence sharing is enabled.

The sampler checks the time after reading the latest frame. A display update can arrive while the reader is waiting for the capture lock. In `./Tests/test-task-question.sh` the synthetic producer publishes during the read. An independent comparison repeated two conditions four times each. The first published a new frame during the read. The second delayed the read by 4 ms and returned a frame timestamped 3 ms before the return. Both scenarios improved from zero to four successful intervals out of four. Baseline playback passed four times on both versions. Future and stale frames still failed all eight attempts, as required. This measures scheduling with generated buffers, without provider or desktop latency.

The parallel question sends four focused-window crops in one request. A standalone desktop plan can send the selected display and request more observations. For a single image, try `Watch for one second. Share only the final image.` This waits through the interval and sends just the last image. For a standalone plan, an explicit one-image request also blocks a second observation, a planner retry and parallel screen questions until that instruction ends. Local status remains available. A new instruction starts a new task. The limit on an `/ask` question applies only to that question. Use Settings to turn off visual sharing entirely. Never include sensitive windows. A brief event between samples can be invisible and a model can mistake the order or direction. The observations contain no audio.

An isolated `./Tests/test-task-question.sh` run sampled a one-second sequence at 0, 334, 674 and 1,006 ms while a separate task took 116 steps. It checked idle frames, latest-only disclosure, disabled sharing, late and missing frames, an invalid duration, geometry changes, focus loss and cancellation. That test uses generated buffers. It does not establish real playback or model accuracy.

The [moving-window benchmark](../Benchmarks/Motion.md) checks direction, ongoing edits, local progress, Stop, redirection, document changes and both sharing limits in a real AppKit window. It separates local measurements from provider tests.

When a dispatched question fails, Takeoff shows a short connection, timeout or unusable-answer notice only if the original window and sharing checks still pass. It leaves the main action alone and makes no automatic retry. Cancellation, revocation and focus changes can clear the answer silently.

## Ask about changes

During a task, try `/ask Watch for two changes to the percentage in the upper right. What was the first new value?` In regular voice mode, begin with “Screen question” instead of `/ask`. A watch starts when you ask. The counter shows how many changes Takeoff detected.

To compare changes, choose **Connect FRIDAY** after checking the key in **Settings → OpenRouter**. Without this permission, FRIDAY asks you to connect and sends nothing for the comparison. With permission it sends at most four window crops in one request. Longer sequences retain the initial view and the last three changes, so earlier changes can be missing. To share only the last view, ask for the final value. Naming an area narrows detection. The image still includes the visible window, including any new text entered during the task. A rapid change or unrelated movement can interfere. Use a window without sensitive content.

When work finishes successfully, a screen question already sent keeps its original response deadline. A single view has six seconds from dispatch and multiple views have nine. FRIDAY allows another half second for final checks. The answer stays readable for up to 5.5 seconds from its appearance. The Stop control remains available. No new capture for the question or new request can start in this interval. Local progress and unsent requests expire when work finishes.

Takeoff cancels the answer when work fails, stops or is replaced, the selected window moves, focus changes, an approval is needed or sharing is disabled. A missing fresh frame, network issue or unsafe response can also prevent an answer. A question cannot approve a step or send input. Use ordinary steering to direct an action.

Run `./Tests/test-task-question.sh` for the isolated synthetic tests. They use generated pixels, simulated actions and a fake response stream. For a supervised check use an unsaved disposable document, watch progress during a long action, then ask about a stable view while work is pending. Check Stop, ordinary steering, loss of focus and changing content before trusting the answer. Measure live recognition, network and rendering separately.

### Offline evidence on December 16

The controlled task advanced through 48 simulated action steps while a response was suspended. A changed region in the image during inference and another update after completion preserved the single timestamped answer. Only one crop was sent to the fake provider. A secure-field change hid the answer. Separate suspended trials canceled on Stop and replacement within 1 ms and on the next periodic check after a simulated secure field or permission change in 234–238 ms. Repeated cancellation and a delayed obsolete callback left the latest request intact. These are component timings. The following live check used a separate test bundle.

## Typing during a screen question

An independent run on December 16 used a disposable AppKit text view and a synthetic changing code. It measured changes in the receiving app, limited image sharing to the generated window and checked the visible answer separately. All four cases passed.

| Case | Evidence |
| --- | --- |
| Local progress with sharing off | All 139 intended characters arrived. The status and disabled-sharing notice appeared with zero requests. |
| Ask while typing | The code changed 7 ms after the image went out. During the 986 ms until cost receipt, 13 edits arrived. Four samples showed the timestamped original code. Another 101 edits arrived after the first sample showing the answer. All 279 characters matched. |
| Replace the task mid-request | The new request took over 224 ms after image dispatch. All 17 replacement characters matched. No stale edits or answer appeared. |
| Stop mid-request | Stop 221 ms after dispatch canceled in 9 ms. No edits followed in the next 5.87 seconds. No obsolete answer appeared in four checks. |

The three screen questions each sent one image. The completed request reported $0.0005922. Neither interrupted request supplied a final receipt. The local meter cannot establish the total charge. This test does not cover microphone input, real user documents or a distribution build.

## Concurrent observation in a live editor

An independent December 16 run used the testing build, a separate disposable AppKit editor, generated text and three randomized changes to one value. Eight cases passed. The receiver saw exactly 163 edits and all 326 characters in each successful answer trial. Independent samples of the visible answer agreed with the receiver. Detection across nine changes took 101 ms median (77–127 ms). The longest gap between edits was 143 ms.

| Requested value | Images | Last change to dispatch | Edits awaiting receipt | First sample with correct answer after change |
| --- | ---: | ---: | ---: | ---: |
| First change | 4 | 154 ms | 20 | 2.42 s |
| Second change | 4 | 195 ms | 27 | 3.11 s |
| Latest only | 1 | 192 ms | 15 | 2.09 s |

These samples bound visibility approximately. They do not measure the first rendered frame. The three calls reported $0.002173456 in total. Five additional cases sent nothing. Sharing off and sequence off showed the expected notices. A status request replaced the question without interrupting typing. A new command replaced the task and left exactly the intended text. Stop after one change canceled in 10.56 ms from the handler and the editor received no further input over 4.96 seconds.

### Reproduce the trial

Use the [development setup](../Benchmarks/README.md) with a dedicated testing bundle and a disposable, idle desktop. The runner needs effective screen and input access. Use an already configured OpenRouter account and agree to share generated images for the model cases. The testing app captures one synthetic window. The ordinary app uses a rectangle of the display and can include overlapping content. Use a main display large enough for both the fixture and the label. From the checkout root, choose a new folder for each run.

```sh
case_name=first
dest="$(mktemp -d)"
python3 -B Benchmarks/temporal_question.py "$case_name" > "$dest/input.json"
python3 -B Benchmarks/run.py "$dest/input.json" "$dest/run" --change 3.50,4.69,6.14 --proof-right
python3 -B Benchmarks/temporal_question.py "$case_name" --score "$dest/run"
```

Each case starts an ordinary synthetic typing instruction. `first` asks for the first changed number and `second` asks for the second using typed “Screen question” syntax. `latest` requests just the last value with sequence sharing disabled. None of these exercises speech recognition. The observed display numbers are selected by the receiver after the scenario has been generated. `private` disables cloud sharing. `nosequence` enables single-image sharing but withholds sequence sharing. The latter two should display a sharing notice and request no images. `stop`, `supersede`, and `replacement` interrupt after one observed change. They should issue no model request, with no answer published after cancellation. Supersession is an in-progress status request, replacement submits Select All followed by a short new command.

A trace pass checks receiver text, actual text mutations while values changed, the request's image count, request timing, edits while inference was outstanding, and cancellation or interruption where applicable. Verify the visible response separately. For the successful answers, compare **Change 3 at +N.Ns** and its digits in the scoped proof samples with the corresponding first, second or third `code` entry in `truth.jsonl`. Inspect intermediate samples for the status and visible progress. Check that the initial typing continues and no answer is copied into the document. For the other cases verify the expected notice, stopped state or replacement and the absence of a stale answer. Software samples bound visibility and cannot establish the exact display onset.

Keep generated traces and images private. The original operator also monitored foreground ownership, the keyboard target, display activity and executable identity independently. The portable scorer checks the event evidence and leaves visible answer correctness to the operator. This result covers typed questions during local typing. It does not establish concurrent visual planning, microphone performance or behavior in unrelated apps.

## Fast typing and delayed answers

On December 16 the original snapshot test sometimes waited for a screenshot newer than every keystroke. In an isolated test with continuous input and delayed frames, that prevented all 39 requests. Binding the lower time limit once at the question recovered 39/39. The frame still needs a known presentation time, a recent confirmation and the original window. Synthetic watch tests also rejected 36 expired observations and 18 undated baselines. A screen change may become visible long after it happened. Do not read the timestamp as an exact time of the change.

The original answer in a long native typing run disappeared about 0.26 seconds after the model receipt. A separate test build with the bounded answer lifetime (executable SHA-256 beginning `ea21d354b7b0`) produced the following results on the same Mac. These are synthetic app-window trials with the selected DeepSeek model. No user document, microphone or distribution build was involved.

| Condition | Outcome |
| --- | --- |
| Fast typing | Exactly 4,805 characters in 267 edits. One crop went out 137 ms after the scheduled question. The receiver observed 190 edits while waiting for the receipt, which came 992 ms after completion. The correct timestamped answer appeared in samples at 4.72 and 5.26 seconds. |
| Replace while waiting | **Strict failure.** A previously dispatched edit arrived 3.86 ms after replacement acceptance. The replacement reached the receiver after 54 ms. The final draft matched and the old answer did not appear. |
| Stop while typing | **1/5 strict passes.** No new text was posted after the handler began. Four runs still delivered one edit each 0.17, 2.23, 7.88 and 2.29 ms after entry. All five handlers returned within 9.35 ms. No answer appeared. |
| Stop after typing | All 4,805 characters arrived. A sample showed the correct answer. Stop cleared it in the following samples. The handler took 10.79 ms. |
| Sharing disabled | The editor received all 4,805 characters. A local notice appeared. Zero requests. |

The two completed requests reported $0.000328346 combined. The six interrupted requests had no receipts. A late edit counts as a failure even if macOS queued its input before Stop. The stricter scorers use the recorded handler entry. For earlier logs without this timestamp some scorers estimate entry from the log and cancellation duration. Receiver times, handler times and scheduled screenshot times measure different events.

### Repeat one case

Use an idle, supervised Mac with the [testing build](../Benchmarks/README.md) and an empty disposable editor. The local guard checks existing access and exits if the Mac is busy. Do not grant access during a test. The default below is offline. Select `fast`, `steer`, `stop` or `dismiss` only with explicit permission to send one generated window crop to the configured provider. Scoped samples stay in the private trial directory.

```sh
case_name=offline
dest="$(mktemp -d)"
swiftc -O Benchmarks/Notebook.swift -o "$dest/Takeoff Notebook"
swiftc -parse-as-library Benchmarks/EditorGuard.swift -o "$dest/EditorGuard"
python3 -B Benchmarks/snapshot_question.py "$case_name" > "$dest/cue.json"
PYTHONPATH=Benchmarks python3 -B -c 'from _trial import check_editor, TEST_APP; import sys; check_editor(TEST_APP, sys.argv[1])' "$dest/EditorGuard" &&
python3 -B Benchmarks/run.py "$dest/cue.json" "$dest/run" --proof-right --change 0.48,5.49 \
  --fixture "$dest/Takeoff Notebook" --operator "$dest/EditorGuard" &&
python3 -B Benchmarks/snapshot_question.py "$case_name" --score "$dest/run"
```

The scorer checks local Vision OCR, overlay state and independent receiver events. It expects a display large enough for the fixture and overlay. Missing or unreadable evidence fails the check. The Stop event invokes the bar's button handler directly. It does not measure physical mouse response.
### Spoken questions and typed corrections during a write

Use the [guarded editor setup](../Benchmarks/README.md#native-and-browser-text-entry) with the disposable Notebook, passive EditorGuard and a separate trusted testing bundle. The Mac must already have US English dictation, Samantha and FFmpeg available. These replay tests do not need the microphone or an online model. Use a clear authorized desktop, leave the mouse and keyboard idle for 20 seconds and stop if a permission prompt appears.

```sh
python3 -B Benchmarks/interleaved.py question "$edit_trial/spoken-question" \
  --app ./build-tests/Takeoff.app --fixture "$edit_trial/Takeoff Notebook" \
  --operator "$edit_trial/EditorGuard"
python3 -B Benchmarks/interleaved.py revision "$edit_trial/spoken-revision" \
  --app ./build-tests/Takeoff.app --fixture "$edit_trial/Takeoff Notebook" \
  --operator "$edit_trial/EditorGuard"
```

The question case asks for progress by voice, steers a draft by typing and says Stop. The revision case types a status request, asks aloud for a format change and types Stop. Both play a generated file silently at its original speed. A later inert utterance tests cancellation. The trial uses Deliberate pace to keep work under way. It checks the independent receiver for exact prefixes before and after steering, preserved heading, unique key pairs, no late changes, no send and no focus loss. It requires edits during speech, advancing capture near three receiver changes, a visible answer during the first task and no stale answer afterward. Spoken Stop must complete within 500 ms of the phrase ending. Replay and receiver records must remain private.

The 125 ms samples read the app's question visibility flag. They do not measure display scanout or prove that the model understood the changing values. The spoken intervals use audio energy above one percent of full scale in 10 ms windows. Omitting the three named options scores an existing local run without launching anything.

On December 16, both trials passed once on the separate macOS test executable with SHA-256 starting `ea21d354b7b0`. The receiver recorded 390 key events in 195 down and up pairs. Both trials recorded three changes in the synthetic code with advancing frame counts, no late dispatch or input after cancellation began, no send and no provider request.

| Measurement | Spoken question and spoken Stop | Spoken correction and typed Stop |
| --- | ---: | ---: |
| Editor changes during first spoken phrase | 18 | 21 |
| Editor changes between visible answer samples | 15 | 36 |
| First sample showing progress | 380 ms after speech ended | 106 ms after scheduled typed request |
| First revised edit after correction acceptance | 92 ms | 81 ms |
| Longest gap between edits | 138 ms | 105 ms |
| Stop handler duration | 12.0 ms | 9.6 ms |
| Time monitored after cancellation began | 5.15 s | 5.41 s |

The spoken correction reached the receiver 390 ms after speech ended. Spoken Stop completed 304 ms after the phrase ended. Typing continued through the phrase and the last edit arrived 271 ms after speech ended. File replay exercises the installed speech pipeline. Microphone conditions, other editors, model inference, speed parity and reliability across repeated runs remain unverified by these two trials.

For a transfer check, keep the same guarded setup and add `--transfer`. This changes the draft to a multilingual cycling itinerary and moves the receiver updates to 2.82, 3.97 and 6.05 seconds. The English speech cues and pass conditions stay the same. Use the same flag when scoring.

```sh
python3 -B Benchmarks/interleaved.py revision "$edit_trial/transfer-revision" --transfer \
  --app ./build-tests/Takeoff.app --fixture "$edit_trial/Takeoff Notebook" \
  --operator "$edit_trial/EditorGuard"
python3 -B Benchmarks/interleaved.py revision "$edit_trial/transfer-revision" --transfer
```

An independent December 16 trial on test executable `97c7ea8cc028` used this input with a French title, emoji and Japanese and English list text. Notebook received 94 edits, including 21 during the correction and 35 between progress samples. The correction reached the editor 417 ms after the spoken phrase ended. Typed Stop took 8.62 ms from handler entry, followed by 5.41 seconds without further input. The original spoken-question trial on this build had 101 edits and completed spoken Stop 315 ms after the phrase ended. Both used silent file replay. Neither trial assessed multilingual speech recognition.

## Asking about a changing screen while speaking and editing

The [combined trial](../Benchmarks/README.md#speech-during-typing-and-a-paid-screen-question) starts a long draft in a disposable AppKit editor. A random number changes twice. In one direction Takeoff hears the question and the bar requests slower typing midway through it. In the other the bar asks the question and Takeoff hears the pace change. A second spoken command stops both. The test uses real on-device recognition of synthesized audio, process-directed keyboard events, a single cropped window sent by the app to DeepSeek and local OCR of the answer and the editor. The ordinary microphone, physical typing and an unrestricted planner are outside this test.

In an earlier version, 125 of 125 posts after a slowdown still had the original width. The next version switched from eight to two UTF-16 units for every subsequent post, but one typed-question trial still delivered a two-character edit 3.785 ms after Stop began. The event had been posted 1.692 ms before the handler. Retain this strict failure. The application now defers new keyboard input while speech has an unresolved task-stop reading. Mute and unrelated speech are excluded. A withdrawn reading requires a new focus check. The check never delays key releases. Separate synthetic callbacks verified withdrawal and cancellation.

Another reviewer tested `e40a64d3f0d8` on December 16. Both trials passed. No provisional hold occurred during either Stop, so those passes cannot be attributed to the new hold.

| Measured by independent receiver or screenshot | Spoken question | Typed question |
|---|---:|---:|
| Characters and edits received | 1,466 in 277 | 1,240 in 200 |
| Edits during first speech / request to receipt / sampled answer | 127 / 21 / 39 | 24 / 36 / 57 |
| Longest gap between edits | 103 ms | 109 ms |
| Dispatch after speech end or scheduled typed question | 415 ms | 87 ms |
| First sample with answer / first OCR confirmation from same origin | 2,297 / 2,426 ms | 1,168 / 1,795 ms |
| Correct timestamped OCR samples | 3 | 5 |
| Stop from acoustic end / handler duration | 307 / 11.96 ms | 307 / 11.21 ms |
| Last edit relative to handler entry | −23.88 ms | −71.74 ms |
| Subsequent quiet observation | 5,678 ms | 6,035 ms |

The two receipts totaled $0.000584088. Each trial saw all three display values and identified the middle value after it had changed again. This measures a timestamped answer. It does not show continuous audio and desktop video reaching the model. The first visible sample and first OCR result are upper bounds on when the first pixel appeared.

Use `spoken-continue` or `typed-continue` in place of `spoken` or `typed` in the [concurrent question test](../Benchmarks/README.md) to exercise explicit continuation in a sentence. Each live trial shares one generated editor crop.

The first independent runs with those instructions on `snapshot-081` used a generated editor and silent speech replay. The answers referred to the correct earlier value. Slower typing changed both the batch size and the median interval between edits, from eight units every 25 ms to two units every 80 ms.

| Measurement | Spoken continuation | Typed continuation |
|---|---:|---:|
| Characters and edits received | 1,460 in 274 | 1,192 in 194 |
| Edits during speech / inference / sampled answer | 128 / 22 / 40 | 24 / 45 / 40 |
| Dispatch after voice ended or typed submission was scheduled | 422 ms | 106 ms |
| First sampled answer / OCR confirmation | 2,271 / 2,503 ms | 2,291 / 2,445 ms |
| Correct timestamped OCR samples | 3 | 4 |
| Last edit after Stop audio ended | 290 ms | 228 ms |
| Stop completion after audio ended / handler duration | 306 / 10.85 ms | 308 / 10.60 ms |
| Edits after handler entry | 0 | 0 |

Both receivers stayed quiet for at least 5.7 seconds after cancellation. No provisional hold occurred. These measurements include speech recognition delay. They do not imply the app stops at sound onset. The two receipts totaled $0.000585112.

### Checking progress during inference

Add `--progress` to both the live command and the scoring command for `spoken-continue` or `typed-continue`. The extra typed question asks what Takeoff is doing. The scorer requires one local progress event after the model request and before the receipt. OCR must find a progress summary in that interval and the correct timestamped answer later. The action must keep advancing. No second image request is permitted.

An earlier build sent this progress question into the ordinary desktop planner during a selection review. An isolated offline guard stopped the request before transmission. Explicit progress questions addressed to Takeoff now stay local even if the task has just ended. An unrelated question about a visible subject still follows its ordinary route.

The first scheduled check in the spoken case arrived before the final transcript. The replay refused the unexpected order without making a request. A later schedule used the same app with 570 ms more time before that check. The two successful trials below used executable `7b8770b7cad0` with generated speech, a disposable editor and one crop each.

| Measured event | Spoken screen question | Typed screen question |
|---|---:|---:|
| Local status after request dispatch | 412 ms | 208 ms |
| Edits during speech / inference | 130 / 25 | 23 / 33 |
| Edits after local status before receipt | 20 | 25 |
| First timestamped answer confirmed by OCR | 2,617 ms | 1,803 ms |
| Last edit after end of spoken Stop | 215 ms | 291 ms |
| Stop completion from speech end / handler time | 303 / 10.32 ms | 315 / 14.38 ms |
| Later input over at least 5.87 s | None | None |

The receipts totaled $0.000585112. OCR times are upper bounds from the question’s audio end or scheduled typed submission. The progress message can also occupy the answer overlay. Visibility of that overlay alone does not prove an answer.

### Progress after the action finishes

A local progress question now preserves an outstanding screen answer when the action finishes. It leaves a visible answer in place. Stop, manual takeover, a replacement action, a stale window and the existing deadline still cancel the question.

Run `./Tests/test-workspace.sh` for an offscreen regression using the real session and a delayed synthetic answer. An independent trial used seven phrases through typed input and the final transcript callback, before completion, after completion and after display. Previously all 14 pending answers at completion were lost and six of those checks started new actions. The driver canceled the actions before dispatch. The revised trial delivered each answer once across all 42 cases without starting a new action. This tests callback ordering. Live screen, voice and provider latency still need a combined retest.

## Questions during drawing

A text-only drawing reports local progress without sending an image. The app explains that restriction if asked to read the screen during generation. A separate canvas stroke operation may use the screen. An answer already requested during successful strokes can finish under the usual focus and timeout checks. Stop or a new action cancels it. Test the entire interaction on a disposable canvas before relying on it.

## Reading visible answers

The overlay exposes the main answer and a concurrent reply as separate read-only text elements for macOS accessibility clients. If a long answer overflows, the drawn excerpt and the exposed text share one layout. Resizing can reveal more of the original. Replacing or dismissing an answer invalidates its old text element. The overlay creates no new text field and never moves keyboard focus to the reply.

Run `./Tests/test-task-question.sh` to exercise the view without a display. The tests cover multiple answers, replacement, dismissal, visibility and read-only access. Live VoiceOver navigation still needs a check with the overlay shown over a real document.
