# Local speech checks

## Stop while a spelling is pending

In normal voice mode, a complete interruption such as “While you work, stop now” can take priority over an earlier app name or text command that is waiting for another spelling. It must be a final reading that accounts for the current spoken phrase, after the earlier final. Overlapping finals, conflicting prefixes and speech from before a typed takeover keep the normal arbitration path. The [decision tests](../Tests/VoiceDecisions.swift) inject callback ordering. Measure delivery separately with a real microphone.

The mute decision keeps the recognized end of each confirmed “stop listening”, even if earlier speech is still buffered. A clipped rereading of that audio cannot stop desktop work. A separate final Stop remains eligible when its range starts after the mute. A distinct Stop whose reported time range overlaps the mute can still be missed. The current tests compare callback ordering in both listening modes.

## Handing off from manual directions

When Directions mode is listening, a complete spoken request such as “Steer for three moves toward the marker” can end the manual direction queue and open a new steering review. The approved window and move limit still apply. The app listens for a complete primary result and rejects conflicting evidence. A numeral and its equivalent spoken spelling are accepted only as the move limit. Quoted speech, conflicting goals, missing words and expired audio cannot start a handoff. A request can also begin “Take over for” when it states a specific destination and move limit.

Run ./Tests/test-steering-voice.sh to compare ordinary and Directions recognition using 20 synthetic local file trials. It includes a difficult valid utterance, negated and out-of-range limits, and Stop in each mode. The script exits with a failure when any example misses. On snapshot-218, each mode matched four of five goals and Stop, and blocked both negative controls. Directions mode matched the four goals 119–135 ms after the end of the synthetic utterance, compared with 290–302 ms in regular mode. Both modes missed the same initial verb. The separate transfer check matched one of 12 Directions requests. In a two-goal sample of that check, “Steer for” matched one of six requests and “Take over for” matched three of six using comparable destinations. All six negative controls and all three Stops passed in the alternate-phrase trial. The recognition gap remains. Generate a fresh real scenario for a supervised test, including a live microphone, a change of target, actual movement and interruption.

## Agreement on spoken pace changes

Directions mode now recognizes a change of pace embedded in a continuation while work is active. For example, “While you work, could you go faster?” changes the pace without replacing the task. FRIDAY checks again at delivery. If the action has ended, it drops an active-only request. The readers may insert punctuation without changing the words. A conflicting earlier phrase still blocks the request. Quoted commands should leave the microphone and the mode unchanged.

A typed pace change takes priority over earlier spoken pace audio, including speech whose transcription arrives late. Later speech can change pace again. FRIDAY uses voiced subframes when a reliable packet timestamp is available. When timing is uncertain, an overlapping packet can suppress a pace request. The same typed change preserves an independent Stop, direction, or question. Callback tests exercise both listening modes. Real microphone timing still needs a separate check.

An isolated test of eight generated phrases with an active-work signal reached seven expected outcomes. Both negative controls were silent. The readers disagreed on “Keep working and speed up” in three repeat trials, so no action was taken. A simpler pace request can still be missed. These measurements use real-time file input to the installed recognizers and omit the room, the physical microphone and the receiving app.

In rapid mode, a provisional spelling from one speech decoder sometimes grew by a few letters before both decoders agreed on the same full pace request. FRIDAY used to drop the request even when no new speech followed. The revised decision requires matching final words over the same voiced samples. A previous conflicting reading, extra word, quotation, new onset or typed takeover rules out this recovery path. It cannot authorize a direction or key.

Run `./Tests/test-voice-decisions.sh` to check provisional text, conflicting phrases and silence at the start of a reading. These checks exercise decision logic directly. Verify actual recognition and the time to a visible speed change separately.

## Speech inside larger microphone buffers

A microphone can deliver 100 ms at once, even when the requested buffer is smaller. A word might occupy only the middle of that buffer. Using its last sample as evidence of speech can reject a complete word or accept a clipped one. FRIDAY now measures 10 ms sections inside buffers that pass the existing speech threshold. The recognizer receives the original audio. The first voiced section sets the onset time for the focus check. Typed takeover still excludes the whole buffer if it started before the correction.

Run `./Tests/test-voice-decisions.sh` to check a word with leading and trailing silence, clipped readings and typed takeover. These tests supply the decoded words directly. They cannot measure recognition accuracy. Recheck a real microphone at normal and fast conversational speeds, including negative phrases, and watch the receiving app for any input after Stop.

### Quiet interruptions while working

In ordinary listening, a large packet can fall below the speech threshold even when it contains a short voiced interval. FRIDAY keeps the times of adjacent 10 ms intervals above that threshold. An exact, unquoted final interruption from the primary reader can use that evidence. It cannot issue a keyboard command, start dictation, or change the microphone alone. An overlapping broader reading, queued dictation or audio from before a typed takeover can disqualify the interval. Two such intervals can cross a packet boundary if their sample times are contiguous. A gap or a partial interval breaks the pair. If the final arrives before the meter, only the next quiet packet may supply the missing evidence. It must cover the final timestamp, have been fully captured before the final and have ended within 120 ms of the check. A typed takeover or listener restart clears the pending result.

The floating bar keeps showing microphone activity during work. Its brightness follows the input level while the work gradient moves. Reduce Motion keeps the edge still. Muting hides the accessible level and resets it immediately.

### Overlapping speakers

Run `./Tests/test-voice-mixture.sh` on a Mac with the installed Samantha, Daniel and Tessa voices and English on-device dictation. This optional stress test generates synthetic files in a temporary directory. It never opens the microphone or plays sounds. It runs three phrases alone, with a second voice at one quarter of the speech amplitude and at equal amplitude, plus three background-only controls. Time starts at the synthetic cue placement. A decision must arrive before the 3.5 s observation deadline. The test exits unsuccessfully on any missed interruption or false Stop. It measures the speech callback only. Live mixed speech, desktop interruption and speaker identity require separate checks.

The first run on snapshot-189 detected three of three isolated interruptions and two of six overlapping ones. All three background-only controls stayed quiet. In a separate test of confusable words, three of twenty caused false Stops. The new quiet-interval check targets large audio buffers. These file trials use 10 ms input and do not establish a fix for competing speakers.

Ordinary listening preserves quote boundaries around a recognized interruption or mute. A complete quotation and a clipped revision of its same audio do not interrupt work. A later command on distinct speech still works. The callback tests exercise quotation marks in several styles, revisions, and a quoted word inside an explicit dictation. Recognition still depends on the decoder finding the spoken words.

## Rechecking an unclear interruption

In Directions and pace mode, the word recognizer can return a single unfamiliar word while dictation returns no text. FRIDAY can recheck a short clip on device, using only installed speech models. The extra check can halt input only. It requires one independent final interruption and the same whole word among the first two distinct speech readings. A later correction, quotation, phrase change or typed takeover can invalidate the check. A quoted word and a real spoken command can still sound identical. Use the button or double Escape if speech is unreliable.

The regression tests include quoted alternatives, a late contradictory reading, an isolated interruption and whole words that begin with an interruption. For a live check, keep the receiver in view and confirm both that work stops and that no queued keystrokes arrive later.

### Stop followed by another instruction

When a recognizer supplies a longer partial phrase just after a possible Stop, the two readings must share actual speech before the longer one can withdraw that Stop. Padding in silence can overlap even when two commands are distinct. The callback tests cover both readers and three boundaries between phrases. These checks depend on the recognizer producing a Stop reading. A missed word and two people talking over each other still need acoustic testing.

## Pace changes between directions

With the microphone in **Directions and pace** mode, try “go faster”, “slow down” or “normal speed” between directions. The last command restores Balanced pace while keeping directions mode active. The same pace control works while a longer local action is running. “Normal mode” restores general requests. A complete pace instruction can change the speed without replacing an active task. A word such as “down” at the end of a longer phrase must not send a Down key by itself.

