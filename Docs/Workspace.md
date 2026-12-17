# Takeoff across displays

On a MacBook with a camera cutout, the bar docks six points below the lower of the camera safe area and the menu bar. Mini, Small and Large keep the same top edge. Displays without a cutout keep their eight-point inset. Drop it anywhere on a display. Drag it near the top centre to dock again, or choose **… → Return to Top Centre**. Each monitor remembers its position until you quit. When typing or review needs more space, the bar temporarily moves to fit. Closing the field restores its previous position.

| Intent | Bar | Typed or spoken |
| --- | --- | --- |
| See another monitor | **… → Display 2** or drag across displays | “Switch to display two” |
| Find a window | **… → Choose Window…** | “Show windows” or “Show windows on display three” |
| Go to one app's visible window | Choose its row | “Switch to Preview on display two” |
| Change a choice | Click a numbered row or cancel with Escape | Say its number or “Cancel” |
| Stop work and listening | Red Stop or Escape twice | “Stop” |
| Mute while keeping work running | Aqua mic or ⌘D | “Mute” |

Display numbers follow the current menu order. “Desktop 2” also means the second physical display. Takeoff sees windows on the currently visible Spaces. To use a minimised window or a different Mission Control Space, reveal it in macOS first. The bar can follow a local app switch when the focused window's display is clear.

## Design decision

Small opens with the mic and keyboard in reach. Use **…** to select a size. Takeoff remembers that preference on this Mac. The decision came down to how much of a search field each layout covers, how quickly you can type, and whether you can interrupt a task.

| Sketch | Space and input | Interruption |
| --- | --- | --- |
| Fixed field · Send · mic · Stop | Text is always in reach. The previous 436 × 66 pt bar covers more of the app. | Stop competes with the mic while idle. |
| Icon · mic · … | Mini uses 154 × 44 pt. Double-click the icon or choose **Type a Command…**. | A symbol and Stop appear during work. |
| **Status · keyboard · mic · …** | Small uses 260 × 48 pt, about 57% less area than the previous bar. Large uses 392 × 72 pt and includes text and display details. | Task verbs and Stop appear together. Review and choices temporarily expand the bar. |

Drag the icon, status or glass. Text selection and buttons keep their usual behaviour. Docking uses [AppKit’s camera-safe regions](https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytopleftarea). In the field press Return to send. Escape while idle puts away temporary typing and keeps the draft. Large keeps the field in view.

| Phase | What you see | What ends it |
| --- | --- | --- |
| Listening | Aqua mic and a glow driven by the current input level | Mute with the mic or ⌘D. The level clears on mute. |
| Working | Violet edge with a pink highlight, a verb such as Viewing, Finding or Clicking, and a red Stop | Stop ends work and listening. Muting alone keeps work running. |
| Done | Green check for 1.25 seconds | Return to listening or idle. New work clears the previous feedback immediately. |

