# FRIDAY user guide

[Home](README.md) · [Setup](#first-session) · [Cloud access](#optional-visual-reasoning) · [Drawings](#create-and-revise-a-drawing) · [Video](#trim-a-local-movie) · [Tests](#tests-and-development)

Some source identifiers, benchmark tools and older measurements use the previous name, Takeoff. Use the normal FRIDAY build for desktop work.

## Build and run

Use an Apple silicon Mac running macOS 26 or later with an active Apple developer toolchain, Swift 6.2 or later, and a macOS 26 SDK. The build uses Swift 5 language mode and Apple frameworks. It needs no package manager, backend or API key for local commands. From the checkout root, run

```sh
swiftc --version
xcrun --sdk macosx --show-sdk-version
./build.sh
codesign --verify --strict "build/FRIDAY.app"
open "build/FRIDAY.app"
```

With Xcode 26 installed, the build compiles the layered FRIDAY icon. Command Line Tools alone use a static rendering of the same [folded mark](Docs/Onboarding.md#takeoff-artwork).

The script creates an ad hoc signed **FRIDAY** (`org.takeoff.desktop.friday`). The release packaging script also expects that identifier. An ad hoc build has a different signing requirement from a signed release. If your previous build predates this change, choose a fresh output directory such as `./build.sh build/local`. For subsequent builds, quit FRIDAY and use `./build.sh --rebuild`. The script only replaces a matching local build it created. The GitHub source archive contains no downloadable signed app. A production release still needs Developer ID signing, hardened runtime, notarization, stapling, and testing of the actual download on a clean Mac.

### Keep a working copy while testing an update

Run `./Tests/test-offline.sh` for an [unattended build and regression pass](Docs/Updates.md). It uses temporary directories and leaves the working app alone. For a candidate you intend to open, use `swift Tools/CheckUpdate.swift working.app candidate.app` to compare the two code identities first. This cannot grant or guarantee macOS access.

Teams with an existing Apple Development identity can [build a signed development candidate](Docs/Updates.md#build-a-separate-signed-development-candidate) and compare two versions without replacing the working app. A matching signature cannot guarantee continued access.

For an independent copy alongside earlier FRIDAY and Takeoff builds, run `./build.sh --local`. This produces `build/FRIDAY Local.app` with its own identifier, `org.takeoff.desktop.friday.local`. Check the build fingerprint during setup. The older Preview and Candidate names changed while their identifiers stayed the same. See [update and access checks](Docs/Updates.md#keeping-two-local-copies-distinct).

Run `./build.sh --preview` for a second ordinary app at `build/FRIDAY Preview.app` with its own bundle identifier, `org.takeoff.desktop.preview`. It uses the same source and regular build flags. The test runner stays excluded. Preview starts with separate preferences and needs its own macOS approvals. Renaming or moving a copy of FRIDAY alone does not provide that separation.

Quit other FRIDAY instances before opening Preview. Check its name, path and fingerprint in **Access help**. Approve only **FRIDAY Preview** if you choose to grant access. If macOS only offers an existing **FRIDAY** entry, stop and check the path. Leave the working copy’s permissions untouched. Quit Preview before using Local again to avoid shortcut conflicts. `./build.sh --preview --rebuild` can change the Preview signature and require a new decision for that build.

If Preview is already your working copy, `./build.sh --candidate` produces `build/FRIDAY Candidate.app` with its own identifier, `org.takeoff.desktop.candidate`. It uses the ordinary app code and excludes the test runner. Quit other copies first. Check the Candidate name and fingerprint, and enable only its own entries. Keep the working app and its existing approvals intact. A future ad hoc Candidate rebuild may need fresh approval.

## First session

1. If desktop access is incomplete, **Meet FRIDAY** opens before screen capture starts. Choose **Try it** (⌘T) to put a note on your desktop. Choose **Remove** or press Escape to clear it. The example runs locally without permissions.
2. Choose **Set up** for the access you want. **Microphone** (⌘1) is optional for people who prefer typing. **Screen Recording** (⌘2) lets FRIDAY see the selected display without capturing system audio. **Accessibility** (⌘3) lets it click and type when you ask. macOS controls approval. If macOS offers **Later** after Screen Recording, you can finish Accessibility before restarting. For connected assistance, choose **Check key** and review the request before choosing **Connect FRIDAY**.
3. FRIDAY rechecks when you return. If a prompt doesn’t appear, use **Open Settings** and enable this copy under Privacy & Security. macOS lists screen access under **Screen & System Audio Recording**. Use **Access help** for **Check again**, **Show in Finder**, the exact path, the build fingerprint and **Restart FRIDAY**. A rebuilt local copy may need fresh approval. Control requires both Accessibility and the macOS input posting check. Input Monitoring is unnecessary. See the [ordinary launch guide](Docs/FirstRun.md).
4. Choose **Start using FRIDAY** when ready or **Set up later** (⌘Return) to continue with limited access. Return via **Settings → Manage access**. With cloud sharing and the mic off, try `add a note saying Hello`, then `clear drawings`. To test input after approving Accessibility, put a blank disposable TextEdit document in front and submit `type First draft`. Verify the text before trying `press cmd+a then type Revised draft`.
5. Use **Stop** or press Escape twice within one second. A spoken stop includes speech recognition latency. Already delivered input remains in the document. Hiding the bar stops work, clears the session and ends screen capture.

The app does not need broad Documents access for desktop control. If the build folder is inside Documents, revealing the bundle in Finder may involve protected file access. You can also select the path in **Access help**.

Drag the icon, status or empty glass away from a search field. Use **… → Mini, Small or Large** to choose a size. Small is the default. Click the keyboard or double-click the status to type, then press Return. **… → Return to Top Centre** docks below the camera or menu bar.

An aqua edge follows your voice. A violet edge with a pink highlight shows work such as Viewing or Typing. A green check appears briefly on completion. Use the mic to mute. Stop appears during startup, work and decisions. It ends work and listening, then shows Stopped.

FRIDAY draws its own pointer. Moving your mouse leaves a task running. Clicking, dragging, scrolling or typing outside FRIDAY hands control back to you. Focus changes can interrupt actions. In a focused text area, FRIDAY can also [verify a caret or text selection](Docs/Selection.md) in a window away from the main display origin. See [pointer support and verification](Docs/Workspace.md#independent-pointer) before testing in other apps.

Choose **… → Display 2**, say `switch to display two`, or drag across monitors. Use **Choose Window…**, `show windows` or `switch to Preview on display two` to focus a visible window. FRIDAY captures one physical display at a time. See [display and window controls](Docs/Workspace.md) for the limits with Spaces and minimised windows.

Control–Space toggles the bar by default. Use Settings to change it if macOS reserves the shortcut. The mic button or Command–D toggles listening while the bar is visible. If macOS declines a shortcut, open the orange **… → Shortcut unavailable…** for details. If Command–D is unavailable, use the mic button. Command–D in another app will retain its ordinary behavior. Speech requires a user-approved microphone and installed US English speech assets. The app checks for installed speech assets and explains what is missing. It does not install them.

The progress ring counts the two desktop permissions. Voice and OpenRouter are optional. In **Settings → General**, choose a permission to review its row. The bar’s **Set up** button takes you directly to the missing step. If both desktop permissions are enabled but no screen frame arrives, choose **Retry capture**. Review desktop access in Settings. The green check on the bar indicates a finished task.

## Open or switch apps

Try “Open Safari” to launch it or bring it forward. “Switch to Safari” works only when Safari is running. Both commands resolve locally and wait for final speech. If several copies match, choose the numbered path by clicking, typing or speaking its number. Escape cancels the choice. If an app name is misheard, try “Switch to the Codex app” or type the name as part of the command.

See the [seven-app results](Benchmarks/Workflows/README.md#seven-app-trial) and [next transcription checks](Docs/Speech.md#mac-command-transcription).

## Custom instructions

In **Settings → Instructions**, type a preference or choose **Dictate**. Choose **Stop dictation**, then **Insert text** to append the words to your draft or **Discard** to leave it unchanged. Finish with **Save and return**. The first 1,000 characters are included in visual requests. Dictated instructions are text for review and cannot execute commands while being recorded. Speech uses the same installed English (US) assets as the bar.

## Optional visual reasoning

FRIDAY uses `deepseek/deepseek-v4.1-flash-1214`. Supply your own `OPENROUTER_API_KEY` in the process environment or in a private `~/.env` file outside the checkout. Use the home file for Finder launches. Never paste a key into an issue, source file, test, or custom instructions. Choose **Set up key** in onboarding or **Settings → OpenRouter** for a copyable zsh command. You can also find it behind the information icon when a key is present. Paste the command in Terminal and enter the key at the hidden prompt. The command adds a missing entry to `~/.env` and limits that file to the owner. It leaves an existing entry alone. If the file already exists, the command requires an ordinary, writable UTF-8 file you own with no other links. It refuses an addition that would take the file over 1 MiB. The process environment takes priority. The file reader accepts a regular UTF-8 file up to 1 MiB. Use the exact uppercase variable name and keep its value on one line. Matching single or double quotes are optional.

The bar’s options menu and **Settings → OpenRouter** show how many requests FRIDAY has attempted this launch, reported charges and attempts without cost confirmation. The bar briefly flags each 10% step toward the local limits of 120 attempts or $2 in reported charges. Mini keeps the details in its menu. **Check key** also shows the key’s remaining allowance at the time of the check when OpenRouter supplies both figures. Check OpenRouter for actual billing, including canceled calls.

At 60 attempts or $1 reported, [new model calls pause](Docs/Design.md#reading-request-and-charge-counters). The current task can finish its existing plan. Listening turns off when the task ends. To allow more paid requests, wait until FRIDAY is idle with the mic off, open **•••**, review the counts and choose **Continue OpenRouter** for the limit shown. Each limit has its own decision. Give a fresh instruction and turn the mic back on if needed. You can keep using local commands without continuing. At 120 attempts or $2 reported there is no override.

**Key found** reports local presence. Choose **Check key** to authenticate with OpenRouter without sending a model request. **Key verified** indicates successful authentication at the time of the check. It cannot guarantee provider availability or account credit. Verification alone leaves sharing unchanged. Choose **Connect FRIDAY** after verification during setup or in **Settings → OpenRouter** to allow visual assistance, including comparisons of multiple images. The permission applies immediately and persists until you disconnect.

The app reads sharing and debug logging choices from its own saved preferences. Command-line switches and global defaults cannot opt you in.

Visual assistance can send one or two images of the selected display, recent text context, custom instructions, recognized speech as text, app name and actions to OpenRouter and its provider. When you ask to watch changes, a request can include up to four images. A previous permission limited to two images keeps that limit until you choose **Connect FRIDAY**. For a moving scene, try `/ask Watch for three seconds and describe the movement` during a task. This [timed observation](Docs/TaskQuestions.md#watch-a-moving-scene) samples four views of the focused window while work continues. OpenRouter usage may incur charges. Close sensitive windows first. Audio stays local and the microphone starts only when requested. **Disconnect** in **Settings → OpenRouter** revokes sharing immediately, even if you close Settings without saving other changes. Previously submitted requests may still be billed. The [instruction checks](Docs/Design.md#handling-a-request-to-keep-work-local) can miss spoken or typed restrictions. See [design and limitations](Docs/Design.md).

## Ask about one window

When idle and connected, focus the window and type `/window Which row is highlighted?` in the bar. The [read-only question](Docs/TaskQuestions.md#ask-about-one-window-while-idle) sends one image of that window and your question. It excludes other windows and conversation history. Check the entire window for private information first. FRIDAY declines the request if it cannot verify the target. Stop cancels pending work. Data already sent cannot be recalled.

## Work in part of a window

When another pane is moving, focus the intended window and type `/work-in bottom half click Play`. You can also say “Work in the bottom half of this window, click Play.” Choose top, bottom, left or right, then half or third. Each request sends one current image of that area and the goal. Keep the focused document and selected area visible. FRIDAY verifies the crop and the control again before clicking. Type or speak a fresh instruction to change the scope, and use Stop to end the task.

This route supports visible controls the app exposes as named, pressable Accessibility elements inside that area. Custom canvases and controls outside the crop require a different command. The general visual planner and the separate window-question tools retain their existing behavior.

## Ask while FRIDAY works

Use `/status` or say “Task status” to check a running desktop task. With DeepSeek enabled, use `/ask` followed by a question about the visible window, or say “Screen question” followed by the question. During work, you can also ask “While you work, which tab is selected?” or type “Keep going. Which value is shown?” A [timestamped answer](Docs/TaskQuestions.md) appears separately while the current task continues. To compare changes with sequence sharing enabled, try `/ask Watch for two changes to the percentage in the upper right. What was the first new value?` Keep the focused window fully visible on the selected display. A parallel question uses a separate capture of that window, including text entered as you work. Other windows can prevent a response. The underlying task may still use the full display. For a timed final view, try `/ask Watch for one second. Share only the final image.` A new instruction still steers the task. Stop cancels both.

## Move a selection with arrow keys

Focus a visible table and select one row. With visual reasoning enabled, type `/arrows Select the row labelled Cedar` or say “Use the arrow keys to select the row labelled Cedar.” FRIDAY sends the requested destination, the app name and a crop of the visible control. Review the proposed path and keys. It checks the selection and screen after every arrow. Stop can leave an intermediate row selected.

Use this only where moving the selection is harmless. The [navigation checks](Benchmarks/Selection.md) require visible, accessible items in a list, table or grid and an unambiguous path of up to 12 moves. The model can misread labels. Scrolling, hidden destinations and game canvases need a different approach. Explicit individual directions remain available locally.

## Choose arrows from the changing window

Focus a non-editable document in a fully visible window. Say “Steer for three moves toward the marker” or “Take over for three moves toward the marker.” You can also type `/steer 3 move toward the marker`. Give a limit of 1–90 moves. While sending manual directions by voice, the same request ends the manual queue and opens a fresh review. The microphone stays in Directions mode.

Runs above 12 moves have a 30-second limit after approval. The window review can cover that run past the app’s halfway request checkpoint. The cost checkpoint and app-wide limits still apply, and later tasks need their own review. Stop remains available during steering.

A new steering request cancels the previous arrow task. Check the result before proceeding. Each new goal requires a fresh review, even when the window stays the same. A rejected or malformed replacement can leave the prior task stopped.

Check the outlined window and approve only if the entire window, including tabs and controls, is safe to share. Each request sends one fresh window image through OpenRouter with the goal, arrows sent in this run, remaining move budget and any earlier model observations with a byte-identical image. Multi-move requests require sequence sharing. FRIDAY checks that the initial window has settled before asking for a move. After each key it waits for a settled change in the focused control. If fresh captures confirm the very same frame for at least 250 ms, FRIDAY can use a different arrow the planner already proposed for that image. For ordinary steering, a changed frame requires a new decision, even if an earlier view later returns. The controller withholds a repeated key in an unchanged view, and every key counts toward the original limit. An observed capture interruption stops the run. A visible change alone cannot establish that the move worked. Stop cancels further work. Prior requests and keys cannot be recalled. This requires a stable document identity and a control with identifiable bounds.

For a visible list, table or grid that reports one selected item through Accessibility, the model can choose a destination. FRIDAY can execute a unique path of up to 12 arrows within the approved move limit using that one decision. It verifies the app’s selected item and the change to the selection highlight after each key. A screen question during a route goes with the next approved model request if the destination has yet to be reached.

For a browser control, FRIDAY can also verify the focused page’s Accessibility ancestry and address. This can establish identity when the window supplies no document address. A change to a captured page, frame or document ends the run. The addresses are compared as local fingerprints.

If the approved view changes during a model reply, FRIDAY discards the old decision and can ask again from a fresh, settled view of the same document. These requests count toward the original request limit, including the discarded reply. Changes to focus, capture or the approved document stop the run. Stop remains available while FRIDAY is waiting.

While steering, ask one short question about the current view. Type `/ask Which tile is selected?` or say “Screen question, which tile is selected?” in normal voice mode. FRIDAY can include the question with the next approved steering image and display a timestamped answer while it continues. The request and move limits stay the same. If the run ends before another observation, it cannot take an extra image to answer.

## Trim a local movie

Say “Keep from one to three seconds of this clip” in normal voice mode or type `/trim 1 3`. For longer clips, enter elapsed time as minutes and seconds or hours, minutes and seconds, such as `/trim 1:08.250 1:24.500`. Fractional seconds are supported. Choose a local MOV, MP4 or M4V with one video track and at most one audio track. Keep the entire cut within continuous video. A gap in the picture or an audio-only tail will stop export. Select a new local MOV filename in the Save panel. Use ordinary files and folders outside cloud storage, without aliases or symbolic links.

To cut out the middle, type `/trim remove 1 3`. FRIDAY joins the first second directly to the footage starting at three seconds. Leave footage on both sides. Both retained sections must have continuous picture and, if present, sound.

FRIDAY renders a new clip on the Mac, checks the duration and track counts, and refuses to overwrite existing files. Stop can cancel the selection or export. Wait for the panel to close before starting another task. A clip already saved remains in place. Encoding can change quality, metadata and timing. Check the output before using it. This tool does not edit a project timeline.

Add any of the adjustments to the typed or spoken request, such as `with exposure minus one stop and saturation 130% and zoom 125% and gain plus two decibels`. Exposure accepts −10 to +10 EV, saturation accepts 0–200%, and center zoom accepts 100–300%. For a source with audio, choose either volume (0–400%) or gain (−12 to +12 dB). Boosting loud audio may clip. The file chooser lists the requested changes before rendering. The original file stays in place.

## Change a draft while FRIDAY types

Start typing through FRIDAY in an empty, non-sensitive text area. To edit that draft, type `/revise` and describe the change, or say “Revise this draft, keep the heading and shorten the paragraphs.” With DeepSeek enabled, review the request and full intended draft before sharing them as text through OpenRouter. This includes any part FRIDAY has yet to type. Review the proposed replacement separately before allowing the edit. See [draft revision and its limits](Docs/DraftRevision.md).

## Create and revise a drawing

Refining an open drawing can send up to four earlier drawing instructions from that preview to the model along with its current geometry. Closing it clears that context.

With DeepSeek enabled, type `/draw` followed by a description, or say “Preview a drawing of …”. Use `/refine` or “Refine this drawing …” to make changes while FRIDAY works or after the preview appears. Drag shapes or labels in the preview to reposition them. Undo and redo are available for local moves.

Use `/draw blank` or `/draw blank 900x600` for a local canvas. Shift-drag to draw an editable path. A later cloud refinement includes these marks. In the preview, choose **Export → Copy Artwork** and paste in a design app. Use **Copy as Vector** to offer only PDF and SVG. **Copy for Excalidraw** places editable elements on the Mac clipboard. For drawings with curves, the Excalidraw actions label their conversion to editable straight segments. Choose SVG for exact curves. Choose the receiving canvas and paste there yourself. Each copy action replaces the clipboard. **Save SVG…** and **Save Excalidraw…** create separate files. [Drawing previews and privacy](Docs/Drawings.md) explains what goes to OpenRouter, how to dismiss a draft and which editor checks remain open.

To [draw on an existing surface](Docs/Drawings.md#experimental-drawing-on-the-current-surface), select a freehand tool on a disposable local canvas, then ask to draw on this canvas or use `/stroke` with coordinates. The review shows the proposed lines and the destination. Approval changes the open document. Stop can leave partial marks. This experimental route requires an origin-aligned window on the main display and a verifiable drawing surface. Other window positions and many editors are unsupported.

## Tests and development

```sh
./Tests/test-core.sh
./Tests/test-audit.sh
./Tests/test-app-navigation.sh
python3 Benchmarks/workflows.py --check
./Tests/test-access.sh
./Tests/test-bar.sh
./Tests/test-workspace.sh
./Tests/test-setup.sh  # add --speech for local US English replay
./Tests/test-keys.sh
./Tests/test-release.sh
./build.sh --testing
```

These offline tests check policy, permission status, bar placement, microphone feedback, keyboard layouts and release guardrails. The build command creates a separate `build-tests/Takeoff.app` for supervised scenarios. See [the test guide](Benchmarks/README.md) for fresh trials, including a receiver-side editing test and optional speech checks. The ordinary build does not include the scenario runner. Passing isolated tests cannot establish that a downloaded app has desktop permissions.

## Test a workflow

Use **… → Start Test Session** in the bar. Confirm, then turn on the mic or type a command. A red recording symbol appears on the icon. Each session runs for up to 30 minutes or about 10 MB. Choose **End Test Session** or say “end test session” to finish. Hiding FRIDAY or quitting also ends logging. Stop cancels an action and mutes the mic. Ending the log alone leaves the current task and mic unchanged.

1. Try `open up Slack`, `switch to Safari`, `open Spotlight`, `search Spotlight for Slack` or `open Control Centre`. Use installed apps and disposable data. Spotlight search requires an empty, verified search field. Choose the result yourself. Control Centre uses Accessibility to press its menu bar item and leaves its switches alone.
2. Describe a failure right away, for example “test note, FRIDAY answered instead of opening Slack”. During a test, **test note**, **write a test note** and **in the test note** keep the rest of that utterance local. Start each new note with the cue. Notes leave the current task running. **Mark a Problem** adds a flag without text. Say “stop the test” to stop the task, mute and finish logging.
3. Choose **Show Latest Test Log** to reveal the file in Finder. Run `python3 Tools/test-log.py` for the latest timeline. Add `--text` to include private content. Pass a JSONL path to read an older run. A finished task means the runner completed. Check the receiving app to confirm the outcome.

These owner-only, plaintext files in `~/Library/Logs/FRIDAY/Tests/` include final speech transcripts, submitted commands, final replies, errors, app identifiers, display, focus, action and timing data. Partial speech has timing only unless used as a command. The log saves no audio, images or keystrokes from other apps. Some obvious credentials are masked. **Avoid sensitive input and review logs before sharing.** Files remain until deleted. Starting a test does not change visual assistance or its data sharing. Never commit logs.

A test session has its own log. Starting a new log leaves the running app’s limits of 120 model requests and $2 in reported usage unchanged. Review usage before reopening the app. Local commands remain available at the limit.

For an indexed report with errors and available provider costs, run `python3 Tools/audit-report.py "/path/to/session.jsonl"`. Add `--text` only for private review of speech, commands, replies and errors. Each report is a new owner-only file beside the selected log. Use a folder you own where others cannot write. Both tools accept a positive event limit such as `--through 1419`. By default the tools read only the selected session. For older sessions in the standard Tests folder, `audit-report.py --include-debug` also checks local debug logs for event counts and missing costs by process and time. Even summaries may identify apps and click positions. During a test, “test log” also flags a problem, including at the end of a comment.

### Desktop controls under test

Try “check my battery”, “show the Mac desktop”, “make it full screen”, “exit full screen”, “open the Window menu”, “focus the search field”, “press Command F” or “open Spotlight to search for an app”. Use “play music” and “pause music” in a foreground player with an identifiable control. A bare “pause” stops FRIDAY. When idle, “pause music” can pause playback. A running task treats a direct pause request as an interruption. “Volume up” and “brightness down” request one step in Control Centre. Unsupported or ambiguous controls stop with a message. See [desktop QA](Docs/Workspace.md#desktop-qa) for the evidence and remaining live checks.

## Local diagnostics

Enable **Local debug log** in Settings and choose **Save and return**. Follow events with
`tail -F ~/Library/Logs/FRIDAY/debug.jsonl`. Disable the checkbox to stop logging. The file
rotates at 2 MB with one backup (`debug.jsonl.1`). Delete both files to remove prior events.
Logs include timing, action names, numeric error codes, speech mode and activity, but omit
typed text, transcripts, audio, screenshots, credentials and free-form error messages.

The **Directions and pace** option limits voice input to short directions, speed changes,
Stop, mute and mode controls. Use “go faster”, “slow down” or “normal speed” to select Fast, Deliberate or Balanced while work continues. Say “normal mode” to leave it for the session, or disable it in Settings to
persist the change. With the mic on, try “clear drawings”. Look for `voice_start`,
`voice_status` with phase `listening`, then `mic_signal_detected` (a level threshold,
not proof of speech), `transcript` and `clear`. Local commands may skip `accepted`.
