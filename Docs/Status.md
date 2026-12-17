# What remains to be tested

These are historical test notes. Labels such as `snapshot-001` distinguish earlier source versions used for individual trials. They are local reference labels. Recheck the relevant behavior on your current build before relying on a result.

## Live Excalidraw checks on 4396dc2

FRIDAY opened the command palette, searched within it, and opened the real Mermaid editor on a reviewed Return retry. The initial Return stopped after the whole display changed. The newer review checks can distinguish a menu-bar-only change while keeping the same editor and checking the desktop below the bar. That branch still needs a live trial.

A later live Command-Return attempt on the same approved build reproduced the whole-display refusal after review. The test verified the Insert shortcut and the same focused editor. The location of the changed pixels was unknown. Current source checks the complete verified recipient window for an explicit, standalone local key with a focused editor. It checks the same capture stream, exact field and document identity, visibility, fresh pixels and geometry again before posting. This keeps visual changes inside the window relevant to review and allows unrelated desktop changes outside it. Test the current build on the real editor before relying on this route.

The recorded Chrome document identity was valid in that trial. Current code additionally pins the focused page’s Accessibility ancestry and address for reviewed keys and autonomous steering. An established page identity must survive the final input check. Test a same-address tab switch, a frame replacement and a return to the original editor. A reload that preserves all observed identities and pixels remains undetectable by those observations.

Offline tests reproduced two refusals in the reviewed editor path with a synthetic cursor. A cursor with rounded edges failed the rectangular shape check, and a consistently faint edge appeared to change size between polls. The scoped review now compares exact pixels from approval through the final keyboard callback. A continuous thin mark can start one bounded wait. The original pixels must return before input, and the final callback checks ownership, editor and document again. The original live refusal has no retained pixel evidence, so its cause and the result of a new Excalidraw insertion still need verification.

Reviews now admit one approval from the control created when that review armed. Dismissing or consuming the approval invalidates that control. The headless bar tests cover replacement, duplicate delivery and detached controls. A live click and an Accessibility press on the newly presented control still need verification.

The Mermaid editor reported a writable selection range. Select All returned from the write and then timed out waiting for the full selection. Independent reads found the same focused editor, unchanged default source and a caret with no selection. For explicitly requested shortcuts in a verified web editor, FRIDAY now chooses one process-directed key chord before dispatch. Native editors retain their range setter where supported. Both routes require a complete selection receipt before dependent typing. Retest selection, fresh preview, insertion and an independent object edit in an isolated browser profile.

## Live checks on snapshot-210

Two fresh TextEdit trials verified Stop after the earlier interrupted observation. During entry of typed Stop, the receiver grew by 136 characters. The indicator appeared 50.8 ms after confirmation. The button trial showed 80 characters of progress during inspection and a 23.1 ms response after pressing. Both measured zero additional characters from the final pre-action sample through 103 reads spanning over five seconds. Each then accepted a fresh edit exactly, in 293 and 355 ms respectively. Receiver samples do not establish the OS event posting time.

A live isolated browser trial observed a selection change and a rightward move of all three measured shapes, by approximately 3.0, 3.0 and 3.5 pixels. Four labels remained visible after Escape. The shape centers missed the strict uniformity check, so no Undo was attempted. Verify individual edits independently of selection and viewport changes.


The real trim command opened the native chooser. The first process-directed shortcuts did not expose a folder sheet. An operator test sent Command-Shift-G through the normal session event stream with the chooser focused. The app reported a takeover, and the chooser closed before selecting a file. This was a generated keyboard event. It leaves physical keyboard behavior unverified.

Later source tracks the exact panel while it is awaiting user selection. The input monitor checks the active panel or its attached sheet and the window under each pointer event. Input outside that scope still triggers takeover. The Save dialog starts in the selected source directory. The two dialogs need an end-to-end test. A separate direct call to the export engine cut a four-second silent movie from seconds 1 to 3 in 222 ms. An independent decoder verified frames 30 through 89 in order with their presentation times and orientation intact. The test exercised local media processing without a timeline editor.

One isolated, signature-verified controller reported Accessibility, Screen Recording and Microphone enabled after restart. In a fresh TextEdit document the arrow panel appeared after 163 ms, with all 32 shaft samples matching. The drawing cleared and Down moved the actual caret from 0 to 19 in 248 ms. The contents stayed unchanged and the test editor quit. Voice and cloud sharing remained off.

In additional offline testing, the steering feedback check accepted a blinking caret as progress. A new comparison requires extent along both axes. It keeps the existing contrast and sample thresholds. A moving line with two separated edges still qualified at three display scales. A larger unrelated animation can still satisfy the visual check.

### Subsequent local file fixes

In an isolated test, choosing a destination after the source had been replaced allowed the exporter to read the replacement. The source identity is now checked before export and again before publication. The codec tests also cover the physical spelling of temporary directories where Foundation shortens an absolute path. Linked folders are rejected. The app releases Command-D for the lifetime of a drawing or movie picker and rejects events from older registrations. Retest both file panels, including cancellation, using a real keyboard. The running build predates these changes.

A separate test moved the destination and recreated its old path during rendering. Cancellation left a partial file in the moved folder and could affect a new file at the old location. The updated exporter stages outside the selected folder and checks the render, source and destination identities before publishing. Local tests covered moving the folder with and without cancellation. If no private temporary location exists on the selected volume, export stops. No external drive has been tested.

An intermittent 30-second movie test timeout also reproduced during fixture generation alone. The asynchronous frame writer stopped advancing. The updated test retries a refused frame with the same timestamp for at most two seconds. It retains the original suite deadline. Five consecutive native suites passed on generated media.

## Live checks on snapshot-196

After a restart the running app reported Screen Recording, Accessibility with event posting, and Microphone enabled. These tests used local controls with the microphone idle. No cloud requests or video recording were involved.

