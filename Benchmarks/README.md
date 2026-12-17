# Development tests

Run these commands from the repository root on Apple silicon macOS 26 or later. The application and native tests use the macOS SDK and Swift. Use Python 3.10 or newer for the runners and scorers. Basic desktop tests have no Python package dependencies. The private trial archive is deliberately excluded. Always generate fresh results.

Try the [Reflex moving target test](Reflex/README.md) to reproduce the README clip. It needs supervised desktop control.

## Without desktop control

Browse the [Mac workflow catalogue](Workflows/README.md) or check its data with `python3 Benchmarks/workflows.py --check`. This requires no desktop access, account or model.

```sh
./Tests/test-core.sh
./Tests/test-stream.sh
./Tests/test-app-navigation.sh
./build.sh
./build.sh --testing
codesign --verify --strict "build/FRIDAY.app"
codesign --verify --strict build-tests/Takeoff.app
```

Use `--rebuild` for a previously built app, after `--testing` if applicable. The default build uses `org.takeoff.desktop.friday`. The distribution build uses `org.takeoff.desktop`. The scenario runner is compiled only into `org.takeoff.desktop.tests`. Its permission state may differ from an ordinary launch.

The optional `./Tests/test-voice.sh` generates short phrases using Samantha and runs Apple transcription on local files. Use a Mac with English voices and speech assets already available. It does not need microphone input. The separate acoustic scenario uses live hardware. Run that scenario only with consent from everyone present.

## Ordinary launch and supervised steering

The [first-run test](../Docs/FirstRun.md) opens a regular app with verified identity and checks the bar, interruption, and optional TextEdit steering. The [web arrow test](../Docs/WebKeys.md) is a separate opt-in build of that driver. It opens an external site in a temporary WebKit window, verifies received directions and observes canvas changes. Both tests need a quiet desktop with setup complete.

[Reviewed arrow navigation](Selection.md) uses a disposable AppKit table to verify approval, individual key pairs, selected rows and focus changes. The scorer runs offline. A supervised provider test requires explicit opt-in and can incur charges.

## Simultaneous visual questions

[Concurrent visual observations](VisualPressure.md) sends two explicitly requested questions about a generated changing dashboard and checks the receiving window, visible answers and Stop. The scorer runs offline. The supervised model run needs an explicit flag and can incur charges.

## Supervised local desktop trial

For an offline browser receiver with trusted key events and independent board snapshots, see [WebTrail](WebTrail.md). The replay cases use files and keep the microphone off.

These tests move the real pointer and type into disposable windows. Use a clear desktop with screen capture and input permissions for the test launch context. Avoid simultaneous keyboard or pointer use. Close sensitive windows, keep Stop within reach and use only synthetic data. An active desktop and macOS permissions are prerequisites. No runner should grant them for you.

```sh
trial="$(mktemp -d)"
swiftc -O Benchmarks/Notebook.swift -o "$trial/Takeoff Notebook"
python3 Benchmarks/run.py Benchmarks/quick.json "$trial/quick" --fixture "$trial/Takeoff Notebook"
tail -1 "$trial/quick/truth.jsonl"
```

Check the recipient’s final state for the exact text `Updated draft`, Pin on, and zero sends. The fixture’s Send button only increments a local counter. Use a new output directory for each run.

For progressive bar input, editing in a local WebKit form and a new temporary TextEdit document, continue with the same temporary folder.

```sh
swiftc -parse-as-library Benchmarks/TypeCorrection.swift -o "$trial/operator"
python3 Benchmarks/run.py Benchmarks/edit-with-focus.json "$trial/focus" --fixture "$trial/Takeoff Notebook" --operator "$trial/operator"
python3 Benchmarks/score_entry.py "$trial/focus"
python3 Benchmarks/compose.py "$trial/form" --app build-tests/Takeoff.app --trace
python3 Benchmarks/textedit.py build-tests/Takeoff.app "$trial/editor"
```

`python3 Benchmarks/standalone.py "build/FRIDAY.app" "$trial/ordinary"` checks an already running ordinary copy with a fresh, on-device session, settings closed and an empty bar. It opens the disposable Notebook and hides the bar at the end. Use this separately from scenario testing. See [the grid protocol](Grid.md) for throughput, timing boundaries and missed inputs.