A final word can precede the other decoder’s correction. FRIDAY briefly holds an isolated direction when another reading could still contradict it. A matching primary final, the existing retry deadline or the next onset can release it. Stop and microphone controls bypass this wait. Partial words, delayed corrections, changes of focus and rapid bursts still need live testing.

An active pause between keys, input chunks or strokes rechecks the current pace. Changing speed updates the rest of that pause from its original start. It cannot recall a key or change a stroke already dispatched. A pending mute holds queued voice directions. Independent typing can continue when only the microphone is muted.

The file test below interleaves three pace changes with three directions and Stop for each available voice. It uses Samantha, Daniel and Tessa, skipping missing voices. The default speech suite remains separate. Check the per-command transcripts in the local JSON whenever the probe exits with a mismatch. The executable never opens the microphone or posts a key.

```sh
scratch="$(mktemp -d)"
python3 -IBS Tests/voice-conversation.py "$scratch/pace" --pace
swiftc -O -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
"$scratch/probe" "$scratch/pace" "$scratch/pace/cases.json" > "$scratch/result.json"
```

## Release check on snapshot-178

The clean checkout passed 1,168 callback scenarios, 2,708 assertions and 83 stream checks. The standard generated audio probe matched 35 of 35 commands. All four takeover trials and eight end-of-file commands passed without late callbacks. The harder test below still misses commands, including Stop. Use the button or double Escape when an immediate interruption matters.

| Gap | Timely directions | Timely Stops | Clean negative intervals | Complete files |
| --- | ---: | ---: | ---: | ---: |
| 190 ms | 32/48 | 4/6 | 17/18 | 0/6 |
| 330 ms | 35/48 | 6/6 | 18/18 | 0/6 |

In two additional generated-file traces the shorter gap led the word decoder to hear “stock” instead of Stop. Extending silence at the end of each file from 800 to 2,200 ms left both misses unchanged. At 330 ms between utterances the primary recognizer returned Stop twice. These traces implicate recognition in those two failures. They do not establish a single cause for all missed commands. The real microphone, visual context and action receiver were absent.