* In a disposable TextEdit document, the overlay appeared after 183 ms with 32 of 32 samples matching. Down moved the caret to the expected position in 256 ms. A separate typed list produced all 12 expected positions in order, first at 124 ms and last at 785 ms. This measures execution of given directions, without visual planning.
* The first typed Stop appeared after 51.8 ms. Text did not grow between the last pre-confirmation sample and the end of a 5.04-second hold. The observer stopped before it could confirm the subsequent command. Its exact test draft was cleared without submission. The original document was later found saved. Its window could not be identified for cleanup.
* A fresh trial advanced by 160 characters during command entry. The Stop indicator appeared 57.5 ms after confirmation, with zero text growth from the last pre-confirmation sample through a 5.00-second hold. A fresh Select All and type command matched exactly at 304 ms. The isolated editor saved and quit. Receiver observations cannot establish OS posting times.
* An independent operator repeated the test in another isolated TextEdit instance. Text advanced 144 characters during Stop entry. Stop appeared after 52.0 ms with zero additional characters over 104 reads spanning 5.04 seconds. The next command matched exactly at 336 ms. The saved test editor quit.

### Changing instructions during typing

The confirmation handler now checks direct interruption commands before parsing a possible screen question. With a synthetic field, median Stop classification fell from 0.446 ms to 0.044 ms across timed samples. A separate 5,760-input comparison found no change in classification. Neither measurement includes AppKit delivery or verifies the final event seen in the target app. Keep measuring the native Stop button and the command field separately.

A separate trial used the Stop button through its Accessibility action while Fast typing advanced by 288 characters. The indicator appeared in 23.7 ms. There was zero growth between the last sample before the press and 102 reads over 5.02 seconds. The next edit completed exactly after 200 ms. This checks the button dispatch path independently of the text field and the microphone.

Two additional live runs corrected text in progress, selected Deliberate and Fast during a second stream and submitted Stop. The replacements were exact at 214 ms and 110 ms. In the first trial the observer saw no extra source text. In the second the source grew across the correction. In both, the time to receive at least 36 more characters fell from about 1.49 seconds on Deliberate to under 30 ms on Fast. The samples include variable burst sizes and observer delays. They are unsuitable for extrapolating a sustained rate.

Stop appeared after 43 and 48 ms. The first run passed the zero-growth check. In the second, more text appeared between the last pre-confirm sample and the read completed 32 ms after confirmation. No further growth was seen during a five-second hold. The strict Fast interruption criterion remains open. These trials do not exercise spoken commands.

A further trial measured 18 extra characters across the correction and 18 across Stop. No growth followed either first post-confirmation read. Stop appeared at 65 ms. The last pre-confirmation value read finished 5.54 ms before the observer invoked confirmation. The next value read finished about 39 ms after invocation. This timing does not establish when the app posted the input.

An independent headless reproduction identified a separate failure. A confirmed instruction could be superseded while its input field was closing, then restart after a Stop or takeover. The session now rejects a superseded submission and checks cancellation immediately before each new key, selection and text burst. Test this with actual rapid typing, pending key holds and speech. Keep the same strict receiver check and distinguish event submission from editor delivery.

A later receiver check found the exact correction at 108 ms. Stop appeared after 54 ms. A final 18 characters crossed the call boundary. The last change fell between 0.49 ms before and 2.95 ms after invoking confirmation, which returned at 13.10 ms. No later growth was observed over 5.06 seconds. The final event’s posting time relative to cancellation is unknown. The strict zero-growth check remains open.

## Steering and export

A separate optimisation scans each distinct captured image once per move. Tests exercised 10,976 synthetic observation traces and found matching results before and after the change. On generated 1920 × 1080 frames with low colour noise, median local comparison time across 11 polls fell from 25.09 ms to 2.37 ms. With six distinct animation frames it fell from 42.28 ms to 14.43 ms across 18 polls. Encoding still took about 8 ms. These are CPU-side measurements. They exclude capture, model transport, input and receiver response.

The visual steering loop previously ended when an arrow left the window unchanged. Later source recognizes that case using fresh observations of the same frame spanning 250 ms. A second key requires a different direction and renewed checks of the exact window, focus and frame. The earlier key still counts toward the limit. A stalled capture, a replaced frame and an animation that merely returns to its starting pixels are handled separately. The automated tests use synthetic observations. A real mixed sequence of successful and blocked moves still needs verification.

