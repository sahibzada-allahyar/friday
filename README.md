<p align="center">
  <img src="Resources/Takeoff.icon/Assets/Takeoff.svg" width="90" alt="">
</p>
<h1 align="center">FRIDAY</h1>
<p align="center"><strong>Talk to your Mac while it works.</strong><br>
Give a command, watch the pointer and change course mid-task.</p>
<p align="center">
  <a href="#build-and-run">Quick start</a> &nbsp;·&nbsp;
  <a href="GUIDE.md">User guide</a> &nbsp;·&nbsp;
  <a href="#what-leaves-your-mac">Privacy</a> &nbsp;·&nbsp;
  <a href="contributions.md">Open problems</a> &nbsp;·&nbsp;
  <a href="CONTRIBUTING.md">Contribute</a>
</p>

<p align="center">
  <img src="Docs/Media/reflex.gif" width="960" alt="FRIDAY follows a yellow button that jumps to a random spot after each click. The counter reaches 38.">
  <br>
  <strong>“Track the yellow dot for 8 seconds”</strong><br>
  38 hits in one run at normal speed &nbsp;·&nbsp; <a href="Benchmarks/Reflex/README.md">Try it yourself</a>
</p>

The button moves after every hit. FRIDAY reads the screen again, finds the new yellow dot and clicks it. The game counts each press. This run used one text command and local image processing. The microphone and cloud connection were off.

## Build and run

You’ll need **Apple silicon**, **macOS 26 or later**, Swift 6.2 or later and the macOS 26 SDK. From the root of the checkout, run

```sh
./build.sh
codesign --verify --strict "build/FRIDAY.app"
open "build/FRIDAY.app"
```

The app builds with Apple frameworks. Local commands work without an API key. This is an ad hoc signed source build for supervised use. Rebuilding can trigger fresh permission prompts. [Keep a working copy intact](Docs/Updates.md) while you test an update.

## First session

Open **Set up**. Accessibility lets FRIDAY send mouse and keyboard input. Screen & System Audio Recording lets it see the selected display. FRIDAY leaves system audio out of the capture. For voice, allow Microphone and any speech recognition prompt. If macOS asks for a restart, reopen the same copy. [Troubleshoot access](Docs/FirstRun.md)

With a blank TextEdit document in front, click the keyboard on the bar, enter `type First draft` and press Return. Check the document. Then try `press cmd+a then type Revised draft`.

**Stop** or **Esc twice within one second** interrupts the task. Input that already reached the app stays there. Start in a disposable document and keep the bar visible.

## Things to try

| In front of you | Give FRIDAY this instruction | What to look for |
| --- | --- | --- |
| A busy screen | `add a note saying Start here` | A note appears over the screen. Use `clear drawings` to remove it. |
| A blank canvas | `/draw blank 900x600` | Shift-drag a path, then export the drawing as [editable elements](GUIDE.md#create-and-revise-a-drawing). |
| A local movie | `/trim 1 3` | Pick the source and a new filename. [FRIDAY exports](GUIDE.md#trim-a-local-movie) a two-second clip and keeps the original. |
| A test window, with cloud access | `/window Which row is highlighted?` | FRIDAY [checks the focused window](GUIDE.md#ask-about-one-window) and sends a single image with the question. |

## What leaves your Mac

Local commands and on-device speech recognition work with cloud sharing off. For model assistance, FRIDAY uses DeepSeek V4.1 Flash through OpenRouter. You supply your own key and pay for requests. [Connection and billing guide](GUIDE.md#optional-visual-reasoning)

**Connect FRIDAY** allows visual requests. Depending on the command, they can include screen images, recognized text, recent instructions and app context. Watching changes can send up to four images per request. Keep private windows off the selected display. Use `/window` for a question about one window and check its contents first.

## Inside FRIDAY

[Screen capture](Sources/Sight.swift) · [Input and tracking](Sources/Drive.swift) · [Voice](Sources/Voice.swift) · [Model requests](Sources/Router.swift) · [Session control](Sources/Session.swift)

Run `./Tests/test-offline.sh` to build both app variants and run the offline suite in temporary directories. Live microphone, desktop and provider tests are separate. See the [test guide](Benchmarks/README.md), [acceptance matrix](Docs/Acceptance.md) and [known limitations](Docs/Status.md).

## Development principles

- **Keep the harness thin.** Give the model clear observations, reliable tools and concise feedback. Keep permission checks, cancellation and verification under application control.
- **Do not overfit.** A demonstration, prompt or benchmark is an example. Avoid hardcoded screen coordinates, expected answers, app-specific exceptions and scripts that recognize a test.
- **Do not overengineer.** Use the smallest change that solves the underlying problem. Add complexity only when a measurable failure calls for it.
- **Fix the class of failure.** When a command fails, identify the missing capability. Improve the tool, observation or feedback so the same fix works across applications. If reasoning is the bottleneck, evaluate a stronger LLM on varied tasks and compare accuracy, latency, cost and privacy before switching.
- **Prove the improvement transfers.** Reproduce the failure, keep a regression test, then test an unfamiliar variation and a case where FRIDAY should stop. Verify the receiving app’s state.

For example, if an editor ignores Select All, check the focused element and actual selection before typing. Test another editor and a focus change. Hardcoding the original window title or adding a fixed delay would leave the failure mode intact.

[How to contribute](CONTRIBUTING.md) · [Work plan](COLLABORATION.md) · [Design notes](Docs/Design.md) · [MIT license](LICENSE)