For the same test plan, use the existing pacing binary and scratch directory from [Testing shorter pauses](#testing-shorter-pauses). Check the three voices are already installed. Run without competing speech tests. A nonzero exit status indicates a failed run. Check the report before relying on any latency summary.

```sh
python3 -IBS Tests/voice-interleaved.py "$scratch/mixed-483139" --seed 483139 --voices Tessa Samantha Daniel
for gap in 190 330
do
    "$scratch/pacing" "$scratch/mixed-483139" "$gap" > "$scratch/trial-$gap.jsonl" || echo "Check the $gap ms failure"
    python3 -IBS Tests/voice_pacing.py "$scratch/mixed-483139/cases.json" "$scratch/trial-$gap.jsonl"
done
```

## Input timing and typed takeover

FRIDAY compares a typed correction against the start of the incoming microphone buffer. It uses the host timestamp when available and conservatively allows for the duration of the buffer. A delayed file feed retains its original sample clock. This prevents older audio from acquiring a new timestamp just because it reached the recognizer late. The correction may suppress a command straddling that boundary. A recognized Stop remains eligible. `Tests/test-voice-decisions.sh` includes delayed timestamps, a tap without host time and a late replay packet.

In an offline audio engine test the requested 10 ms tap produced 100 ms packets at three sample rates. The physical microphone cadence is unknown. In six mixed generated files at 190 ms gaps the 10 ms feed delivered 34/48 timely directions, 4/6 Stops and 18/18 quiet negative windows. A 100 ms feed delivered 2/48, 4/6 and 16/18. Splitting those packets immediately before recognition recovered 29/48 and 5/6 but left only 14/18 clean negative windows and an unmatched Stop. That experiment is excluded. The capture timestamp change addresses typed takeover only.

## Overlapping commands

### A clipped final word

A short-word reader sometimes repeats just the last word of a longer phrase as a final result. In one generated recording, both readers heard the full instruction to say a word. Their start times differed by 90 ms of leading silence. A clipped final then incorrectly issued Cancel. FRIDAY now compares the full readings over that silent interval. Both must agree on text, quotation, phrase and end time. A speech sample between the two starts preserves the possible interruption. The tests also require a later Stop to remain actionable.

A repeat exposed a second failure when the clipped word also lost 10 ms at the end. A shorter reading now needs the same start, at least one voiced sample from this phrase and no lost speech in the removed interval. Extending the interval or dropping even one voiced sample keeps the possible interruption in play. A genuine new Stop can still follow a quotation. When the readers disagree on what was said or the meter splits a sentence into separate utterances, an unwanted interruption is still possible.

In a separate simulated takeover, time-stamping at capture instead of callback delivery lowered unwanted commands from 30 of 30 to zero. All 30 recognized Stops survived. These checks inject transcripts and use generated buffers. They cannot establish recognition accuracy or microphone latency.

### Recognition limits

In six mixed files per gap, an experimental listener with the pending-retry change recognized 37 of 48 directions and 6 of 6 Stops within their scoring windows at 330 ms gaps. At 190 ms it recognized 32 of 48 and 3 of 6. One additional Stop arrived alongside a late direction. At both speeds 17 of 18 negative cues were ignored. No file passed completely. The new callback path never ran during a separate 144-cue instrumented pass. These measurements cannot establish a recognition improvement.

Three isolated decoder experiments each processed 336 generated cues. Extra leading and trailing silence raised the direction score from 33 to 36 of 48 in one set but lowered it from 43 to 41 of 64 on held-out files. A short-dictation pass recognized all 18 Stops but twice heard “stop” in a direction. All three produced unintended commands. Those changes were excluded. Keep testing held-out speakers, natural interruptions and noncommands alongside short-word accuracy.

### Callback ordering

Run `./Tests/test-voice-decisions.sh` to exercise callback ordering without opening a microphone. The combined regression suite passed 1,126 scenarios and 2,630 assertions on December 16. The cases include both arrival orders for Stop and a separate microphone command, a corrected interruption followed by another queued command, and an exact direction finalized just before a new word starts. A new onset can dispatch that earlier direction only while its quiet-tail retry is pending. A typed takeover, another candidate in conflict or an outstanding interruption can still suppress it.

In a separate check that scheduled already recognized results on the main actor, a revised Stop followed by a queued direction allowed an unwanted command in 64 of 64 runs of an intermediate implementation. With dispatch blocked until the microphone decision, none of 64 runs did. This measures what FRIDAY does once the words arrive. Short words can still be missing or wrong. Never rely on voice alone to halt a live task.

## Stop while a command is pending

Two decoder intervals can overlap entirely in silence. A later result must include speech samples from the same interval before it can withdraw a provisional Stop. In directions mode, a conflicting earlier partial can veto a later Stop only when it extends into that speech. With no shared meter sample FRIDAY can stop too early. These rules preserve the existing timing limits. The latest callback suite passed 1,002 scenarios and 2,202 assertions. It does not measure microphone recognition or hearing a user in a noisy room.

After recognizing an app name or dictation, FRIDAY can wait up to 100 ms or 45 ms respectively for another reading. The listener continues reading primary results during this wait. An interruption can take effect before the unfinished instruction. A possible Stop may discard the instruction even if the recognizer later revises it. Repeat that instruction if it is still wanted. At most 20 readings can wait together. Overflow ends the listening session and cancels pending work.

In directions mode a second reader can repeat just the first part of a word or the last word of a quotation. FRIDAY retains agreement on the complete expression. A later primary Stop can proceed when both decoders agree on the earlier speech samples, even if their timestamps include different amounts of silence.

Run `./Tests/test-voice-decisions.sh`. The December 16 revision passed 971 simulated scenarios with 2,124 assertions. The queue tests include a primary Stop after an unconfirmed app name or text edit, a revision of a possible Stop, delayed clarification and a listener restart. They test dispatch order once speech has been recognized. Time from actual speech to the last visible edit still needs measurement. A natural pause can split quoted or negated speech into two final results, leading to an unwanted interruption.

## Loss of a listening session

After the listener starts, failure of the primary transcriber, a disconnected input or a full live queue now ends listening and cancels pending work. A deliberate mute still permits typed operation. Losing only the optional decoder leaves dictation running. A completed file may finish its last utterance. A live stream that ended unexpectedly must never flush a pending direction.

A microphone callback does not sleep or retry. Only accepted samples advance the phrase detector. File replay alone can wait for capacity until 200 ms after a sample’s scheduled time, without resetting the replay clock. The offline pressure test uses a one-slot stream and verifies sample counts, timing rejection, cancellation and termination. After the first tap error, subsequent callbacks are ignored even if the queue drains before teardown. A failed optional reader can no longer leave a pending direction that fires after it exits. The primary reader and pending interruptions remain active. The callback suite passed 919 scenarios and 1,943 assertions.

The 90 s continuous ordinary-mode diagnostic still missed Up and one separate Stop. An earlier file reader failed twice at about 89.04 s. Three revised trials finished at 90.036, 90.042 and 90.045 s with six of eight control words each. These are file timings. No microphone or receiver took part. A proposed shorter acoustic boundary also triggered false interruptions on three of four noisy negative examples and was rejected.


## Acting during speech

A partial transcript can begin one named click or highlight when the next clause has started. A click needs an explicit next verb, an unambiguous target and the normal review and access checks. Takeoff waits for the final words before using the rest of the sentence. The first clause must still name the same control. Changing the name cancels the rest. It cannot undo a completed click.

For “click the title field and then type …”, Takeoff can request focus on a unique, editable, nonsecure field by name. The focused element must be the same object in the same window. The app verifies its label, role and position again before sending each chunk, including after review. Changing the name or bounds stops further input. It never falls back to a click after requesting focus. A single-line field or an unknown destination cannot receive a line break or tab as part of a text command. An app can still interpret Return as Send in an editable text area. Use a disposable editor and check its behavior first. A highlight alone gives no authority to type. “Click it” refers to a verified control, and a replacement with the same name but a different Accessibility identity is refused. A screen-only highlight may therefore need a new explicit instruction. If an application does not acknowledge a click or exposes an anonymous editor, focus the field manually and give a fresh instruction.

A literal command owns the rest of the sentence. “Enter text check then press Return” inserts the words “check then press Return”. To send a key, give a separate instruction. The same boundary applies to text after a named target and to on-screen notes. A trailing phrase such as “test note” inside a literal does not create an audit note.

For a literal text command, the destination still matters. Payment and verification fields require review even when the text is a short number. A button and an editable field with the same label can have different effects.

The command and result can arrive in either order. Stop, a manual takeover, failed targeting or a superseding task clears the pending continuation. Muting discards unfinished speech and leaves accepted work running. A spoken correction can still arrive too late to prevent a click. Intermediate speech cannot launch an app or begin dictation.

Run `./Tests/test-core.sh` for clause boundaries, corrections and literal text. Run `./Tests/test-workspace.sh` for control identity, cancellation, refusal and late finals with the protected test process. These tests use injected transcripts and synthetic identities. They do not establish the time to a real field edit or prove recognition in a noisy room. Check those separately with a disposable editor and independent readback before release.

## Repeated speech and microphone controls

A late transcription can revise an already completed command or even change its destination. Ordinary final transcripts now consume a time interval. Later callbacks that overlap that interval cannot trigger another command. Adjacent intervals can repeat identical words. Explicit Stop still takes priority, even during a correction. This deliberately favors caution if the decoder overlaps a genuinely new command with an old one.

Typed and spoken interruptions share a local parser. “Could you please stop?” cancels the task. “Stop listening” disconnects voice and leaves the task running. A primary microphone request keeps its meaning if a second decoder hears only “stop”. While idle, a complete request such as “Pause the video” or “Resume this clip” targets a unique stateful Play or Pause control in the foreground app. Bare Pause and Stop still interrupt FRIDAY. While a task or its follow-up question is running, a request to pause playback stops FRIDAY and leaves the player alone. A pause before the object can let an early interruption win.

### Interrupted playback

FRIDAY checks a foreground player's Play or Pause action twice before a native press. Confirmation requires the same window, reported document identity and control to offer the opposite action. A missing control can reappear during the check. A replacement or unacknowledged press stops the task with no retry. A player that replaces its button after each state change may therefore require a manual check. A stateful button indicates playback state. It cannot establish that video frames advance or audio is audible.

For a combined Play/Pause checkbox, FRIDAY requires a known document, a single enabled control with a binary state and a separately named numeric playhead in the same window. It checks that the playhead advances when checked or stays still when unchecked. The same evidence must hold across a second observation after pressing. A hidden control, low update rate, changed timeline, buffering or playback in reverse may prevent verification. A failed check after a press does not undo it. Inspect the player before retrying. A native press already dispatched before Stop can still reach the player.

Ask “What’s the playback position?” to read a percentage from a uniquely named, visible playback slider or progress indicator. FRIDAY checks the focused window and control before returning the result. It cannot infer seconds from an arbitrary range. Hidden, unnamed or ambiguous controls can prevent a reading. Verify against an independent time display in a supervised player before relying on this experimental feature.

With a paused player, type or say “Seek to 25%”, “Move the playhead to 37.5 percent”, or “Seek forward ten percent”. An absolute request specifies a position from 0 to 100. Forward and backward requests move by a percentage of the whole timeline and stop at its ends. Use at most one decimal place. FRIDAY requires an identifiable document, a stable paused player and a unique, visible, enabled, writable timeline slider. It converts the percentage using that slider’s own range, makes at most one change and checks that the player remains paused at the target. It does not infer seconds, press Play or retry a write. For a player that rounds positions, an interior seek can succeed if two identical paused readings show progress toward the goal and differ from it by at most one slider point and 0.25 percentage points. FRIDAY reports the observed position and includes the request if they differ at the displayed precision. The start and end still require exact confirmation. Stop cannot retract a write that already reached the player.

### Decoder checks

Run `./Tests/test-voice-decisions.sh` for the simulated decoder checks and `./Tests/test-core.sh` for command routing. The December 16 revision passed 50 decoder scenarios with 108 assertions. A separate stress test injected 200 adjacent finals saying the same thing, interleaved with 1,199 late, changed or overlapping callbacks. All 200 intentional commands survived. The previous code admitted the additional callbacks. This revision admitted none. These checks inject timing and text directly and say nothing about hearing a speaker in a room.

A separate replay with the installed Apple transcribers on Voice source `69521bbb` matched 35/35 generated commands. Separate runs passed all four race trials and 8/8 end-of-file cues with no late callbacks. The main probe measured 136 ms median for directions and 78 ms for Stop, using its own peak convention. These timings end at recognition. The larger stress corpus still needs to pass.

## Interruption timing and app names

A possible spoken Stop pauses new key presses and tracking. FRIDAY releases a held key or mouse button immediately, even if a target check is still pending. It interrupts an ordinary gesture instead of repeating it. If the recognizer later changes its reading, check any partial marks and issue a fresh instruction. Tracking waits for a fresh target before resuming. A reading identified as microphone mute alone leaves the task running. A preceding partial heard as “stop” can still cut a gesture short. See [held input tests and limitations](Status.md#interrupting-held-input).

A final Stop from the primary recognizer interrupts immediately. An unresolved prefix can wait up to 320 ms from the first reading while speech is still active. After an acoustic boundary a new, unconfirmed reading gets 170 ms in directions mode or 320 ms in ordinary mode. If both recognizers agree after that boundary, or the second recognizer supplies a final in directions mode, a 20 ms window allows a more specific primary request such as “stop listening”. In ordinary mode, if a provisional interruption is within 70 ms of its deadline and speech has been quiet for 50 ms, Takeoff asks the recognizer to finish the phrase early. That can recover the longer microphone request while keeping the same Stop deadline. Later readings may shorten a deadline. They never move it later. These are scheduling deadlines. Actual response includes recognition, event handling and action cancellation. A late clarification can miss the window. When the recognizer has buffered separate phrases, a mute request leaves a single 20 ms window for a Stop from the other phrase, even if its first reading arrives after the mute. A primary final Stop remains immediate. No new voice commands can run in this interval, even when a correction withdraws the Stop. This can shorten the usual deadline for an unresolved prefix. A correction arriving later could miss that window. A confirmed Stop halts the task and closes the microphone. Punctuation alone can accelerate a provisional Stop only if it covers some of the same voiced samples.

The ordinary startup context retains its previous hints. A listener started in directions mode omits control-word hints to reduce bias toward commands. Changing mode during a session keeps the startup context. After a typed correction a mixed transcript containing discarded speech cannot consume a fresh ordinary command. An explicit Stop can still interrupt.

A second app-name reading can help the user choose between two names. It cannot launch anything by itself. Some recognizer finals contain only punctuation or a punctuated suffix of a full reading. Takeoff can recover that earlier name only for the identical audio interval and only if both recognizers cover the same voiced samples. It stops waiting once the second recognizer finishes over the same final voiced sample, even if that recognizer has no useful name. The existing app resolver still checks the operation, destination and need for a choice.

The callback test runs without speech assets. To reproduce the optional conversation tests from the repository root, use installed English speech models and system voices. The standard list uses Samantha and Daniel. The transfer list uses Moira and Rishi with other app names and steering instructions. The scope tests vary speech rates for five voices, with examples that distinguish stopping work from muting the microphone. A missing voice skips its cases. Each generated case runs only on a local audio file. No app launches or key presses occur.

```sh
./Tests/test-voice-decisions.sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -O \
  Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
python3 -B Tests/voice-conversation.py "$scratch/conversation"
python3 -B Tests/voice-conversation.py "$scratch/transfer" --transfer
python3 -B Tests/voice-conversation.py "$scratch/scope" --scope
"$scratch/probe" "$scratch/conversation" "$scratch/conversation/cases.json" > "$scratch/conversation.json"
"$scratch/probe" "$scratch/transfer" "$scratch/transfer/cases.json" > "$scratch/transfer.json"
"$scratch/probe" "$scratch/scope" "$scratch/scope/cases.json" > "$scratch/scope.json"
```

The probe returns 1 on a recognition mismatch. It scores only primary finals, even if a correct app name appears in a secondary reading. Inspect the events in each report, compare alternative names separately and keep all generated files private. A correct alternative means the app could offer a choice. It does not establish a successful launch or switch.

### What changed in the receiver

Manual takeover discards earlier speech even if it was still being decoded and no action had started. A complete new phrase may repeat the same words. A late interruption can still stop work. It cannot switch an idle player to Pause. Playback requires a fresh final in ordinary voice mode. Typed instructions can also supersede old audio.

An independent callback test of the first candidate routed 72 delayed Pause requests to a simulated idle player and let 18 old actions through before any desktop task started. The revised boundary passed 408 checks using the speech and command logic with simulated dispatch. No player was controlled in these tests. The [mixed-input trials](TaskQuestions.md#spoken-questions-and-typed-corrections-during-a-write) exercise the app separately.

### Timing evidence and open failures

On December 16 the speech source with SHA-256 beginning `2daeeb75` ran a local file comparison on this Mac. The microphone and speakers were unused. Times are median and 95th percentile from estimated phrase end to the decoder callback, across matched samples. A callback does not establish that the editor has stopped.

| Synthetic conversation | Before the earlier endpoint request | With the earlier endpoint request |
| --- | --- | --- |
| Stop a running task | 24/24 at 309/362 ms | 24/24 at 301/351 ms |
| Mute only | 17/18 at 240/309 ms | 17/18 at 211/305 ms |
| Avoid interruptions on ordinary phrases | 39/42 | 42/42 |
| Exact wording across all phrases | 70/84 | 72/84 |

A slow request to stop listening still stopped the whole task in both runs. A separate test with less silence between words recovered only 7/15 exact cues before the next onset at 120 ms spacing, including a missed Stop. An independent repetition also missed the last Stop. In four continuous mode changes two trials missed their first direction. Always keep the button and keyboard stop controls available. There is no evidence yet that changing a single silence threshold would resolve these cases without adding false triggers.

The later speech source beginning `7df56b7f` adds the takeover and playback checks. Its offline decision tests include provisional, queued, mixed, repeated and fresh phrases. The measurements above belong to the preceding source.

### When the next word starts before the last one settles

A final reading belongs to the decoder’s current word. If that decoder changes its word, another decoder’s provisional guess loses the support of the old final. In directions mode a reading containing earlier speech cannot authorize a new direction. Explicit Stop keeps its priority. A short word can normally use 200 ms of trailing quiet. Once there has been enough quiet to end a longer direction, a fresh onset can end that wait early and start a separate interval.

Two timing changes tested alone both produced a direction during a compound word. The combined build rejected it. The injected callback checks originally triggered 384 unwanted directions after a withdrawn final and 96 more when a reading included the previous command. The updated checks triggered none. Independent final directions and explicit interruptions still worked in those tests.

These December 16 comparisons used the same generated audio, never a live microphone. The first set shuffled 112 directions and 14 Stops and tested 112 noncommands separately. The nominal gaps were 103–194 or 194–382 ms. A strict match requires the correct final and no other callback before the next onset. An ordered match permits a late final. Timing uses the median / p95 from the estimated end of each sound to the ordered match. The reference is a 10 ms RMS envelope at −36 dBFS.

| Check | Original | Reading checks only | Combined |
| --- | --- | --- | --- |
| Directions on time / in order | 71 / 74 | 72 / 75 | 74 / 78 |
| Matched direction delay in ms | 138 / 166 | 146 / 180 | 138 / 201 |
| Stops in order | 14/14 | 14/14 | 14/14 |
| Matched Stop delay in ms | 143 / 176 | 146 / 180 | 140 / 165 |
| Noncommands ignored | 112/112 | 112/112 | 112/112 |
| Noncommands ignored in a separate four-voice challenge | 37/40 | 36/40 | 36/40 |
| Stops in two 120 ms sequences, each repeated three times | 3/6 | 3/6 | 6/6 |

The combined version improved timely directions in the tighter set from 23 to 29 of 48, but fell from 48 to 45 of 64 with more space. In the 120 ms repeats both the original and combined versions missed all twelve instances of Up. Both passed 35/35 standard replay cues, 4/4 discard races and 8/8 end-of-file cues. Keep checking short words, false interruptions, microphone behavior, dispatch and receiver timing. The recognizer can still turn a longer word into an erroneous Stop. These single-machine results do not establish that small differences will repeat.

### New voices and literal dictation

With the same local probe, run `python3 -B Tests/voice-conversation.py "$scratch/mixed" --mixed` and `"$scratch/probe" "$scratch/mixed" "$scratch/mixed/cases.json" > "$scratch/mixed.json"`. The mixed suite uses a separate seed, four voices and shorter gaps. Compare the actual recognized command, any unintended control and the timing. The text scorer can mark an otherwise safe non-command as a mismatch.

In one 112-cue comparison using `7df56b7f` and the earlier `69521bbb`, correct directions fell from 29/32 to 27/32. Median and p95 latency for matches changed from 128/268 to 118/235 ms. Both recognized all four rapid Stops and all 12 regular task interruptions. Microphone-only results improved from 2/4 to 4/4. Of 40 negative cues in directions mode the later version correctly ignored 37, up from 34. It falsely interrupted twice on “cancelled” and once on “stops”. A single replay cannot establish a speed improvement.

Separate words in one stretch of sound can share an acoustic onset. Two decoder suggestions may then disagree about an article in dictated text. A correction now requires the same voiced interval on both readings and a matching earlier prefix. Injected timing tests covered full, partial, earlier, adjacent and overlapping evidence. Both versions retained the intended article on six repeats of two known speech files. Recognition of arbitrary dictation is still unverified.

## Earlier provisional command and interruption checks

The December 16 revision keeps the most recent reading from each installed on-device decoder. Directions mode waits for a phrase boundary, rejects directions embedded in longer speech and allows one local retry for a short missed word. The retry reads at most one second of recent converted audio in memory. Stop, a mode change and a newer typed correction cancel retries. A typed correction also invalidates meter samples that were already enqueued when it arrived. An explicit interruption can still take precedence.

An earlier candidate fired Stop during “stopwatch” and Cancel during “cancellation”. The first false command beat its own revision by 7 ms. A final interruption or agreement between decoders can still interrupt immediately. A single provisional reading now has one revision deadline of 170 ms in directions mode or 320 ms in ordinary mode. Subsequent readings can update or retract it. This can delay a true interruption. The timeout is relative to an initial reading, not the end of the sound. Recognition, queueing and desktop cleanup are separate.

| Check | Result for Voice source `ea4663b7` |
| --- | --- |
| `./Tests/test-voice-decisions.sh` | 38 synthetic callback and interruption scenarios, 79 assertions passed without speech assets. Earlier variants failed provisional prefix and command scope tests. |
| `./Tests/test-voice.sh` | 35/35 matched. Median direction recognition 131 ms and Stop 78 ms using the probe’s peak convention. |
| `./Tests/test-voice-race.sh` | All three repeated sequences after invalidation and the isolated Stop passed. |
| `./Tests/test-voice-end.sh` | 8/8 matched, zero callbacks after Stop. |
| New shuffle and negative controls | 36/36 commands matched, 28/28 negatives rejected. Direction and Stop medians were 115 and 74 ms. |

Reproduce the last row from the repository root with installed English (US) speech models and the Samantha voice. The audio and per-trial transcript stay in a fresh temporary directory. The [standard tests](../Tests/test-voice.sh) use file synthesis without a live microphone.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -O \
  Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
python3 -B Tests/voice-random.py "$scratch/cases" --seed 195271 --challenge
"$scratch/probe" "$scratch/cases" "$scratch/cases/cases.json" > "$scratch/report.json"
```

A separate 260-position stress run included faster, quiet and compound-word speech. The standard peak scorer matched 138/150 positives and rejected 110/110 negatives. Its estimated cue boundaries drifted in one synthetic clip, flagging an absent Stop even though the final was present. An independent analysis used 10 ms RMS blocks at −36 dBFS, 285 ms separation and matched finals to successive speech onsets. It counted 107/116 directions, 20/20 interruptions, 9/9 regular instructions, 5/5 mode commands and 110/110 negative controls. All nine missed directions were omissions. Median / p95 from the estimated sound end were 149 / 254 ms for correctly recognized directions and 136 / 330 ms for interruptions. These are separate metrics from one run. The scratch audio corpus is excluded from the repository.

The targeted successes do not close the speech blocker. Injected ambiguous callbacks can still make both decoders agree on an incorrect prefix, or revise a genuine interruption to a noncommand. Measure actual microphone input, room noise, overlapping requests and end-to-end response separately.

## Cancellation and command boundaries

On December 16 a pre-canceled speech start caused three callbacks in each of five trials. A stale start could stop the newer listener. Checking cancellation before any setup or teardown reduced the count to zero in all five repeats. A separate replay with an active listener failed three times before the change. All three repeats delivered exactly one Stop after the change.

The recognition time range excludes its end. A synthetic final ending exactly at the first sample of a new phrase had been assigned to that new phrase, reviving a discarded command. [The offline regression](../Tests/VoiceCancellation.swift) now checks both sides of this boundary and a pre-canceled start. A real overlapping range is harder to attribute. Its incidence on the microphone remains unknown.

On a Mac with the speech assets already installed, the following separate checks used Voice source SHA-256 `1c11e68574da2f6938d7a646d8ad076baa1d32d9483265ead106e4c9d73d09e9`. Files were paced through the local recognizer. No sound was played.

| Command | Result |
|---|---|
| `./Tests/test-voice.sh` | 35/35 expected. Median direction and Stop recognition were 94.4 and 40.2 ms from the estimated sound end. |
| `./Tests/test-voice-end.sh` | 8/8 matched with no late callbacks. |
| `./Tests/test-voice-race.sh` | **Failed**. Two of three repeated sequences were exact. One Down was absent in the second sequence. All four Stop events arrived. |

An independent earlier comparison of two timing policies found that more trailing silence raised recognition from 119/124 to 121/124 but doubled median Stop time from 44.0 to 90.6 ms. Each rejected 32/32 negative cues. We retained the original timing. Missing decoder output was observed in one repeated-word miss. No mapping from a similar-sounding word was added. Live room acoustics, language coverage and speech-to-screen latency require independent measurements.

Takeoff reads the installed US English Dictation inventory before requesting microphone access. The second, optional English speech decoder is used only when present and compatible. Neither live startup nor replay requests an installation. If the inventory is empty, typing remains available. To use speech, set up English (US) Dictation yourself in System Settings → Keyboard and retry. Restricted processes may also see an empty inventory.

## Mac command transcription

**Local experiment · VOICE-01** · [Window targeting](../COLLABORATION.md#window-targeting) · [Seven-app trial](../Benchmarks/Workflows/README.md#seven-app-trial)

The original pilot matched 13 of 14 short commands using synthetic Samantha audio at 165 words per minute. “Switch to Codex” became “Switch to Kodak”. Takeoff found no running match and stayed put. “Switch to the Codex app” produced “Switch to the code X app” and reached the right process. This small sample does not establish live microphone accuracy.

### Current path

1. [Voice.swift](../Sources/Voice.swift) converts microphone buffers or clock-paced replay audio into the format used by Apple’s SpeechAnalyzer. Local speech activity and quiet intervals help mark phrase boundaries.
2. [DictationTranscriber](https://developer.apple.com/documentation/speech/dictationtranscriber) supplies regular commands. A compatible SpeechTranscriber can help with short directions and a narrowly constrained article correction in literal dictation. Directions and pace mode uses a limited command vocabulary. Keep those trials separate from general commands.
3. [Session.hear](../Sources/Session.swift) checks Stop and passes text to [Utterance and Local.commands](../Sources/Core.swift). Opening and switching apps wait for final speech. A correction can replace the destination before an action.
4. [AppNavigation.swift](../Sources/AppNavigation.swift) resolves the target locally and verifies frontmost identity. Check the transcript, command and actual destination independently. A correct transcript alone cannot prove the right window received input.

### Local results on macOS 26.7.3 · 15 December 2026

The primary final lost the name before parsing. The optional second transcriber was already running. Its final sometimes arrived about 70 ms later. For a regular app-command prefix, give it up to ten 10 ms waits to finish the same voiced phrase. Check cancellation between waits. No extra model, app dictionary, always-on listener or network call is required. Stop and rapid directions skip this wait.

Only a single explicit open or switch with the same operation in both readings can add a candidate. Combine names in one exact local lookup. Ignore case and spacing differences. If the eligible names disagree, require a numbered choice even for one matching app. Leave typed commands, literal text and multi-step plans alone. If neither name resolves, stop locally.

| Replay | Primary operation and name | Result |
| --- | --- | --- |
| Samantha, 165 words/min, seven apps × open and switch | 13/14 | The second reading contained Codex for the missed switch on three of three attempts. A separate session test showed the chooser and allowed Stop without activation. |
| Daniel, 182 words/min, same commands | 11/14 | One switch to Preview had no final. Open Codex had the right alternate. Switch gave Kodak and Kodex. The alternative for Open Notes was Nose, so a correct primary can still need confirmation. |
| Standard generated speech suite | 35/35 | Median first match for Stop was 47.2 ms relative to the measured speech endpoint. |
| Repeated rapid commands after invalidation | Intermittent | An initial run passed 2/4 trials. On identical new audio the original passed 3/4 and the branch passed 2/4. Both dropped a repeated “down”. Stop arrived each time. Keep this open separately from app naming. |

These are synthetic replays. The two name batches measured parsed names with spaces ignored, without executing commands. The table does not measure microphone accuracy or prove any change in rapid-mode reliability.

Reproduce the name disagreement without desktop access. VoiceProbe scores the primary transcript independently, so a missed primary still exits nonzero. Inspect the final event's `alternative`. The existing random plans default to rapid mode.

```sh
d=$(mktemp -d)
say -v Samantha -r 165 -o "$d/switch.aiff" 'Switch to Codex. [[slnc 1100]]'
echo '[{"name":"switch","rapid":false,"expected":["switch to codex"]}]' > "$d/cases.json"
swiftc -swift-version 5 -O -parse-as-library Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$d/probe"
"$d/probe" "$d" "$d/cases.json"
```

### Next checks

- Replay identical synthetic audio through regular dictation and compare with the same typed text. Begin with open, switch, stop, a mid-sentence correction and literal text containing a command. Include similar names and an absent target. Reserve a different voice, speaking rate and unfamiliar names for a second run.
- Reuse [VoiceProbe](../Tests/VoiceProbe.swift) and the [app pilot](../Benchmarks/AppPilot.swift). The optional random-case mode in VoiceProbe uses rapid directions. Use regular mode for app names. Inspect misses offline before allowing any desktop action. Retest “Kodak” as a distinct name to catch unsafe substitutions.
- Record counts for exact names, correct operation and destination, refusals, questions, wrong actions and late input after Stop. Time end of speech to final transcript separately from final command to verified focus. Report sample size, median and p95 by input mode, with cold launches separate. Check [speech and interruption criteria](Acceptance.md) on each change.
- Investigate the earliest failing stage first. Keep a change only if it transfers beyond the original phrase without increasing false activations or breaking Stop, literal dictation or directions. Require zero wrong-target actions, launches from partial speech and provider calls for local navigation. Leave uncertain names for user clarification.

Use the existing on-device recognisers and local resolver. Keep the benchmark vocabulary, private app lists, audio and transcripts out of source control and model prompts. Live microphone checks require a separate supervised trial. Keep the current safety and privacy boundaries intact.

## Reproducing the tests

On an Apple silicon Mac with macOS 26, Swift, Python 3 and the installed Samantha voice, run these from the source directory. The scripts generate synthetic audio in scratch space and replay it in real time. They require no speaker output, microphone, cloud account or desktop access.

```sh
Tests/test-voice.sh
Tests/test-voice.sh
Tests/test-voice-race.sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -O \
  Sources/Core.swift Sources/Voice.swift Tests/VoiceProbe.swift -o "$scratch/probe"
for seed in 1709 6131 817 442
do
  dir="$scratch/$seed"
  python3 Tests/voice-random.py "$dir" --seed "$seed"
  "$scratch/probe" "$dir" "$dir/cases.json" > "$dir/results.json"
  echo "probe exit $? · $dir/results.json"
done
```

Each seed shuffles eight directional commands at each of 164, 180 and 196 words per minute and appends Stop. A fourth file includes eight negative controls such as “done”, “cup”, “lift” and “do not stop”. A positive requires one matching final in its time window. A negative requires zero finals. The scorer uses the last sample above −43 dBFS before 300 ms of quiet, independently of the production endpoint detector. Timing is to the first matching transcript. The report separates missed commands, incorrect commands and unexpected output on noncommands. Use the per-trial events to inspect failures.

The race test invalidates an in-progress utterance, checks that two repeated directions each survive and verifies that an explicit Stop still arrives after invalidation. This exercises speech recognition only. Real background noise, physical microphone behavior, downstream actions and screen-to-action speed require separate tests.

### Testing shorter pauses

The ordinary speech probe separates commands at 300 ms of quiet. It cannot score rapid speech accurately once a gap is shorter than that threshold. For an isolated rehearsal, use the following commands on a Mac with previously installed US English speech models and the Samantha voice. The test uses generated files only and leaves desktop input and the microphone alone.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -target arm64-apple-macos26.0 -parse-as-library -O \
  Sources/Core.swift Sources/Voice.swift Tests/VoicePacing.swift -o "$scratch/pacing"
python3 -B Tests/voice-random.py "$scratch/cues" --seed 195271 --challenge
for gap in 120 220 370
do
    "$scratch/pacing" "$scratch/cues" "$gap" > "$scratch/$gap.jsonl" || echo "Inspect the $gap ms trial"
done
python3 -B Tests/voice_pacing.py "$scratch/cues/cases.json" \
  "$scratch/120.jsonl" "$scratch/220.jsonl" "$scratch/370.jsonl"
```

The probe locates each generated utterance in 10 ms RMS blocks. It uses −65 dBFS for the sound edges and the gap between them, preserving up to 30 ms of extra context on each side. Within that span, the louder part at −36 dBFS supplies a second timing reference. This matters for quiet final consonants. In the suggested seed, a weak sound continued about 70 ms beyond the louder part of each “Up”. Cutting at 30 ms after that louder part removed it.

The report gives the generated sound edges in `start_ms` and `end_ms`, and the louder part in `core_start_ms` and `core_end_ms`. Delays in `after_end_ms` and `after_core_ms` are relative to those respective ends. Compare like references. These are estimated audio boundaries. Check the waveforms when changing voices.

Each positive cue requires exactly one matching final before the next sound begins. A direction arriving before the louder part ends fails, even when the previous cue was the same word. Stop can interrupt from sound onset. A callback in the initial quiet interval fails even for Stop. Each negative requires zero finals. The strict latency summary includes only passing positive cues. Ordered matching can recover a late callback that fell in a later interval. It cannot determine which sound caused that callback. The last cue includes trailing quiet. A mismatch in timing, output or overall order exits with status 1. Invalid cases or replay failures exit with status 2. Keep generated files and individual reports private. These checks stop at recognition. Measure visible results separately.

The independent test below used the documented seed on December 16. A strict result requires one correct final within its own window. Ordered results allow late finals, matching without reuse and breaking ties by minimum total absolute delay from the louder part. Ordered delay is median / nearest-rank p95 from that same reference. Each column shows the original followed by the combined version.

| Gap | Strict directions of 32 | Ordered directions of 32 | Ordered delay in ms | Complete files of 4 |
|---|---:|---:|---:|---:|
| 120 ms | 18 → 16 | 19 → 23 | 133 / 151 → 141 / 198 | 0 → 0 |
| 220 ms | 30 → 29 | 31 → 31 | 141 / 253 → 151 / 257 | 3 → 3 |
| 370 ms | 30 → 29 | 30 → 29 | 139 / 245 → 140 / 242 | 2 → 1 |

Both versions ignored all 84 negative cues and heard all 12 Stops. At 220 ms one Stop on each build shared its interval with a late Up. All other Stop intervals passed. An audit of the 64 generated source intervals found at least 99.9998% of the measured energy retained in each one. These are single runs on synthetic speech. The guard against stale confirmations is useful, but strict direction accuracy regressed here. Keep testing speech boundaries, competing readings and the receiving app.

The earlier probe discarded quiet consonants and credited a repeated word before the measured end of its cue. Its timings are excluded. Both versions issued a false Down on its compound-word sequence. Diagnostic readings showed a longer word shortened to a command. The corrected negative set did not reproduce it. Retain that failure when checking other voices and gaps.

### Interruption while the next command arrives

Run `./Tests/test-voice-decisions.sh` for the Stop and direction ordering checks. A revised provisional interruption can release a later confirmed direction only when the earlier final covers the original audio interval and the other checks pass. A separate command cannot revoke that hold. Ordinary action callbacks also wait for a pending interruption decision. A clause that arrives during the hold can be dropped. Repeat it after confirming the interruption was withdrawn.

Use the compiled pacing tool and temporary directory from [Testing shorter pauses](#testing-shorter-pauses). These synthetic files place noncommands between repeated directions and end each sequence with Stop.

```sh
python3 -IBS Tests/voice-interleaved.py "$scratch/mixed" --voices Tessa Samantha Daniel
for gap in 159 285
do
    "$scratch/pacing" "$scratch/mixed" "$gap" > "$scratch/mixed-$gap.jsonl" || echo "Inspect the $gap ms trial"
    python3 -B Tests/voice_pacing.py "$scratch/mixed/cases.json" "$scratch/mixed-$gap.jsonl"
done
```

The new listener passed 865 simulated scenarios and 1,813 assertions. The standard synthetic replay passed 35/35 cues. The mixed replay below exposed more misses. All six generated files contained the same audio as the baseline. Two additional Karen clips failed interval separation and were excluded.

| Gap | Baseline timely directions | Updated timely directions | Updated Stop cues | Noncommands ignored | Complete updated sequences |
|---|---:|---:|---:|---:|---:|
| 159 ms | 33/48 | 32/48 | 6/6 | 18/18 | 0/6 |
| 285 ms | 35/48 | 37/48 | 6/6 | 18/18 | 1/6 |

On `snapshot-126`, median and p95 callback times for ordered direction matches were 143 and 235 ms at the shorter gap, 142 and 294 ms at the longer gap. For Stops they were 142 and 147 ms, then 141 and 144 ms. Times start at the end of the louder speech interval and omit misses. A separate check stopped the listener while more file audio was queued and saw no later callbacks in three five-second windows. The callback changes have yet to demonstrate improved word recognition, live microphone reliability or visible desktop speed.

### Four-voice boundary check

The same Swift pacing tool can test quiet consonants, repeated directions, competing words and isolated Stop commands on more voices. Start with the instructions immediately above for the compiled tool, the 120 ms set and its temporary directory. Run on a Mac that already has the US English speech components and all four voices. Use an idle machine and run only one recognition test at a time. No speaker or microphone is used.

```sh
python3 -IBS Tests/voice-boundaries.py "$scratch/boundary"
run_boundary_group() {
    folder="$scratch/boundary/$1"
    trace="$scratch/boundary/$1-$2.jsonl"
    status=0
    "$scratch/pacing" "$folder" "$2" > "$trace" || status=$?
    if [ "$status" -gt 1 ]; then return "$status"; fi
    python3 -B Tests/voice_pacing.py "$folder/cases.json" "$trace"
}
run_boundary_group controls 114
run_boundary_group mixed 146
run_boundary_group positive 267
```

Use `--plans-only` with a fresh directory to generate the same schedules without voices. The controls contain 64 noncommands. The mixed schedule has 64 directions, eight Stops and 64 noncommands. Its 72 positive cues repeat at a wider spacing using the same files. With the earlier 120 ms set this gives 336 observations, including repetitions of the same audio. Each generator schedule matched the original comparison plan exactly. Keep recordings and raw results out of Git.

The following are individual local runs with installed Apple recognizers. A direction must arrive after the core ends and before the next onset. A Stop can arrive earlier. The two right columns count false callbacks among 156 negative cues. The baseline predates the clipped interruption change below. Other rows describe experiments on disposable copies.

| Timing and decision rule | Timely directions /160 | Timely Stops /20 | False movements | False interruptions |
| --- | ---: | ---: | ---: | ---: |
| Baseline | 114 | 17 | 1 | 8 |
| Use a shorter quiet tail only after closely spaced speech with a weak release | 124 | 20 | 2 | 7 |
| Require another whole-clip reading for conflicting final directions | 116 | 18 | 1 | 7 |
| Combine both | 117 | 19 | 0 | 8 |
| Combine both and credit already measured quiet time toward the retry | 120 | 19 | 0 | 4 |
| Repeat the last executable in reverse group order | 119 | 20 | 1 | 6 |

The two runs of the identical executable disagreed on false movement. The faster timing rule also produced false movements despite passing all 35 more widely spaced checks. No experimental rapid-mode rule was adopted. Treat short spoken commands in noisy or rapid sequences as unreliable. Use typed controls when a wrong movement would matter. These are callback counts. They do not measure microphone behavior, delivery to an app or success in a game.

### Clipped interruptions

On a single audio interval the word recognizer could shorten “the bus stop” to “stop” after both recognizers had read the longer phrase. Rapid mode now ignores that clipped ending when the primary final corroborates the uninterrupted phrase on the same interval. It keeps four recent readings per recognizer. A disjoint primary Stop can still interrupt immediately even under one acoustic onset. No silence threshold changed.

On December 16, `./Tests/test-voice-decisions.sh` passed 849 simulated scenarios. A separate replay of 82 callback schedules passed, including narrowed partials, corrections and late finals. Silent file recognition passed 35/35 standard commands, 4/4 cancellation races and 8/8 file endings on the revised code. One earlier race trial under load produced no callbacks.

The four groups above on `snapshot-100` yielded **116/160 timely directions and 19/20 clean Stop intervals**. All 20 Stops arrived but one shared its interval with a stray Up. Among 156 negative cues one caused movement and five caused interruptions. The 32 mixed literal-ending cues at 146 ms produced one false interruption, down from four on the isolated baseline replay. Two additional generated sets failed audio interval preflight and are excluded.

From speech core end to callback, median and nearest-rank p95 were 142 and 202 ms for the 116 strict direction passes and 140 and 166 ms for the 19 strict Stop passes. These omit failures and do not measure visible response. Recognition varies between runs. Rapid speech, real microphone takeover and the five-second no-further-input requirement remain unverified or failing.

### A literal phrase followed by Stop

A separate 68-cue replay used Samantha, Moira, Rishi and Daniel. Each voice read four phrases alone and again paired with a real Stop: “the last tram stop”, “never cancel”, “a short pause” and “the station stop”. A separate sequence gave four directions and Stop. The gap was 170 ms. Do not pool this with the 336 observations above.

On `snapshot-128`, including the updated interruption ordering, 13/16 directions and 18/20 Stop intervals passed. One Stop interval also contained Pause and one Stop never arrived. Only 31/32 noncommands stayed quiet. Median time from speech core end to an ordered callback was 143.5 ms for directions and 142.3 ms for Stops. The same files on `snapshot-124` yielded 11/16 then 13/16 directions and 19/20 Stops both times. The results do not establish an improvement.

In a diagnostic replay the primary recognizer delivered a separate “pause” after the start of a longer phrase. Another clip produced “Stock” without a confirming Stop. Treating every later interruption as part of the preceding phrase could suppress a real Stop. These file tests did not use a microphone or measure when a receiving app stopped moving.

### Quoted words and a separate interruption

On `snapshot-143`, both recognizers could read `type “stop”` before the word recognizer shortened it to `stop` and interrupted work. Directions mode now checks the closing quote before trimming punctuation. It ignores the shortened reading only when the quoted words match the interruption and the primary final agrees on the full text and interval. An incomplete quote, an extra clause or a different interval is not sufficient evidence.

An early estimate can cover the following command. When both current readings agree where the earlier phrase ended, a primary Stop on separate voiced samples can still interrupt, even if the timestamps overlap in silence. A conflicting longer reading prevents this exception. Rejected suffixes no longer erase that evidence. Primary finals do not wait for a new timer.

Run `./Tests/test-voice-decisions.sh` for the [callback regressions](../Tests/VoiceDecisions.swift). Voice source SHA-256 `65d1b3a6` passed 914 simulated scenarios and 1,934 assertions. Separate paired tests against `snapshot-143` found:

- In 990 scripts, 642 → 974 passed. All 280 matching quoted literals stayed quiet and all 36 distinct primary finals arrived synchronously. Another 809 scripts improved from 395 to 761 passes.
- In 1,488 timing variations, synchronous primary Stops rose from 608/960 to 728/960 and partial-only deliveries from 220/480 to 320/480. None previously delivered were lost. The 48 controls included 12 false interruptions on complete quotes that no longer fired. Missing or conflicting readings still accounted for 232 failed finals.
- A separate retest reduced failures from 61/124 to 26/124, excluding seven ambiguous cases. Six punctuated introductions and 14 shortened compounds or repeated suffixes still interrupted. Six genuine later Stops were missed after an overlong partial.

These are deliberately difficult, overlapping sets of injected callbacks. Do not pool them or interpret the counts as microphone accuracy.

Silent recognition passed 35/35 standard commands, 4/4 discard races and 8/8 file endings with no late callbacks. The same [68-cue replay](#a-literal-phrase-followed-by-stop) at 170 ms gaps passed 13/16 directions, 18/20 Stop intervals and 30/32 noncommands. Only five of eight positive sequences passed. One Stop was missing. Another arrived 58 ms into the next noncommand, and a separate noncommand produced Pause. From speech core end to ordered callback, median / p95 was 146 / 234 ms for directions and 144 / 255 ms for Stops. This does not demonstrate better rapid recognition or measure when an editor stops. Check [C4, C6 and C7](Acceptance.md#feedback-takeover-and-cancellation) with physical speech and observe the receiving app for five seconds after Stop.

## December 15, 2026 · previous on-device results

An earlier checkout recognized 32 of 35 scripted commands. The missing words were “down” twice and “up” once. An unchanged timing configuration later recognized 35 of 35. Some Apple decoder segments were absent or contained “done” or “uh” in place of the direction. Neither alternative should trigger an action.

Rapid mode primes the decoder with 240 ms of zero samples before the first live or replay buffer. It adds no wait to the input clock. Voice timestamps include those samples so the detector and decoder stay aligned. With the initial timing, a sound shorter than 200 ms got 140 ms of trailing quiet. Longer sounds got 65 ms. A second cut waited 250 ms after the first, and a new onset canceled it. Extending the first wait for all longer words increased the fixed-script median to 134.8 ms in development.

| Initial timing | Matched commands | False activations | Median direction latency |
|---|---:|---:|---:|
| Fixed script | 35/35 | — | 85.8 ms |
| Fixed script, same source rebuilt | 32/35 | — | 94.2 ms |
| Shuffle 817 | 27/27 | 0/8 | 61.7 ms |
| Shuffle 442 | 27/27 | 0/8 | 55.5 ms |

The repeat dropped an “up” in three of five direction sequences. All four invalidation trials passed. In a restricted process with an empty speech inventory, the file test stopped with the setup message. The unrestricted local service reported both English models present. No assets were installed. Some earlier tests ran side by side on the same Mac. One three-way stress test overran the input queue.

### Investigating missing words

Instrumented replays tracked voice activity, decoder outputs before filtering, calls to finalize a phrase and completion times. The initial timing missed an “up” with no output from either decoder in the affected interval. Both the audio timeline and the calls to finalize were ordered. In ten repeats of the first 1.65 seconds of the direction file, the analyzer's reported range ended about 10 ms before each requested boundary. Nine of ten “up” commands arrived.

Shortening the same file to 1.56 seconds made end-of-file finalization overlap the second cut in four of four runs. All eight commands arrived. This separate file-replay race was addressed after the timing comparison below. It does not explain the observed mid-stream loss.

| Diagnostic variant | Four direction sequences | Shuffle 817 | Shuffle 442 |
|---|---:|---:|---:|
| Initial 140 ms short-word wait | 23/24 | — | — |
| 200 ms wait, second cut 250 ms later | 24/24 | 26/27 | 27/27 |
| 170 ms wait, requests serialized after an extra buffer | 24/24 | 26/27 | — |

Each shuffle in this diagnostic table rejected all eight noncommands. Both alternatives missed the fourth word of shuffle 817 at 196 words per minute. One decoder produced “done” for “down”. The other emitted no matching word. With the 200 ms wait and the second cut timed from the last voiced sample, that particular sequence passed 9/9 once. It became a regression case. Seeds 1709 and 6131 were reserved for independent tests.

### Sequential validation on macOS 26.7.3

The revised [Voice.swift](../Sources/Voice.swift) waits for 200 ms of quiet after a sound under 200 ms in rapid mode. Longer sounds still require 65 ms of quiet. The optional second cut comes 390 or 320 ms after the last voiced sample, respectively. This preserves the leading silence for the next word. A new onset cancels the cut. Sentence timing is unchanged.

The probe used a single optimized build from source SHA-256 `831e35600bd2881653176f7cfc869e6c432b4a002a9dca8c4f0b2b0e3527ffd9`. All tests ran in sequence with the existing local speech assets. Direction and Stop times are medians from the waveform boundary to the first matching transcript. Missing commands count as failures and are excluded from the latency statistics.

| Revised timing | Matched commands | False activations | Directions | Stop |
|---|---:|---:|---:|---:|
| Fixed script 1 | 35/35 | — | 84.9 ms | 30.4 ms |
| Fixed script 2 | 35/35 | — | 86.8 ms | 30.3 ms |
| Holdout 1709 | 24/27 | 0/8 | 33.2 ms | 34.8 ms |
| Holdout 6131 | 25/27 | 0/8 | 31.9 ms | 35.0 ms |
| Regression 817 | 26/27 | 0/8 | 41.7 ms | 25.2 ms |

All four invalidation tests passed. The two fixed runs had no callbacks after cancellation. Holdout 1709 missed “up” at word 3 of trial 2 and words 6 and 7 of trial 3. Holdout 6131 missed “down” at word 6 in trials 2 and 3. The regression run missed “up” at word 3 of trial 1. Across the five scored runs, 145/151 commands arrived, including all 23 Stops. No wrong direction fired.

Across both fixed runs, “up” improved from 17/20 to 20/20. Median time for recognized instances rose from 156.7 to 211.1 ms. The median for all matched directions stayed near 86 ms, while their 95th percentile rose from 164.4 to 220.9 ms. The 95th percentiles use the nearest rank. The older run omitted three misses from its latency calculation.

### Which timing to keep

After the revised runs, the original recognizer replayed the exact same new audio files. Source SHA-256 was `5f55804e323d7e4b63d65f326f752109eba58302a391e1425310343d6f980c49`. Both versions rejected all 16 negative controls. Each recognized 9/12 instances of “up” on these new files.

| Comparison | Initial timing | Revised timing |
|---|---:|---:|
| Holdout 1709 | 25/27 | 24/27 |
| Holdout 6131 | 23/27 | 25/27 |
| Both holdouts | 48/54 | 49/54 |
| Holdouts, two fixed tests and regression 817 | 142/151 | 145/151 |
| All matched directions, median | 79.8 ms | 78.9 ms |
| All matched directions, 95th percentile | 159.1 ms | 220.9 ms |
| All Stops, median | 40.0 ms | 30.4 ms |

The revised timing was retained because it missed fewer commands with similar median direction latency and no false activations. **Intermittent misses remain unresolved.** Longer delays for short words are a measurable cost. The holdout improvement was one additional command across two scripts. Scheduling, replay order and recognition state could explain that difference. The aggregate includes earlier fixed and regression runs from the initial timing, with no randomized order between versions. These results cover a single synthetic voice. They cannot establish general reliability, live speech accuracy or end-to-end desktop speed.

### End-of-file regression

On the same synthetic 1.56-second cut, the file path now waits for an outstanding phrase boundary before ending recognition. Stop invalidates the pending work and late level callbacks cannot start a new cut for that replay. The live microphone path does not wait for the end of a file.

With a temporary timing probe around the analyzer calls, the number of overlapping finalizations fell from four of four to zero of four. The old end-of-input calls started about 17 ms before the outstanding boundary returned. All eight commands arrived on each version. Interrupting the wait produced no late callbacks, and recognition restarted successfully. On the revised source, the full fixed trial matched 35/35 and the four invalidation trials passed. This change addresses shutdown ordering. The intermittent mid-stream failures remain open.

Use `Tests/test-voice-end.sh` with an installed Samantha voice, FFmpeg and Python 3 to check delivery and late callbacks on that clip. The uninstrumented test cannot measure overlap itself. To reproduce the diagnostic, time entry and exit around the two analyzer finalization calls in a temporary copy and check that the intervals never intersect. A different voice version may move the last speech boundary outside the chosen cut.