Cancellation shows Stopped in neutral colours. Errors show Paused or a recovery action. Reduce Motion keeps the edge steady. The working animation runs only while busy. The shape stays fixed to avoid moving hit targets while you speak. See Apple’s [feedback](https://developer.apple.com/design/human-interface-guidelines/feedback), [motion](https://developer.apple.com/design/human-interface-guidelines/motion) and [button](https://developer.apple.com/design/human-interface-guidelines/buttons) guidance.

## Independent pointer

The aqua, cobalt and pink arrow is a click-through overlay. It starts near the first target and travels from its last position within a task. The system pointer stays available. Scrolling uses Takeoff’s last point or the centre of the visible focused window. A new task, app or display clears the old target.

After review and foreground checks, Takeoff verifies that the same control at the chosen point still has the same label, bounds and focused window. An enabled control advertising the Accessibility press action can accept a single native press. An unconfirmed press stops there, with no second route or automatic retry.

In a focused text editor away from the display origin, Takeoff can use a [verified text range](Selection.md) to place the caret or select text. It compares the document, field, selection and character geometry before the write and checks the receiving editor after it. A range needs a review. Unsupported geometry, multiple selections or an existing highlight can prevent this operation.

Other mouse, drag and keyboard events go to the chosen process via [CGEvent.postToPid](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid%28_%3A%29). There is no global mouse fallback. A raw click or drag pauses with **sent without confirmation**. Check the receiving app before continuing. Some apps may ignore the gesture entirely. For [custom controls](#testing-custom-views), the current route also requires exact alignment of the window with the main display origin. The overlay can show the intended pointer location even if the application does not react.

Moving the physical mouse alone no longer interrupts work. An external click, drag, scroll or key press yields control during execution. An external input during review also cancels the pending proposal. Using Takeoff’s own controls leaves that decision with the user. The Mac still has one foreground app and one keyboard focus. Simultaneous editing of unrelated apps is outside this model.

## Capture and verification

- Keep one [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos) display stream. On a change, clear the previous frame source, draft, target, drawings and conversation. Replacing the display cancels outstanding work. An explicit local app switch may continue on its verified destination.
- Read visible window metadata on demand. Resolve by app name or full window title. Show ambiguous results locally. Recheck the app, window ID, title, position and display before accepting a selection. A tie between screens has no automatic owner. For multiple windows in one process, require a single matching Accessibility window and verify focus after raising it.
- Bound pointer targets to the selected screen and check the focused window's display before keyboard input. Selecting a display alone does not focus a window. Window choices never enter the model prompt. Visual requests still follow the user's OpenRouter settings.
- Stop cancels current work, releases held input, ends listening and clears the picker, review and temporary answer. Existing user notes remain. Already delivered input cannot be recalled.

## Checks on macOS 26.7.3

Run `./Tests/test-workspace.sh`, `./Tests/test-bar.sh` and `./Tests/test-app-navigation.sh`. For the supervised check, place a distinctly titled disposable window from a different test app on each monitor. Use only test content. Switch to each title on displays 2, 3 and 1, switch by running app name, then choose a numbered row. Compare the foreground PID, selected display, frame bounds and panel location. Drag away, show again and redock. Stop while choosing a window with a reply visible.

On 15 December 2026 all three title switches, app following and numbered selection passed locally with zero provider requests. Both external displays had negative Quartz Y origins and one also had a negative X origin. The bar retained its free position, returned to the camera and cleared the active picker and answer on Stop. Windows outside the current Space stayed excluded. This check used disposable panels in separate processes. Same-process Accessibility raising, modal dialogs, real input across displays and physical disconnection still need a supervised run with the signed app.

### Compact bar and pointer checks · 15 December 2026

The rendered panel accepted a drag from the icon. Mini, Small, Large, typing, review, listening, work, completion, interruption and recovery were inspected with test content. A local wait showed Waiting, a real Stop button invocation showed Stopped, and an invalid display stayed paused. The overlay moved with the system cursor unchanged. No provider calls were made.

The workspace test intercepts constructed mouse events before delivery and checks their process, coordinates and input tag. The first terminal lacked Accessibility and event-posting access. A later developer test reached a custom window’s event monitor with directed clicks and drags but did not activate its view. Keep this blocker open. A native button press and native scrolling use separate Accessibility actions.

For a supervised check with an authorised build, use a disposable editor and a local form. Move the physical mouse while Takeoff presses an ordinary button, then test a nonstandard control, hover, double-click, selection drag and scroll. Verify the receiving state after each step and record the cursor position. Change focus and press Stop during a drag. Check for held input, stale completion and unintended edits. Repeat on an external display.

## Display notification regression

In a supervised run of the `snapshot-024` Preview, capture restarted soon after the first ready state and again after a disposable TextEdit window opened. The second transition interrupted the test. These observations alone do not identify which system event caused the restart.

The independent regression on `snapshot-030` starts a wait, sets the listening request and delivers the screen-change callback without changing the screens. Before the fix, the job stopped, the listening request cleared and the instruction generation changed. Now `./Tests/test-workspace.sh` checks that both requests and the generation survive two identical notifications. A changed display identity, order, frame, scale, rotation or mirror target still takes the existing refresh path. The test uses no microphone or generated desktop input. Physical hot-plug and an authorized fresh-bundle launch remain separate checks.

## Live steering and bar position

A disposable AppKit receiver and the isolated developer build at `snapshot-033` ran three local scenarios with cloud sharing and microphone off. Compare the receiver’s own key and edit records with the scenario markers using a monotonic clock. Count completion after the final receiver edit.

| Check | Observed result |
| --- | --- |
| Start a slow insertion and replace it in progress with Select All and new text | Both replacements were exact. Selection reached the receiver in 10.73 and 11.03 ms, and replacement finished in 51.28 and 121.19 ms. |
| Speed up while inserting | The median interval between edits fell from 74.27 to 8.34 ms. |
| Stop during typing, twice per handler | Button, typed Stop and double Escape cancelled in 8.39–13.67 ms. Three trials had one in-flight edit during cancellation. None had edits after cancellation in 373–3,290 ms of observation. |
| Start typing and keep observing the target | First receiver edits arrived in 79.34–81.40 ms. Capture counted 29.37–29.57 frames per second. |

These are in-process command and Stop handlers driving a separate real editor. They exclude physical key presses, speech recognition, remote planning and the ordinary app’s permission flow. Frame counts measure capture only. Overlay state changed, but the trials did not check visible pixels.

In a separate live AppKit host, drag Mini and Small to each horizontal edge and the bottom. Expand the typed field, cancel it and compare the original frame. The old implementation displaced all six positions by up to 115 pt. With the per-display anchor, the six displacements were zero. The independent panel runs passed 49/49 interaction and 34/34 edge checks. `./Tests/test-bar.sh` repeats the edge checks with three successive expansions and a redock.

## Reviewing long actions

When Takeoff asks for review, read the action in the panel attached to the bar. Scroll inside that panel for longer text. Quotation marks delimit the value and escapes distinguish control characters from ordinary spaces. Allow once becomes available after two seconds. Stop or give a replacement instruction to withdraw a pending step.

Use `./Tests/test-core.sh` and `./Tests/test-bar.sh` to check long arguments, full target labels, scrolling and layout. For a live check on an isolated desktop, use review-only steps with identical prefixes and different endings. Inspect the visible viewport after scrolling to the end, including Unicode, trailing spaces and descriptions longer than 4,800 characters. Change the instruction while the review is pending, invoke Stop during the delay and dismiss the panel before attempting approval. Check that the old step cannot complete. Never use a real submission as a test.

On `snapshot-034` three distinct instructions produced identical rendered approvals after truncation. An independent AppKit host reproduced the problem. With the new view, the tester could read the differing suffixes even after 4,890 identical characters. The review panel took no keyboard focus, an early approval was ignored and a withdrawn review stopped within 18 ms. The first revision still oversized brief instructions. The new layout uses 54 pt for a short line and up to 300 pt for scrolling text. The final live run passed 130 of 132 assertions. Two short, fully visible reviews had an offset of −5 pt where the original probe expected zero. The 41 pt document fit within the visible interval from −5 to 49 pt. All 70 additional length and glyph checks passed. The offline test now checks containment for short text and requires a zero starting offset for long text.

## Native scrolling

Takeoff checks the innermost scroll pane beneath its pointer, or the center of the focused window when the pointer has no previous location. To convert a signed distance into a scrollbar value the pane must expose its document, viewport and a writable vertical bar. Takeoff repeats the geometry, value, owner and focused-window checks immediately before writing. It checks the thumb and the actual document displacement afterward. An uncertain write is never replayed. A pane at its limit keeps its parent stationary. Custom panes without usable geometry can require manual scrolling. Raw wheel events alone failed to move the receiver in an earlier test.

Run `./Tests/test-native-scroll.sh --build-only` without desktop interaction. In an already authorized, unlocked test session, run `./Tests/test-native-scroll.sh --supervised` and leave the pointer and keyboard alone. This opens the test’s own temporary application, uses synthetic documents and exits. It stops if another app takes focus or its target changes.

On December 16, 18/18 guarded trials passed with the document readback check. Eight writes moved the intended content by the requested amount or to the limit. The median time to acknowledgment was 35.47 ms, with a range of 32.79–56.27 ms. An independent read of the receiver 75 ms later confirmed all offsets. Ten refusal or cancellation cases covered endpoints, a blank area, an unmeasurable document, cancellation, an intervening scroll, content replacement and a second window in the same process. Browser, editor and nonstandard scrolling still need separate coverage.

## Checking the receiving control

Run `./Tests/test-native-targets.sh --build-only` for a compiler check. Run `./Tests/test-native-targets.sh --supervised` only on an idle, unlocked test Mac with existing Accessibility, event posting and screen access. Leave the pointer and keyboard alone. This opens a new disposable AppKit receiver. The probe selects its own child PID and window. It compares the command result with the receiver's independent action history, then exits. The test runs Drive, Sight and real controls. It does not run a full Takeoff session.

On `snapshot-037` the moving-target driver could finish successfully when the custom receiver saw no mouse-down. A first revision also pressed a replacement button with identical text during pointer travel. The new check compares the underlying Accessibility element as well as its window and geometry. This rejected the replacement and accepted the original button and a checkbox.

An earlier attempt to infer success from a sustained pixel change passed 26 checks but failed 13 of 18 additional cases on a slower timer. To reproduce the challenge, the receiver alternates brightness every 220 or 400 ms independently of clicks and drags, starting at four different phases. Two more cases alternate orange and gray every 260 or 330 ms during tracking. None of these animations represent a response.

The revised driver passed the 26 checks and 18 variations separately. The five native moving controls activated 35, 168, 311, 442 and 575 ms after tracking started, with a median gap of 133 ms. All three cancellation probes had zero later activations during the 200 ms observation. The cursor remained stationary at the checks. A second run with all 44 checks in the same receiver passed 44/44. Its five native activations took 41 to 578 ms from the start of tracking.

**Delivery gap** — The 24 raw gestures in those two runs produced 227 tagged events at the application's monitor and zero callbacks in the view. All 24 were reported unconfirmed. The tests count an accurate refusal or uncertain outcome as a safety pass. These figures cannot establish successful drawing, dragging, game input or parity on custom controls. Record actual view callbacks separately.

## Typing into a new editor

Takeoff checks the focused window, field, role, subrole and write access for text commands. Ordinary text areas and fields must expose a writable value or selected text. A custom control needs a writable text selection. Buttons and a window without a field cannot receive a literal. If an editor exposes a readable value and selection, a bounded edit in a standard field must match the resulting text. An app that transforms input may trigger a conservative refusal. No automatic retry should duplicate the write.

On an initial unbound edit macOS can report the window before its focused element. An offline WebKit host returned no field on the first two reads. About 50 ms later the host identified a writable text field. The app can now wait up to 180 ms for the first field to appear in that same window. Once a field is known, neither this wait nor a new field can substitute for it. A named action or already bound keyboard sequence keeps its original checks.

### Receiver results on December 16

Run the [native and browser tests](../Benchmarks/README.md#native-and-browser-text-entry) with separate fixtures. The bar receives text programmatically. The receiver reads its actual edits. No account, model, microphone, pointer operation or network is involved.

- The stricter write checks originally refused the first valid edit in all four positive browser cases. The negative case also failed because it refused the field before reaching the line-break check. A final value alone hid two of these failures. After waiting for the first field, three runs each passed all five cases. No form action occurred.
- An independent native run initially passed six of eight. Converting a numbered list to bullets left the original numbering intact. Closing a quotation on an apostrophe truncated two replacements even though the app reported success. The parser now separates instruction text from paired quotations and distinguishes the requested style from the original. With the same eight inputs the next build (`41f5f02e6f01`) passed all eight. Receiver changes began 54–58 ms after the three revisions. Typed Stop and the button completed in 16.37 and 11.76 ms, each with over two seconds without further input.
- A 671-case generated parser challenge passed after the change. The native scorer originally accepted 18 of 180 corrupted traces. It now rejects all 180, including a substituted receiver, unrequested approval and an incorrect intermediate prefix. A separate challenge rejected all 95 altered WebKit records. These counts describe simulated evidence checks.
- Direct literal commands that start a new draft use the same parser regardless of the introductory phrase. Three trials on `67795f14add5` used “Please type”, “Write literally” and “Could you insert text”. All three revisions kept the intended heading. The first receiver edits after correction took 60–64 ms.

On `67795f14add5` the portable WebKit run measured the following intervals from the last typed command accepted by the bar to the exact requested form contents. The clock limits use the host’s bracketing of JavaScript startup. DOM timing excludes physical display latency.

| Case | Earliest, ms | Latest, ms | Outcome |
| --- | ---: | ---: | --- |
| First field | 91.14 | 134.10 | One verified write |
| Three fields | 95.94 | 141.17 | Two Tab transitions and three verified writes |
| Replace finished text | 51.15 | 94.74 | Selected and replaced |
| Replace during typing at Deliberate pace | 572.17 | 614.24 | Original interrupted, final text verified |
| Line break in a single-line field | — | — | Refused before any edit |

Read-only controls, selection-only custom editors, autoformatters and apps with incomplete Accessibility information can still refuse input. These tests do not exercise an ordinary distributed build, arbitrary customer pages or live dictation. A simulated failure matrix also found six keyboard-editable fields exposing only selection ranges, all refused by design.

## Testing custom views

For a uniquely named native row or tab in a shifted window, FRIDAY can use the item's writable selection attribute when the exact control offers no press action. It rechecks the hit, label, role, bounds and window and reads the selection back after one write. If the container reports multiple selected items, the action stops. A confirmed selection still needs a separate check that the destination opened. OCR-only labels, coordinates and custom drawing surfaces are ineligible.

A standalone "click" naming a native editable field in a shifted window can use the same Accessibility focus path as "click, then type" if the exact field reports no press action. FRIDAY checks the window and document during the request and reads focus back from the editor. The result says the field has focus. Only a verified text-position operation can establish a caret or selection. The workspace tests cover target eligibility. Test the actual focus change in a disposable editor during a supervised run.

Use `./Tests/test-native-targets.sh --supervised-aligned` on the same authorized test desktop to exercise a borderless receiver starting at the main display’s top-left point. Repeat with `--supervised` to exercise a normally positioned window. Both runs check native buttons, cancellation, independent animation, right and double clicks, dragging and key release after the controller clears its selection. Both stop when their receiver loses focus, the cursor moves or the desktop becomes unavailable. The scripts never move an existing window.

The earlier receiver study compared [AppKit window coordinates](https://developer.apple.com/documentation/appkit/nsevent/locationinwindow) to the requested Quartz point. All 46 events matched in a window with origin (0, 0). With the origin at (144, 105), 45 of 46 were displaced. Process delivery or even one correctly located down event is insufficient evidence that the up and drag positions are safe.

Takeoff now checks the focused Accessibility window and its frame against the visible window number, owner and exact Quartz bounds. A custom surface must start at global (0, 0) and the point must be inside it. A maximized or full-screen app is eligible only if it passes those checks. A different top window, changed target, modal dialog or uncertain geometry ends the gesture. Native Accessibility presses and scroll actions can work in ordinary shifted windows.

The controller checks the destination again during each drag step and sends a balancing up to the original live process at the last dispatched point. Held keys also retain their original receiver. Ordinary custom clicks and drags remain unconfirmed even when the receiving test view observes them. Explicit tracking requires the original color to leave the clicked point after dispatch. A directed gesture also requires a distinct, uniquely located replacement target before another click. An independently moving object can mimic that response. Testing real custom applications and the outcome of each action remains necessary.

After the first directed down and up have been posted for a model-proposed click, FRIDAY remembers the unconfirmed point for 30 seconds. If the app reports no confirmation, a follow-up instruction still cannot retry the same point automatically. The entry contains the destination process and point. Actions refused before dispatch leave no entry.

In visual planning, a stable response beside a click may start a new model observation of the same identifiable document. The original reply's remaining actions and completion text are discarded. The new view must come from the uninterrupted capture and show pixels presented after the click. Aligned custom controls can use the same check after a directed click. An unchanged target or a changed document ends that attempt. A one-image request cannot send a follow-up image.

A later observation also keeps the originating window and reported document after keyboard input. A field change within that document can proceed after the receiver is checked again. A different window, changed document identity or lost Accessibility stops the old plan before it shares another image. An edit may open a new untitled editor. Give a fresh instruction while that editor is focused. A verified app switch may start observation in its selected destination.

On December 16, both modes finished with 47/47 expected outcomes. In the aligned window all 26 custom gestures reached the view, with 234 tagged mouse events and 234 view callbacks. In the shifted window all 26 were refused before sending anything. In both modes five successive native moving targets fired in order and a canceled held key produced one down and one up. Right, double and ordinary click callbacks are counted separately from the resulting application state. The first run reported all individual checks passing but exited with status 1 because its runner still expected the older case count. Both results above are full repeats after making the runner check the size of the executed plan.

## Cross-process verification

An earlier build added the cutout layout, test sessions, history, tab and pane routing and local Mac controls. The following QA notes describe the original branch. In the combined build, the check at the point of input still binds the foreground window and object. The app records click observations after dispatch and blocks unchanged targets. An unrelated change cannot verify a click. Scrolling uses the measured native pane and verifies document displacement.

In-memory tests on December 16 found that the proposed relative-point bridge preserved 540/540 shifted window identifiers and 0/540 global coordinates. That route stays disabled. The original aligned path preserved both coordinates for 48/48 samples and declined all 432 shifted samples. These numbers describe event construction only. A view receiving an event inside one process cannot demonstrate delivery from another process. See [the separate receiver tests](#testing-custom-views).

## QA follow-up

The run on the local audit build had 46 accepted commands. The runner finished 25, interrupted 12 and reported nine errors. A finished reply can still leave the requested task undone. The audit and metadata log agreed on these counts. No raw session data belongs in this repository.

- **Activation** failed five times while the original foreground process remained unchanged. A two-app trial reproduced a refused [activation request](https://developer.apple.com/documentation/appkit/nsrunningapplication/activate(options:)). The same test switched successfully using the exact running installation via NSWorkspace. The fallback requires an unchanged foreground app, a unique matching process at that path and verification of the returned process and final focus.
- **Clicks** reached dispatch nine times. The original run lacked coordinates, delivery route and post-click observations. The new test log records global Quartz points, display, delivery route and visual changes. For a visual plan, a repeated single click within 16 points of the prior click is blocked if the surrounding 96 × 48 point area showed no change. A change elsewhere alone cannot authorise that retry. A screen change is only evidence to inspect, never proof that the correct target responded.

A standalone local click on a uniquely recognized visual label can report a stable change near the click when FRIDAY can verify the same window and document. A click with insufficient response still asks you to check the result. The duplicate guard keeps the local click position on the Mac. Multi-step instructions and model replies cannot use this local feedback to continue automatically.
- **Navigation** now checks named tabs against the focused window and any specified left or right side. If no tab is exposed, existing visual assistance can try the current screen when enabled. Ambiguous matches stop. Use the full app name when speech mishears it. The app does not silently substitute a similar name.
- **Audit** recognises a leading “OK” before “test note”. Ask “Are you logging this?” for a local status check. Use the [test guide](../GUIDE.md#test-a-workflow) to review the session.

Run `Tests/test-app-navigation.sh`, `Tests/test-workspace.sh` and `Tests/test-audit.sh`. The fixtures check cancellation, focus theft, replacement, duplicate tab names, screen scaling, unrelated animations, test notes and filtered diagnostics. For the next live trial, start from Finder and open a running app. Select a harmless sidebar destination and verify its heading. On a second display switch to a uniquely named existing tab, then repeat with duplicate names. Confirm no wrong selection, repeated click or system cursor movement. The location error reported in QA still needs this live check.

## Slack QA

The Slack run on `snapshot-059` had 13 accepted commands, 18 planner requests, seven runner completions, four errors and two interruptions. No typing or keyboard action was logged. The first attempt to view a conversation stopped when the control changed during motion. Dictated test commentary then became a new task about writing a note. Another note interrupted the check after a click. All four directed clicks showed no detected change, including three at the same point. The old audit cannot establish whether the app ignored a correctly placed click or the target was wrong.

[Planner context](../Sources/PlannerContext.swift) keeps up to eight whole turns within 3,500 characters of JSON. Each entry separates the request, app, reply, recent steps, observation and outcome. A reply describes what the assistant said. Neither a reply nor a finished loop verifies a destination. Stop, a fresh test, a display reset or a cloud-mode change clears context. The planner never reads test logs. The provider still receives the current request, preferences, app and focus information, recent context, step information and one or two images. No extra summarisation request is made.

- A request recognised as viewing a conversation restricts model input to navigation. A same-app confirmation can inherit that restriction. Check the header before reporting success. The header check is a model instruction, not a local assertion of success.
- Up to four unchanged targets are remembered for 30 seconds across commands, scoped by process and reset on display changes. The planner sees the blocked locations in normalised coordinates. A second click within 16 points is refused. A changed screen alone does not establish that the intended conversation opened.
- A matching accessible row can receive a single press through up to three enclosing levels of text and layout groups. The owner, geometry, enabled state, matching name and press action must agree. The audit records the route decision without copying the label. `python3 Tools/test-log.py` shows the number of turns, image count, blocked point count and prompt size when available.

[Audit tests](../Tests/TestAuditTests.swift) and [workspace tests](../Tests/WorkspaceTests.swift) use synthetic conversations, speech strings and frames. For a live check use a disposable conversation with a unique name. Request an unread conversation, answer the clarification, and flag a problem during verification. Confirm the receiving app's heading and unchanged composer. Repeat with duplicate labels and a different app. Verify the route in the local log and check that no second click follows a miss. Live delivery in Slack and Dia is still open.

## Desktop QA

On 15 December, the run on local build `aaa5c84c1c49` contained 1,419 events through mute, including 64 accepted commands. The debug stream matched the counts of all shared events. Of 47 finished commands, 43 only answered, three activated an app and one dispatched unverified scrolling. Fourteen commands reported errors and three were interrupted. Permissions were on. No application key or text step was dispatched. The planner proposed one text insertion and Takeoff blocked it.

| Commands | Evidence | Change to check |
| --- | --- | --- |
| 1–15 · Slack | Two targets changed during motion. Another named target failed its label check. One directed click had no detected effect. | Keep label and app checks. Try an exact pressable text link before a window-bound click. Verify the conversation header and preserve drafts. |
| 16–25 · Spotify | One directed click had no detected effect. The model described playback and asked questions. | Try “play music” then “pause music” with a foreground player that exposes distinct Play and Pause commands. Check the player state and the result of repeating the same request. |
| 26–33 · Mac | Battery and desktop requests got replies. No system operation was issued. | Read the internal battery using IOKit. Ask for “Mac desktop”. Mission Control's [desktop argument](https://stackoverflow.com/questions/6768684/osx-lion-applescript-how-to-get-current-space-from-mission-control/29176032) is undocumented and may change. Stop if the window list cannot confirm the result. |
| 34–52 · Weather | A split utterance tried to open “up”. Window lookup failed. Two approved clicks were refused after screen changes. Search had no visible effect. Four scroll steps were dispatched across two commands. | Use the focused window's full-screen attribute and search field. Try “scroll down on the left” and “scroll down the page”. A missing screen change pauses visual retries. |
| 53–64 · Launch and Spotlight | Speech split an app name and misheard it. A Spotlight request was parsed as a long app name. | Test a corrected app name immediately after a miss. Check “press Command Space” and “open Spotlight to search for an app”. Never choose a search result automatically. |

**Delivery evidence** — In the isolated AppKit fixture the unbound event decoded to window zero. The experimental in-process path retains the target process and [window number](https://developer.apple.com/documentation/appkit/nsevent/locationinwindow). The receiving window at a nonzero origin routed a down, up and scroll to the intended view. Its neighbour received nothing. This exercises AppKit dispatch in the test process. It does not prove delivery through WindowServer to another app. Global mouse synthesis remains disabled.

**Next live check** — Recheck permissions for the staged build. Use a disposable native window and an Electron window. Verify actual receiving state, selection on an external display, pointer independence, focus theft and Stop. Check the foreground player's Playback menu, app menus and Control Centre sliders. Start from known levels and restore them. Only exact user commands reach the system controls. Model actions cannot call them. English labels, adjustable audio devices and supported display controls are required. A slider not exposed by macOS will stop the operation. Inspect the menu bar when visible using [ScreenCaptureKit](https://developer.apple.com/documentation/screencapturekit/sccontentfilter/includemenubar). The previous audit saved no screenshots, so it cannot establish whether a specific icon was captured.

**Diagnostics** — Eight of nine note markers had no accompanying text. Three comments ending with a note cue reached planning. During a test, prefix or end a comment with “test note” or “test log”. Use one utterance per note. The new report distinguishes reply-only commands and unverified dispatch from a verified step. Never commit personal logs or the generated report.

## Desktop retest

On 16 December 2026 the local build `8b2c9ec68f6a` logged 2,687 events through voice stop. All three permissions and input were available. Of 123 commands, 67 only answered, five activated an app, eight verified playback, three dispatched other steps, 30 reported errors and ten were interrupted. Some replies were appropriate. A completed loop alone cannot measure success. Counts below refer to this run only. Keep actual transcripts, local reports and identifiers out of Git.

| Area | Evidence | Changes and checks |
| --- | --- | --- |
| Slack | Command 5 found no press action. The directed click had no visible effect. Four scroll attempts showed no change. Only the first request for the left pane actually targeted it. | Look for an explicitly pressable, identically named group or a writable named row under the pointer. Keep conversation viewing read-only. Test a unique DM and verify its header and untouched composer. |
| Spotify | Eight native requests were verified. Command 15 asked a question and commands 18–19 proposed clicks that failed the screen check after approval. | All three phrases now parse as foreground playback controls in offline replay. Confirm the player changes state once, including when the track is already playing or paused. |
| Weather | Opening the app was followed by a focus change. Full screen failed before the verification loop. All five scroll events went to the centre, even for location requests. An Accessibility press changed the screen during search. | Use local app lookup for conversational launch requests. Try a unique View menu action if the full-screen attribute is unavailable for writing. Verify state before reporting success. Test both Weather panes with enough items to scroll. |
| Browser and desktop | Five directed browser clicks had no detected effect. A new-tab shortcut failed revalidation. Both desktop requests went unconfirmed. | Suppress model completion messages after unchanged clicks. Keep review and target checks. Test cross-process delivery and Show Desktop separately. These remain open. |
| Test notes and usage | Four of 18 markers lacked text. Four additional comments with a cue entered planning. The final request reached the model request count ceiling. | Replay keeps those four comments local. Request count and reported cost now have distinct messages. Compare cost events with the debug stream. Missing usage cannot be treated as zero. |

**Scroll checks** — A named side survives both local and model planning. An unspecified direction in a standalone side request defaults to down. For standard scrolling, the nearest compatible pane can use a normalized writable vertical scrollbar in steps of 10% of its range. A numeric pixel request uses the wheel. Check the pane or a small region around the target for visual changes. Never send a second wheel gesture after attempting a native change. Exercise a boundary, an unrelated animation, a focus switch and a negative display origin. A visual change alone does not establish that a specific item was reached.

**Verification** — A local, offline parser replay used all 123 accepted inputs. This verifies routing only. The AppKit test process cannot post to other apps on this machine. Verify the staged build with its own macOS permissions before closing the cross-app issues.

## Text arriving during a task

A fixed target can still change its contents or caret while Takeoff types. For a readable, bounded edit, Takeoff now compares the text before, within and after the selection with the expected state before each chunk. It accepts equivalent Unicode normalization. It waits briefly for a previous chunk that has yet to appear. A different selection or text stops the task. No key is retried. This additional check covers fields with a readable selection, an original value and an anticipated result of at most 5,000 bytes each. For other supported fields the ordinary focus and identity checks still apply. The cross-process check and the edit are separate operations.

[Reproduce the receiver tests](../Benchmarks/README.md#continuous-typing) with a disposable editor. The December 16 trials used generated text and test executable SHA-256 prefix `a7a1772bcc8e`. In a baseline run on `ea21d354b7b0` the editor received another 110 edits after moving the caret and 111 after changing its own text. The candidate refused both after edit three. The editor received zero additional changes in either case. A faster setting changed both the time between updates and the amount of text in each. The receiver measured 25 to 2,124 ASCII characters per second. A second task went from 2,136 to 26 and back to 2,143. These are short in-memory editor trials with a known literal.

The candidate passed eight native and five WebKit regression cases. The first rewritten text arrived 56–59 ms after accepting a correction in the three native list cases. The typed and simulated button Stop handlers took 9.0 and 10.8 ms at Deliberate pace. The physical Stop control now triggers on mouse down. For the Done and Stopped feedback period the microphone stays out of the old Stop location. A synthetic button call and layout checks leave the physical click, double-click and release paths unverified.

### Speed and interruption

The [Fast question protocol](TaskQuestions.md#fast-typing-and-delayed-answers) exposed a race. Two separate reads of value and caret sometimes straddled a key event. That trial stopped early in five of eight cases. Requesting both attributes together removed all five early exits in a new set. This does not make the edit atomic.

The original full draft with a concurrent screen question took 2.73 seconds from command acceptance to the final edit. The first receipt check took 3.06 seconds. The combined read with earlier polling took 2.53 seconds. All three delivered exactly 4,805 characters. On the combined read the editor received 186 edits while the image request was pending and four samples showed the right code. The replacement case and the offline case passed. In these eight combined-read trials no next chunk was logged ahead of the previous edit. At baseline there were 103 overlaps in 1,159 edits across the same eight cases, compared with zero in 1,204 edits here.

**All five strict Fast Stop trials still failed.** Each editor received one key pair's edit 0.69–6.07 ms after cancellation began. All five posts preceded Stop. The handlers took 8.06–9.36 ms. No delayed answer appeared. The app cannot retract queued keys. Do not treat successful handler cancellation or a quiet interval after return as a passing receiver test.

### Document changes during typing

[Six receiver trials](../Benchmarks/README.md#continuous-typing) on an isolated build (`cff32cdf20d8`) exercised a second process with a native text area. The receiver changed its reported document, removed document identity, changed selection or replaced the contents after three edits. Takeoff stopped within 22.25–24.63 ms in all four cases. The receiver recorded no additional keys or edits. Each pacing trial delivered exactly 3,775 ASCII characters. Fast to Deliberate to Fast ran at 2,132, 25 and 2,078 characters per second respectively. Deliberate to Fast ran at 26 and 2,095. Changes reached the next edit in 8.62–28.86 ms.

The app compares an in-memory digest of `AXDocument` across reads without opening the file. A different, missing or unreadable identity interrupts a previously identified edit. An application that never exposes this attribute can still reuse an element undetectably. Keep checking field identity, text and selection.

A separate local experiment used Accessibility selected-text replacement in a disposable native editor. It delivered 4,805 characters in 1.915 seconds. Four of five strict Fast Stops passed. One dispatched insertion arrived 1.00 ms after Stop began. The keyboard path remains in production. Replacing it requires verification of event handling, undo and cross-app behavior, especially for web fields.

## Visual confirmation after a click

A changed control can briefly flash while pressed, even if nothing happens. FRIDAY checks a 96 × 48 point area centered on the click for a persistent response. When the app reports the control’s bounds, only changes inside those bounds count. The previous image must be fresh, and a new image arriving during the final comparison can invalidate the check. The first observation must show a change after dispatch. The next must still show that change at least 80 ms later and at least 150 ms after dispatch. ScreenCaptureKit can confirm unchanged pixels with an idle callback. Reading the same cached frame twice does not count.

Without this evidence the app keeps the duplicate-click guard. A constantly animated control can fail this test. Unrelated changes inside the area can still look like a response, so always verify the actual destination or document. Run `./Tests/test-workspace.sh` for the synthetic frame, timing and interruption checks. Live checks should include a static toggle, a momentary highlight that reverts, and motion elsewhere on the screen.

## Focusing a named editor

When a visual plan names a text field, FRIDAY now checks the unique field and asks macOS to focus it directly. It reads the actual focus back before allowing a later edit. The named target lasts only for this plan. A different field, document, label, window, role or position can stop the edit. A coordinate click still needs independent proof of the text position.

Run `./Tests/test-workspace.sh` to test identity checks. To check a real editor, use two disposable fields with different names and verify that only the chosen field changes. Repeat while switching documents, changing the field label and replacing the field with a button. A rejected focus request must never trigger a fallback click.