## Native and browser text entry

Use a trusted, separately built `--testing` app and an authorized, unlocked Mac. Close other test apps and Settings. Supervise on a disposable desktop. Leave input idle for 20 seconds. Stop if macOS displays any prompt. This exercises local command parsing and actual delivery in generated receivers. All content is synthetic. Neither test uses the microphone or a model. The WebKit host is ephemeral and rejects navigation. No button is pressed in the receiver.

```sh
edit_trial="$(mktemp -d)"
swiftc -swift-version 5 -parse-as-library Benchmarks/EditorGuard.swift -o "$edit_trial/EditorGuard"
swiftc -swift-version 5 -O Benchmarks/Notebook.swift -o "$edit_trial/Takeoff Notebook"
python3 -B Benchmarks/editor_cases.py "$edit_trial/native" \
    --app ./build-tests/Takeoff.app --fixture "$edit_trial/Takeoff Notebook" \
    --operator "$edit_trial/EditorGuard"
python3 -B Benchmarks/web_entry.py "$edit_trial/web" \
    --app ./build-tests/Takeoff.app --operator "$edit_trial/EditorGuard"
```

The operator checks for user activity, screen lock, focus loss, missing grants and visible system prompts. The driver checks the test identity, makes the app refuse an impossible target and uses a new owned receiver per case. These are safeguards for supervised testing. The desktop monitor samples periodically and cannot prevent all races. Use a fresh directory to repeat. For offline scoring run either Python command with just its recorded directory. Keep that directory private. It contains commands, receiver text, application events and local paths.