In a live isolated Chrome window, both application and system focus initially returned no element. After reading the application role, a focused group in the same window was present by the first 38 ms observation. The group had read-only text selection. Six further read-only checks of the steering code confirmed stable identity, geometry and window ownership. These checks ended before image capture or model requests. No system settings changed. [Chromium's application role getter](https://github.com/chromium/chromium/blob/main/chrome/browser/chrome_browser_application_mac.mm#L360-L375) can enable delivery of accessibility data.

When a new editing or steering request lacks a focused element, the controller reads the application role and allows up to 180 ms for a control to appear in the same document and window. It never rebinds an approved destination. Steering rejects writable text selections, including in custom controls.

The running snapshot-210 build supports typed window steering and local movie trim. Later source also accepts a bounded spoken steering goal in regular voice mode. The loop tests use synthetic observations and decisions. Test a real, identifiable window with a benign goal. Independently count keys, goal progress and changes to the receiver. Switch documents during a decision and check both windows for stray input. Measure time to first response, sustained moves per second and the last event after Stop. A changed image alone cannot establish that an action succeeded.

A separate generated-audio test routed four of five spoken goals through the ordinary local recognizer and steering parser. Successful final matches arrived 292–295 ms after the synthetic endpoint. In one case the recognizer replaced the opening verb with a different word. A move budget still reserved the restricted route. A negation and an out-of-range count were rejected, and a separate Stop was recognized. No live microphone, request, review, keypress or game was involved. A new steering request must cancel the existing review even when the replacement cannot run. Test for stale finals and stale approvals.

The trim tests use generated H.264 MOV files with and without sound. They compare decoded frames, compressed timestamps and the original file hashes. Additional silent MOV, MP4 and M4V inputs cover four orientations each. The tests compare 48 output frames with their source images, including an asymmetric marker to detect flips. A source with four seconds of audio and two seconds of video exposed false successes, including a single synthetic black frame. Source and output segment checks rejected the two faulty cuts and retained all 37 valid comparison cuts. Both versions had a median export time of 62 ms on those short clips. Repeat through the actual panels. Check cancellation during selection and export, refusal to replace a file and playback of the result. HDR, long footage, other codecs and editor integration remain open.

## Drawing through the command bar

Two supervised text instructions on snapshot-189 failed before preview. In a later live run on the snapshot-196 source tree, FRIDAY received separate typed drawing and revision requests. The first preview appeared in 1,886 ms. The revised color appeared in 691 ms. Both intervals start at confirmation and include provider time. The revision changed 3,547 of 64,000 sampled pixels. The resulting document contained three circles, two arrows and four text objects. These observations cover one drawing.

With a one-time clipboard approval, FRIDAY pasted the result into a new isolated Chrome profile on the real Excalidraw site. The blank canvas changed and two labels appeared in the expected layout. Escape, Tab and Shift+Right did not move a single item. A named click was refused at a nonzero window origin. In one attempt to use full screen, FRIDAY reported an error by 215 ms. The same focused document reported full screen at 344 ms, still below the toolbar. Both exits succeeded. The updated transition checks still need a live retest.

A separate whole-selection nudge moved two measured labels by approximately six and five pixels. Undo changed the selection but failed the position check. No second Undo was sent. In a new trial, select all and move right shifted the two labels by four and five pixels. Moving left returned both to their exact starting positions for that trial, with no above-threshold changes in the sampled region. Single-object selection and verified Undo remain open. Use an unrelated layout for the next test.

## Live checks on snapshot-189

One controller ran on December 16 UTC after a restart. Sharing stayed off. Only the two spoken trials used the microphone. The voice checks used the built-in speaker, which tests an acoustic path through the room. No audio, transcripts or video were saved.

| Receiver | Observed outcome |
| --- | --- |
| TextEdit during typing | The microphone opened, the text advanced and the observer requested a spoken Stop. No voice Stop was confirmed within 3.2 s. The observer intervened and verified mute at 4.55 s from the start of the trial. Speaker onset was not independently established on failure. Possible overlapping speech leaves the cause unresolved. |
| TextEdit in directions mode | One spoken Down moved the caret exactly one line in 1.102 s from the synthesis request. FRIDAY reported Done. The microphone was off by 2.056 s from the start of the trial. The observer restored ordinary mode and verified unchanged text. |
| Visual feedback and keyboard | The arrow appeared in 216 ms with 32 of 32 shaft samples matching. After clearing it, a Down key moved the caret to the expected position in 165 ms. A separate typed sequence delivered 12 ordered movements in 789 ms with a stable finish. |
| QuickTime playback | The first advance was observed at 451 ms. After seven increases and one Pause, the observer lost contact briefly. The same 12-second silent clip later remained at 1.943 s for 1.528 s with a Paused reply. Pause latency remains unknown. |
| QuickTime seek | FRIDAY could not confirm its single 50% request. The same paused clip later held at 6.013 s for 1.472 s. No second seek was issued. Both disposable players closed and their clips were removed. |

### Interruption and steering follow-up

One quiet speaker-to-microphone retest on the same running build interrupted ongoing typing. FRIDAY showed Stopped 1.439 s after synthesis began and 538 ms after synthesis finished. The microphone turned off without the backup control. The receiver still changed after synthesis ended, then held steady for 5.126 s after the interruption. A saved prefix was found later. The original observer could not verify autosave and the follow-up could not identify the original window for cleanup.

In a separate independent TextEdit test the first correction appeared in 142 ms and matched exactly at 192 ms. In another stream in that test, at least 36 characters arrived in 1,493 ms on Deliberate and 25 ms on Fast. Typed Stop showed in 53 ms. The text grew between the last sample before submission and the first subsequent reading at 26 ms. That fails the strict zero-growth test. The observer cannot distinguish a previously dispatched edit from a fresh one in that interval. No further changes appeared over five seconds. The test editor saved and closed.

### Fast typed interruptions

In three additional live TextEdit trials on snapshot-189, each last sample taken 5.6–6.1 ms before confirmation differed by one 18-character burst from the first sample 26–31 ms afterward. The Stopped indicator appeared after 47–60 ms. No additional text was observed between the first post-submit sample and that indicator. Two five-second holds stayed unchanged. The third lost the receiver during the hold. The strict criterion remains unmet.

The revised bar gives the session the confirmed command before clearing the field and changing focus. A confirmed Stop now cancels work before that UI transition. Other commands retain their normal focus handoff. A draft alone does nothing. The workspace regression asserts cancellation of the running task at the dismissal callback. The old observations cannot establish when the operating system posted or delivered an event, and the new order needs a live retest.

### Retesting a seek

Use a newly paused local clip with known duration and one writable playhead. Note its position, request a different percentage once and check the resulting position and receipt separately. An observer interruption invalidates latency measurement. Recheck the same document without another command. The updated reader permits a rounded position to settle and reserves a final confirmation poll. Two matching samples on the original paused target are required. Generated tests cover late arrival and transient reads. The true cause on the live player and the updated receipt remain unverified.

## Live vision and interruption checks on snapshot-183

On December 16, 2026, a signed development build ran alone on macOS 26.7.3. Independent observers used Accessibility to operate the floating bar and inspect a disposable TextEdit document. The observers rejected a change of target. No recording was made.

| Test | Measured result | Limits |
| --- | --- | --- |
| Visual feedback and keyboard input | Arrow visible at 177 ms. All 32 shaft samples matched. The next Down key moved the caret from 0 to 19 in 251 ms. | One local document. |
| A typed correction during typing | The receiver grew during entry. First effect in 156 ms, exact replacement in 205 ms. | Accessibility submitted the correction through the bar. |
| Timed question while typing | The text grew in each of three seconds. A four-view window-only question returned the correct visible answer in 6.12 s from submission, including the observation interval and local verification. | One binary question. A prior attempt stopped before any model request. The operator disconnected after the test. |
| Stop button | All eight interruptions succeeded. Median 27 ms to the Stopped indicator, range 21–40 ms. No observed additional text for five seconds after any press. | Accessibility pressed the button during local work. Spoken Stop remains open. |
| Direction list | The second trial showed 12 positions in order over 748 ms. | Interrupted during the final stability check. This measures a typed batch, with no board recognition or planning. |
| Microphone | One speaker direction produced no observed movement. A separate spoken Stop trial aborted before speech and confirmed mute. | Cause unknown. Repeat with the receiving document in the foreground. |
| Playback | A silent clip advanced six times, starting at 426 ms. The observer lost the playhead after Pause. A separate check found nine stationary readings over 1.48 s. | The pause latency and absolute seek were unverified. Confirm both in the updated app. |

### Repeating the checks

Use a new, uniquely named local text file and one signed controller. Keep the microphone off for typed checks. For a correction, start a long local typing task, confirm actual progress, enter a new instruction through the bar and check the exact text. For Stop, vary the delay after the first observed change. Compare the last text at submission, first reading afterward and every reading over the next five seconds. Count any lost focus, late change or incomplete cleanup as an incomplete trial.

For a separately authorized visual check, keep only disposable content in the target window. During a long local typing task use a timed [read-only question](TaskQuestions.md) about what changed. Record the ground truth for each interval independently. Check the visible answer while the task is still active, stop the task and disconnect. Keep images, text, audio and raw receipts out of Git. Repeat on unfamiliar changes and layouts before claiming general visual understanding.

See [speech checks](Speech.md), [interaction tests](Interaction.md) and the [acceptance matrix](Acceptance.md). File-based recognition measurements exclude microphone latency, physical input and the receiving app.
### Speech retest on snapshot-189

The standard synthetic probe matched 35/35, with a median first transcript delay of 132 ms for directions and 83 ms for Stop. Four takeover checks passed. Eight end-of-input checks passed with no late callbacks. The harder generated speech check used 190 ms between spoken cues. A strict pass requires the sole correct callback during the cue interval.

| Measure | Result |
| --- | --- |
| Intended Stops | 10/10 callbacks, 9/10 strict intervals. An earlier Up arrived in the remaining interval. |
| Strict Stop response | Median 153 ms and p95 270 ms after the louder acoustic core. |
| Strict directions and pace changes | 29/41 directions and 9/9 pace changes. |
| Negative controls | 110/118 quiet. Five false Stops, two false Cancels and an unintended Right. |

The same six files with false reactions produced eight false reactions on snapshot-188 and eight on snapshot-189. Seven matched across both runs. This is a selected subset. The sample does not establish a general error rate. See the [synthetic speech protocol](Speech.md) for file generation and timing. None of these measurements include real microphone latency or the target app.

## Typed Stop and resume on snapshot-174

On December 16 an independent operator used the ordinary floating bar and a new disposable TextEdit file with the microphone and sharing off. A busy preflight deferred one attempt. During the next attempt TextEdit received 96 more characters as the operator entered Stop. The Stop indicator appeared 30 ms after submission. The final text matched the last pre-submit sample and stayed unchanged on 109 checks over the next 5.04 seconds. A fresh replacement appeared in 212 ms and finished in 282 ms. The saved file matched. Cleanup did not confirm that the test editor had quit, so the overall run remains incomplete.

In a separate trial, the button stopped three active typing tasks within 22 ms each. None gained text across five seconds of observation. The fourth task lost focus before the observer issued Stop. Separately, two named clicks on TextEdit’s Italic control toggled it on and off in 214 and 210 ms, verified against the same control with an empty selection. These checks used desktop Accessibility to operate FRIDAY and observe the receiver. They do not measure spoken Stop or the appearance of a rendered video frame.

## Live verification on snapshot-174

The ordinary isolated app was the only running controller. On two separate disposable TextEdit documents we shuffled distinct words into three rows and asked FRIDAY via `/window` for the pair in a specified row. The answers never appeared in the questions. Both visibly matched the requested pair, first in the middle row and then in the last row. From submission through independent image capture and recognition the checks took 2,586 and 2,432 ms. Both documents stayed unchanged. We disconnected after each and verified the bar had returned to on-device operation with the microphone idle. These are two single-frame reads. Concurrent questions during action, moving scenes and general desktop planning remain open.

In a separate local test the text length rose from 96 to 160 to 216 characters while the observer entered a new instruction in the command bar. The first visible effect of submitting the correction took 119 ms and the exact replacement appeared after 186 ms. In a second stream, Stop was visible after 27 ms. Neither the correction nor Stop showed further growth of the superseded text. Both held for at least five seconds and the saved bytes matched. Two earlier attempts lost editor focus, once during the hold after a correct replacement and once before input. Both are interrupted trials. The successful run used the bar’s Accessibility interface. It does not measure physical typing or speech.

## Streaming previews

Slow foreground checks could leave an obsolete preview in front of each newer one. The stream now keeps at most one unread preview and reads its latest text after validation. Provider, cost and action events remain separate. In a local transport test with three trials per condition and a 530 ms scheduled response, median delay beyond the scheduled end fell from 521 to 45 ms with an 85 ms simulated validation. At 130 ms it fell from 1,062 to 44 ms. With no delay it changed from 7 to 8 ms. Run `Tests/test-stream.sh` for ordering and cancellation checks. The live results above predate this change.

## Input and playback on snapshot-174

The visible arrow appeared at 234 ms. Independent observation found all 32 sampled shaft points and verified removal. In the same TextEdit trial the caret moved from 0 to 19 in 116 ms and the saved file stayed unchanged. A grouped request for 12 arrow keys moved through the expected 12 positions from 100 to 775 ms. One earlier attempt lost focus after reaching the correct position. A separate Stop series lost focus after 3.8 seconds of the first hold. It recorded 33.7 ms to the first Stop and no further text in 77 checks. These interrupted trials do not count as passes. This measures a real keyboard receiver. Game decisions and sustained use remain open.

An independent live test asked FRIDAY to play a disposable silent movie in QuickTime. FRIDAY declined because it could not identify a stateful Play or Pause action. After verifying the single named Play/Pause checkbox and playhead, the observer issued two named click requests through FRIDAY. The playhead advanced on seven readings with the first motion detected at 405 ms. The second command returned it to a stable pause at 1.864 seconds, starting 192 ms after submission and held for 1,396 ms. The checkbox changed from 0 to 1 and back to 0. Retest the new ordinary playback requests separately from named clicks. Seeking, editing and export still need live checks.

After two busy-desktop preflights, an independent read-only run using the detector from snapshot-176 resolved the same QuickTime checkbox and timeline on three consecutive checks. All three reported the correct paused state and document. This exercise did not issue a playback command or change the running app.

## Window capture follow-up

Two live single-window questions on snapshot-171 produced no verified answer. The first observer stopped on an extra window. The second confirmed the original document and field were unchanged, and FRIDAY declined the read after 348 ms. We disconnected after both. These measurements do not identify whether either request reached the provider.

An independent local capture using the same window checks reproduced 0 of 20 successful validations even though all frames were fresh and focus was stable. A nonmodal single-button dialog appeared above the close, minimize and zoom buttons. With [title control validation](TaskQuestions.md) the same probe passed 20 of 20 checks, obtained the first frame after 308 ms and rejected a moved target. No image was transmitted in this probe. The ordinary app follow-up is recorded above.

## Live verification on snapshot-171

The ordinary isolated app was the only controller. After a user-approved restart, the bar reported capture readiness. In a new disposable TextEdit document, the first exact text appeared 117 ms after command submission. Its replacement appeared after 265 ms. Both matched at completion and the saved bytes matched. These times exclude the time to enter the instruction.

In another document FRIDAY preserved a literal sentence containing the word “stop.” The editor grew by 136 characters during entry of a new Stop instruction. Stop was visible after 46.7 ms from submission. The last sample before submission and first sample afterward had the same length. Nothing else arrived over 101 observations in 5.017 seconds. The next edit and save succeeded. This is one typed interruption. Voice timing includes additional recognition delay.

Two attempts to enter a correction while typing lost the target before submission. Both stopped. The command bar still had a partial or complete unsent instruction. We cleared only the exact test text. The cause of the window loss remains unknown. An independent formatting trial declined to send input when the desktop was busy. Retest both on an uninterrupted desktop.

For the new [single-window question](TaskQuestions.md), a standalone capture probe got a fresh frame in 317 ms, accepted the same window and refused a moved one. Another run failed 20 consecutive combined scope and freshness checks. The checks did not establish which condition failed. Keep testing repeated capture separately from any provider answer.

## Live verification on snapshot-165

An independent test used FRIDAY’s bar to click the Bold control in a new rich text document. The same control turned on after 273 ms and off after 169 ms. Both states held for at least one second. The file did not change. This verifies a native action on a named target. Canvas mouse events require their own check.

One typed request for twelve arrow keys moved a real caret through twelve expected positions, from 122 ms to 812 ms after confirmation. The observer checked only the exact field’s selection during motion and revalidated the window, field, text and file afterward. The earlier observer sampled only ten of the twelve intermediate states. This is a grouped keyboard command in TextEdit, so it cannot be scored as game play or speech recognition.

A text-only OpenRouter test through the ordinary app generated a landscape in 1,134 ms and updated its colors in 891 ms. The preview changed at 3,998 of 64,000 sampled pixels, warm samples fell from 3,919 to zero and Undo became available. A prior, more detailed request paused for an unknown reason. No speech or screen images entered these requests. The connection was closed at the end. Model adherence on a broader set and external editor import remain open.

The separate speaker-to-microphone check passed one command in directions mode. The built-in speaker played a synthesized Down. FRIDAY showed Done and the TextEdit caret moved exactly one line. The 1,100 ms interval starts at the speech synthesis request, including playback. The microphone returned to idle at 2,319 ms after activation and regular commands were restored. This does not measure conversation, microphone Stop or time from speech end.

A read-only probe found that the standard Minimize button in a new TextEdit document had no title or description. It exposed a specific subrole and localized role description instead. Verify that a named request matches the exact button owned by the focused window. Remove the label or substitute a different button after the scan and require refusal. The updated lookup still needs a live button activation test from a rebuilt app.

The ordinary macOS app ran alone after setup and restart on December 16. An independent driver entered typed commands through Accessibility on the bar. Only FRIDAY produced input in the disposable TextEdit documents. Sharing and the microphone stayed off for the following table. Times run from the control action to an external observation. They exclude physical keystrokes and speech recognition.

| Check | Observation |
| --- | --- |
| Editing | Text appeared in 103 ms and its replacement in 317 ms. The saved bytes matched. |
| Steering during typing | An independent run observed 104, 160 and 216 characters during command entry. The correction first affected the editor at 135 ms and was exact at 185 ms. A subsequent Stop showed at 37 ms with no observed growth. The saved bytes matched. |
| Typed Stop | Stopped appeared at 49 ms. The receiver stayed unchanged for 5.01 seconds across 102 checks. A new edit succeeded. |
| Stop button | The four uninterrupted trials showed Stopped at 24, 32, 25 and 42 ms. All held the same text for at least five seconds. An earlier run lost focus during the third hold and a separate steering run lost focus during its hold. Neither interrupted run counts as a pass. |
| Arrow and key | The arrow panel appeared at 176 ms. All 32 sampled points on its shaft matched. The panel cleared, the caret moved from 0 to 19 and the file stayed unchanged. |

The mixed three-voice file test used seed 483139 and 12 cues per clip. At 190 ms quiet gaps the listener delivered 34/48 timely directions and 4/6 Stops. One direction fell into a noncommand interval. At 330 ms it delivered 35/48 directions and 6/6 Stops with no callbacks on the 18 noncommands. No clip passed in full at either spacing. See [speech measurement](Speech.md#testing-shorter-pauses).

The subsequent draft change moves editor reads off the main actor, waits on a possible spoken Stop and checks cancellation before selecting. In an injected slow-editor test, a Stop scheduled 25 ms after starting selection ran at a median 27 ms, compared with 183.5 ms previously. Unwanted selections fell from 10/10 to 0/10. These are simulated delays. Repeat against a real editor and speech input after updating.

## Local checks on snapshot-165

Both isolated builds and the offline suite passed on 16 December 2026. `Tests/test-voice.sh` matched 35/35 synthetic commands. Median first recognition relative to the estimated phrase end was 81.2 ms for Stop and 131.2 ms for directions. `Tests/test-voice-race.sh` passed all four file trials. `Tests/test-voice-end.sh` matched 8/8 commands with no late callbacks. The test audio came from the installed system voice. These timings exclude microphone input, desktop event delivery and visible response.

In an independent simulated navigation check, a possible Stop could still let a launch, activation or fallback reopen proceed. The updated test injects an interruption at each of those boundaries. A control case permits all three phases. A live voice interruption while switching apps still needs verification.

## Live checks on snapshot-163

On 16 December 2026, the isolated ordinary build started alone after restart with local controls, a captured screen frame and working event delivery. A typed command entered disposable text into TextEdit in 133 ms. A select-all and replacement took 279 ms. Both timings run from command confirmation to the first exact receiver observation. The saved file matched. The microphone was idle and cloud sharing was off.

One Stop press during typing reached Stopped in 38 ms with no observed text growth for 5.03 seconds. A focus switch interrupted the next edit. This is a partial measurement. Keep the four-run timing target open. Separate retries encountered a late verification after 16 of 23 bytes and a missing editable field. The app paused. An arrow panel appeared in 164 ms, but document identity was lost before the geometry check.

Changes after this build require separate desktop tests. A late positive editor check can now trigger one fresh check of the same destination, text and selection. No input is repeated. During a possible spoken Stop, a pending review cannot complete and a new model request cannot be reserved. After withdrawal, verify the target again. Run `./Tests/test-workspace.sh`, `./Tests/test-keys.sh`, `./Tests/test-core.sh` and `./Tests/test-task-question.sh` before a supervised run. These checks cover the decision logic. Test real speech recognition, physical Stop, changed focus and the saved receiver separately.

## Live checks on the isolated build

The ordinary app built from `snapshot-161` reached local readiness on one Mac after granting access and restarting. An external driver submitted typed commands to FRIDAY’s real bar. Only FRIDAY edited the disposable TextEdit documents. The driver checked the receiver, the saved bytes and the app’s reported state. These diagnostics do not qualify as a user-operated demo.

- The first exact edit appeared after 122 ms and its replacement after 270 ms. The saved file matched. A different task verified the arrow over a phrase, sampled 32 points on the shaft, removed the overlay and moved the caret to the next line.
- A typed Stop took 52 ms from command confirmation to observing Stopped. The editor stayed unchanged for 5.05 seconds and accepted another edit. In a separate steering test the running edit continued during correction entry, the replacement was exact at 207 ms and stayed in place for five seconds. Other attempts lost focus during observation.
- Four uninterrupted button trials showed Stopped after 128, 134, 127 and 117 ms. No additional characters were observed in five seconds per trial. All four missed the 100 ms target. About 101 ms elapsed inside the Accessibility press. This measures the round trip and observer checks. Physical mouse-down, display presentation and final event dispatch need independent timing.

The source now routes a press of the dedicated Stop accessibility control directly to its existing action. Test again on a new approved build. Check the live receiver as well as the handler. The new drawing checks require a later frame to retain the line that was actually verified. Real drawing on unfamiliar surfaces remains open.

This project is under active development. The [acceptance matrix](Acceptance.md) defines the goals. Historical results from isolated test windows or speech replay cannot establish parity for a downloaded build.

## Offline checks after the supervised build

The changes below follow the isolated build from `snapshot-161`. The checkout and the previously launched app are different versions.

- Before sending a snapshot or sequence, and before displaying the answer, finish pending focus checks for that question. A later, quicker check cannot overrule an earlier denial. Cancellation must remain independent of the outstanding check.
- An explicit request to ignore prior history omits previous turns and remembered click locations from that request. Asking for the latest frame alone can retain conversational context. Neither action erases local history.
- A named highlight now checks the intersection of the display, selected area and focused window when available. Verify ambiguous labels on a real overlapping window. Without Accessibility or a selection, matching can still span the display.
- A Stop or mute at the end of a screen question must interrupt even when a preceding clause is still executing. Pace and progress requests while waiting for the final words keep the verified destination. Test with an unfinished prefix, a final containing a real interruption and a final that quotes the same words as text.
- An incompatible frame can make a planned action stale. Only a measurable pixel change on a comparable frame can confirm a click or a watched change. Before showing an image-based mark, recheck its target region. A change elsewhere may be unrelated. This check cannot track the object after the mark is drawn.
- The focused-window question path encodes a tightly cropped BGRA buffer through Core Graphics and Image I/O. It scales large images down to a 1,344-pixel long edge. The tests check color, orientation and the boundary against known outside pixels in generated images. They exclude capture, real window ownership and provider latency.
- Compound overlay controls keep the current task and answer. Recheck size and color on live marks and on an answer while the bar moves. Confirm the user can read the whole answer and dismiss the chosen mark.
- The launcher and app resolver share a list of controller identifiers. Another controller must never be the destination of a normal open or switch command. Verify path handling and absence of a second controller during an ordinary restart.

The focused regression scripts are `test-core.sh`, `test-frame.sh`, `test-task-question.sh`, `test-workspace.sh`, `test-voice-decisions.sh`, `test-access.sh`, `test-audit.sh` and `test-app-navigation.sh` under `Tests/`. Keep generated evidence separate from desktop outcomes.

## Steering during work

The app handles a complete speed change before interpreting an app choice or replacing the current task. A request such as “Friday, slow down” can arrive while a screen question is pending. An address before a progress question or a request to keep working no longer diverts the question. Stop and mute retain priority. A sentence that includes another task still goes through normal routing.

For a timed question, the sampler can hold one eligible view while a focus check is outstanding. It waits for the check, revalidates the same capture source and window, and checks freshness before encoding. A timeout, failed check or cancellation can still discard the sequence. A timed sample provides evidence for an instant only.

When looking for a named control, FRIDAY reads the role, position, size and children together. The scan still stops at 450 elements or 180 ms. A missing bulk API falls back to individual reads. A truncated scan cannot authorize a named press or tab selection. Guidance can still use visible document text or OCR. Only a uniquely identified control from a complete scan can be referred to by “click it”, and the app must confirm it again before acting.

Each drawing has a distinct identity. FRIDAY checks that the indicated mark is still visible at reference resolution and before dispatch. Clearing, replacing or dismissing that mark invalidates the reference. A new mark at the same coordinates cannot revive it. While testing with a disposable control, remove the mark both before asking for a click and during review. Verify that the receiving control is unchanged.

Run these offline regressions on a development Mac.

```sh
./Tests/test-workspace.sh
./Tests/test-task-question.sh
./Tests/test-frame.sh
./Tests/test-core.sh
```

The checks use generated frames, command callbacks, in-memory edits and local Accessibility values. Test with an ordinary signed build before release. While FRIDAY edits a disposable document, ask a visual question, change the pace twice and interrupt the edit. Confirm that the question survives both changes, that the receiver sees the new pace and that Stop prevents further input. Repeat with a busy window, identical control titles and a window switch. Measure time from the spoken command to an independently observed effect. Check that a physical takeover during a drag releases the button once. Log desktop timings separately from CLI timings.

## Preparing for a supervised FRIDAY run

The edited movie used a browser adapter, prewritten actions, generated narration and an illustrated video editor. It cannot demonstrate a live desktop task, speed or parity. A qualifying recording needs one ordinary controller, a fresh local document, the actual bar and receiving app visible together and uninterrupted wall time. Record who supplied commands and how. Preserve missed words, refusals, interruptions and late effects. Require independent confirmation in the target app. Keep recordings and any transcripts private.

Three problems reproduced on the source at `snapshot-149`. The checks below cover the changes before an ordinary desktop trial.

| Problem | Changed behavior and offline test | Still to verify on a Mac |
|---|---|---|
| Losing speech left an active task, pending review and unfinished instruction alive. A delayed operation ran after the loss. | An unexpected end of an established listener cancels that work through the normal Stop path. The same injected loss cancelled the operation. [Voice decisions](../Tests/VoiceDecisions.swift) checks cancellation, an old session callback, clean file completion, live overflow and bounded file delivery. [Workspace](../Tests/WorkspaceTests.swift) covers active, reviewing and idle sessions, unfinished speech and deliberate mute. | Disconnect or change an input during a disposable task. Verify no later edits, review or held gesture and a clear stopped state. Use the manual Stop control if speech fails. |
| A stale first frame ended a timed question too early. A change of source or rollback seen only by the monitor could escape detection. | A single question now shares one capture reference across the monitor and sampler, with a 900 ms initial deadline. [Timed tests](../Tests/TaskQuestionTests.swift) challenge the monitor during the wait and inject rollback. The independent offscreen checks went from 15/21 to 21/21. | Observe real content during an action, then switch windows or stop during observation and while awaiting an answer. Verify actual results, response time and absence of late effects. |
| An ambiguous Select All could be applied twice. A changed selection could be overwritten. | Use one writable selection-range request with an 80 ms requested field timeout, or one shortcut. Recheck the entire range, bytes, editor and document before dependent input. [Editor tests](../Tests/DraftEditorTests.swift) use native text views. A separate isolated receiver passed 246 injected cases. | Verify replacements, a manual caret change and Stop in real native and browser editors. The timeout is a request to Accessibility. Oversized or opaque fields may refuse the edit. |

Run `./Tests/test-voice-decisions.sh`, `./Tests/test-workspace.sh` and `./Tests/test-task-question.sh`. These do not operate an external desktop. The separate injected cases are local investigations, outside the repository suite.

## Cancellation while steering

In a local investigation based on `snapshot-151`, a cancelled task could open a review after a selection check, clear a newer answer or overwrite the bar with a retry message. Stopping the task did not close the last race. The test held the old completion across cancellation and delivered it after the next task or Stop. The old completion changed visible state in 96/96 injected races, then 0/96 after checking cancellation immediately before each update. No stale key event or second network request was observed. [Workspace tests](../Tests/WorkspaceTests.swift) exercise a cancelled review arriving after a new question. Keyboard target reads also request the existing 80 ms timeout separately on the focused window and field. This limit applies to each Accessibility message. Test responsiveness in real editors, including slow ones.

The [tracking loop](../Sources/Drive.swift) can now reuse a confirmed relocation when the image, capture time and display geometry still match. It rechecks freshness and pointer destination at dispatch. A possible spoken Stop holds new tracking presses for at most 500 ms. On withdrawal, input must wait for a newer screen observation and a new hit test. An unresolved decision stops the tracking action. Events already handed to macOS may still arrive.

| Local investigation | Before | After |
|---|---:|---:|
| Complete color scans for 40 directed activations across 41 images | 81 | 41 |
| Median time to cancel a dense 3840 × 2160 scan, 36 samples | 4.54 ms | 0.078 ms |
| Simulated activations during 12 pending Stop intervals of 70 ms | 52 | 0 |
| Premature activations after withdrawing a provisional Stop, 15 trials | 16 | 0 |

These experiments used the production scan and tracking loop with generated images, synthetic control state and a local test receiver. [Frame checks](../Tests/FrameTests.swift) cover image swaps, source rollback and stale confirmations. The 96 races and the table are separate diagnostic runs outside the repository suite. To check the product, record the ordinary controller and a disposable receiver together. Time the spoken request, last dispatch and last visible change separately. Check cancellation during a click, key hold, drag and scroll. A fast scan alone cannot establish live throughput.

### Interrupting held input

In an isolated comparison with `snapshot-152`, 14 of 27 cases dispatched input while an injected possible Stop was pending. In one case six extra drag samples arrived between a provisional Stop and confirmation 70 ms later. The new dispatch checks removed all of those extra events in the same tests. A separate test suspended the fourth hit test of a drag. A withdrawn Stop used to let both strokes continue. The new listener also releases held input on the first provisional task interruption. Both the mouse button and a held key were released in the same main-actor turn in this test. A mute command alone did not cut either gesture short. In a five-second hold with a withdrawn partial, releasing the key originally left the action waiting on its timer for another 5,054 ms. Cancelling the timer cut the wait to 0.19 ms in one instrumented run. The uninterrupted control held for 5,038 ms. These are software timings from the injected signal, excluding recognition and desktop response.

The instrumented comparisons replaced the physical receiver, recognizer and screen. Run `./Tests/test-voice-decisions.sh` and `./Tests/test-workspace.sh` for the callback and dispatch checks. For a supervised test, interrupt a drag in a disposable document, interrupt a long held key and separately say “stop listening”. Verify one release in the original receiver, no continued input after cancellation and the visible partial result. A provisional interruption can also cut short a wanted gesture. Work already sent to another process cannot be recalled.

### Inserting and steering a diagram

Eight addressed corrections lost their drawing route in an isolated trial on `snapshot-152`. After sharing the command prefix with the general instruction parser, all eight retained the drawing. The simulated provider delivered 20 superseded replies and none replaced the corrected draft. The real parser and vector renderer ran with synthetic speech callbacks. Live recognition remains open.

A separate exercise of 256 saved scenes removed 1,024 consecutive duplicate handles and 512 false polygons with only two distinct corners. It checked groups and arrow references after moving a shape and editing a label. The [drawing tests](../Tests/DrawingTests.swift) cover these conditions and the [menu tests](../Tests/DrawingMenuTests.swift) read back four representations from a private macOS pasteboard. The independent receiver was a command-line test. Editor paste remains unverified. Test an existing diagram and a second graphics editor using the [transfer checks](Drawings.md#paste-into-an-existing-document).

## What the launch stream demonstrates

| Interaction | Current evidence | Remaining acceptance test |
|---|---|---|
| [Tile game](https://www.youtube.com/watch?v=suIHOhNhgao&t=164s) | [Typed arrows](WebKeys.md) and [WebKit file replay](../Benchmarks/WebTrail.md) reached independent receivers. Three layouts matched 33/33 recorded cues. | Live speech to board motion, then hands-off play, speed changes and Stop. Directions mode accepts a limited vocabulary. Say “normal mode” before a free-form request. |
| [Excalidraw](https://www.youtube.com/watch?v=suIHOhNhgao&t=284s) | Typing reached a real editor. An early process-directed drag missed a test canvas. [Aligned test windows](Workspace.md#testing-custom-views) now receive drag gestures. Shifted surfaces still refuse raw gestures. Its on-screen annotations live in a separate overlay. Vector previews can [export diagrams](Drawings.md#editable-excalidraw-files-experimental) for editing, pending a real import test. | Verify editable shapes, labels and connectors saved inside a diagram while the user talks, then redirect and stop. |
| [Illustrator](https://www.youtube.com/watch?v=suIHOhNhgao&t=491s) | General pointer and keyboard operations exist. Unlabelled remote canvas actions can require review individually. | Inspect editable paths, redesign, checklist and timed updates. No sustained creative editing speed has been demonstrated. |
| [Premiere](https://www.youtube.com/watch?v=suIHOhNhgao&t=781s) | The launch includes a separately produced video. Its elapsed time cannot establish a throughput target. | Inspect timeline, cuts, corrected effects, audio and playable export from a disposable project. No Premiere result is available. |

See the [workflow measurements](Demonstrations.md) and [interaction matrix](Interaction.md) for the other launch examples and transfer tests. The shared [navigation work](Navigation.md) covers app discovery and switching. Each document edit still needs its own evidence.

## December 16 checks across tasks

- The [speaking and motion benchmark](../Benchmarks/Motion.md#spoken-steering-while-the-window-moves) combined real AppKit editing and window capture with synthetic spoken input, typing, a changing scene, a delayed local image reader, and independent OCR. In two initial Stop cases an edit was already en route and landed after Stop entered the handler. A candidate with an earlier hold passed all seven receipt checks on rerun, with no evidence the hold was responsible. It remains out of the app. Two redirected tasks changed course but lost exact capitalization and punctuation.
- [Selection in a shifted editor](Selection.md) passed the initial test sessions. The follow-up check of the exact selection at the next key passed 168 generated cases. Desktop guards halted before the follow-up app could act. Typing after a moved caret, a replacement during review and paired Escape events still need a supervised run on a stable desktop.
- [Reviewed navigation](../Benchmarks/Selection.md) can move a selected native row. Earlier provider tests took 733–1,174 ms to propose a path, plus deliberate review. The local replay checked all 14 moves. This does not establish autonomous control of a game.
- The [charge and request counters](Design.md#reading-request-and-charge-counters) now block new requests at half of each local limit pending a fresh menu decision. No hosted plan is connected. A reported receipt can arrive after a task stops. Verify actual billing with the provider.
- The [four-voice stress test](Speech.md#clipped-interruptions) on `snapshot-100` passed 116/160 directions and 19/20 strict Stop intervals. Five noncommands caused interruptions and one caused movement. A [different replay after the ordering change](Speech.md#a-literal-phrase-followed-by-stop) passed 13/16 directions and 18/20 Stop intervals. Both used silent files. Do not rely on rapid mode for consequential actions.
- [Timed sampling](TaskQuestions.md#watch-a-moving-scene) exposed movement in all 360 generated moving scenes in one run. Four views still miss some short loops and cannot reliably establish direction.
- [Two TextEdit trials](FirstRun.md#live-candidate-check-on-december-16) on the earlier `snapshot-130` Candidate received both initial commands but only one replacement. The microphone was off. These trials predate the new field checks.
- [Draft corrections](DraftRevision.md#checking-the-receiving-window) used 1,429 chunks instead of 7,276 for 399 changes in an unattached text view. In two simulated buffers, 129/432 cases still allowed input after an indistinguishable document change or a change too late for the relevant check. Repeat in a real app before relying on the new checks.
- [Drawing edits](Drawings.md#checking-edits-before-export) preserved omitted marks and undo history. Direct vector rendering removed unrelated label changes in 3,720 offscreen comparisons. Physical dragging, the save dialog and editable import remain open.

## Known limits

- The local build uses ad hoc signing and is not notarized. It cannot serve as a verified, distributable GitHub release. A managed release still needs stable Developer ID signing, hardened runtime, a timestamp, notarization, stapling and validation after download.
- The [ordinary-launch investigation](FirstRun.md) found a mismatch between the code requirement for input and the actual binary. After user reauthorization, the intended build delivered real typing. Replacement was inconsistent. Local, test and production identities are now separated. Rebuilding a local binary may require reauthorization.
- [Seven-app trials](../Benchmarks/Workflows/README.md#seven-app-trial) verified opening and switching. Selecting a specific document and preparing drafts still need supervised tests. Dotted app names may be interpreted as files.
- [Mac command transcription](Speech.md#mac-command-transcription) now offers a choice when a second reading finds an app after the first misses. The synthetic “Switch to Codex” clip was transcribed as “Switch to Kodak”. Live speech and repeated direction delivery remain open.
- [Speech tests](Speech.md) found intermittent short-word misses. A voice Stop includes recognition latency, and cancellation cannot reverse events already delivered.
- [Tracking one value](PlanProbe.md#changes-to-one-value) passed 15/15 supervised trials on generated windows. Without a reliable native value, competing or overlapping changes can still be miscounted.
- [Model-only tests](PlanProbe.md) include ambiguity, screen changes, visual grounding and conflicting instructions. These do not establish the outcome of desktop actions.
- [Publication review](OpenSource.md) still requires the owner’s rights, release and privacy decisions.
- General reasoning uses selected display images and text. Local commands, OCR and visual tracking have different capabilities and latencies. Provider timeouts and imperfect interpretation can still block a task.
- Safeguards and review prompts are heuristic. Supervise actions and use disposable data. No chat-service account integration or shared plan quotas are included.

## Before declaring production readiness

1. Exercise permission setup, denial, revocation, relaunch and upgrades with a signed download on a second Mac.
2. Test real typing and speech together during multi-app work. Check visible results and saved files independently. Include Stop, manual takeover, voice negation and focus changes during a gesture.
3. Measure diverse displays, fullscreen windows, varying scale, controls moving under the pointer, network failures, and recovery without stale input.
4. Compare equivalent real workflows, including creative tools, rather than extrapolating from a specialized color tracker. Record the actual receiver’s events, errors, and timing boundaries. Keep private logs and media outside the repository.