The [field results](../Docs/Workspace.md#typing-into-a-new-editor) distinguish receiver edits from app acknowledgments. In the native test, the first edit after redirection must preserve the heading. Typed and button Stop require an unfinished prefix, a handler time below 100 ms and at least 1.4 seconds of quiet. In WebKit, single-line fields must reject line breaks for the correct reason. Every intended write must match the form. The JavaScript startup call brackets the browser clock. Report both limits on the last instruction to DOM interval.

### Continuous typing

Reuse the same setup and a fresh output directory. The first four cases simulate a receiver changing its caret, contents, document or available document metadata after three edits. For the last two of those cases, Notebook changes the represented URL and Accessibility identity in place using synthetic URNs, without opening files. Takeoff should pause and distinguish a confirmed change from loss of evidence. The last two cases measure whether a pace change takes effect during a single draft. All six run locally with generated data.

```sh
for case_name in selection content document unavailable accelerate reverse; do
    python3 -B Benchmarks/editor_flow.py "$case_name" "$edit_trial/flow-$case_name" \
      --app ./build-tests/Takeoff.app --fixture "$edit_trial/Takeoff Notebook" \
      --operator "$edit_trial/EditorGuard" || break
done
```

The scorer measures UTF-16 units per second between the first and last received edits in each phase. These inputs are ASCII. The fast phase must be at least twice as fast as the deliberate one. The test also rejects a new post logged before the preceding editor callback. For interruption and model tests see the [screen-question protocol](../Docs/TaskQuestions.md#fast-typing-and-delayed-answers).

## Additional tools

- Read each scenario before running it. JSON with `cloud` enabled and tools using `--cloud` make paid provider calls. The paired watch test also uses the provider. Follow [the privacy instructions](../GUIDE.md#optional-visual-reasoning) first.
- `voice_cases.py` uses the macOS Samantha voice and FFmpeg. Replay and pixel-analysis tools can require FFmpeg and ffprobe. The launch-video analysis additionally uses NumPy. The optional reference download helper uses yt-dlp. No external media is required to build the app.
- The [grid speech recipe](Grid.md#speech-and-mixed-input) generates `grid-steering.aiff` in a temporary directory. Audio recordings and media-derived direction clips are excluded.
- Keep output local. A runner can write screen captures, command text, timings and actual document content. Do not commit the output folders.

## Recreating optional inputs

With the US English speech assets and Samantha voice already available, run `./Tests/test-voice-race.sh` to test repeated words, a typed interruption and an isolated Stop. It generates the two audio fixtures locally. Recognition can vary between runs.

For synthetic speech scenarios, run `python3 Benchmarks/voice_cases.py "$trial/speech"`. To derive the direction replay from your own local copy of the English launch video, use `python3 Benchmarks/voice_cases.py "$trial/directions" --only-directions --launch "$video"`. This invokes the timing analysis on that file. It requires NumPy, FFmpeg and ffprobe. Set `video` to the local file path first. No separate timing archive is necessary.

For an aggregate grid comparison, use one fixture executable and the same app throughout. Follow [the grid procedure](Grid.md#reproducing-the-automated-runs) with output names `release-balanced-1` and `release-fast-1` under the same temporary directory. Number any repetitions consecutively. Run `python3 Benchmarks/score_release.py --evidence "$trial" --app build-tests/Takeoff.app`. Other run series can use `--prefix`. The optional combined hardware and visual audit takes two explicit local paths, `--hardware` and `--cloud`.

## Compare intermediate observations

Use the isolated test build and generated Notebook on an idle supervised desktop. This is a paid model test. Only the selected synthetic window is captured. The scenario explicitly permits the four-image sequence for this process. It does not change the saved preference of the ordinary app.

```sh
python3 Benchmarks/run.py Benchmarks/sequence.json "$trial/sequence" \
  --fixture "$trial/Takeoff Notebook" --change 2.0,2.9,3.8
python3 Benchmarks/score_sequence.py "$trial/sequence"
```

The notebook chooses four distinct values locally. The user asks for the one immediately after the first change. A pair of the final two images cannot establish the answer. The scorer checks transition timestamps, image count, exact answer, no edits, no sends and completion. Keep the generated truth, model output and event logs outside Git. See [the planner-only comparison](../Docs/PlanProbe.md#temporal-comparisons) to isolate recognition from live capture.

## Speech during typing and a paid screen question

Run `python3 -B Tests/test-fusion.py` for the offline scorer checks. The supervised version below types in a fresh Notebook. It plays generated audio directly into on-device recognition, with no microphone or speaker. Each run can send one synthetic Notebook image and its question to OpenRouter through the app. Only run with permission to use the provider and a configured test setup. Use a clear, unlocked test desktop with the grants described above, English speech assets, Samantha and FFmpeg. Keep the generated files private.

```sh
trial="$(mktemp -d)"
./build.sh --testing "$trial/app"
swiftc -swift-version 5 -parse-as-library Benchmarks/EditorGuard.swift -o "$trial/EditorGuard"
swiftc -swift-version 5 -O Benchmarks/Notebook.swift -o "$trial/Takeoff Notebook"
for mode in spoken typed; do
    python3 -B Benchmarks/fusion.py "$mode" "$trial/$mode" --share-one-crop \
        --app "$trial/app/Takeoff.app" --operator "$trial/EditorGuard" \
        --fixture "$trial/Takeoff Notebook" || break
done
```

The spoken case asks for the changing code while typing continues. A typed pace change arrives mid-question. The second case submits the question from the bar and steers pace by speech. Both end with spoken Stop. The isolated test build rejects unexpected routing before dispatch. A stale build fails preflight. Rerun only the scorer with `python3 -B Benchmarks/fusion.py spoken "$trial/spoken"`.

To [check local progress during the paid request](../Docs/TaskQuestions.md#checking-progress-during-inference), use `spoken-continue` and `typed-continue` with a fresh trial directory and add `--progress` on both runs and rescoring. Each run still allows one question crop. An early progress event, missing visible status or canceled answer fails the trial.

The scorer compares every text post with both key edges, the draft and the caret in Notebook. It checks the number of UTF-16 units per dispatch and the measured pace, continued editing through inference, one image and one cost receipt, three random readings and the timestamped answer after another change. It uses local Vision only on proof frames containing the generated window and Takeoff panels. Answer times are upper bounds from samples. Speech times start at the measured end of each generated phrase. Stop must be logged within 500 ms, cancel in under 100 ms and remain quiet for over 4.5 seconds. An edit received after Stop handler entry fails even if its key pair was already in flight. This is a restricted synthetic interaction test. It cannot establish live-mic reliability or unrestricted planning performance.
