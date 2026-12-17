# Placing the caret and selecting text in a shifted editor

A coordinate click in an already focused, writable text editor can place the insertion point. A drag between two characters in that field can select text after review. Takeoff shows the selection intent alongside the original step. If the editor contains an existing highlight, clear it before requesting a new selection. The operation preserves the physical cursor. It does not simulate moving highlighted text.

The route applies to shifted windows. An advertised press action keeps its usual click path. Named commands, right and double clicks, tracking, drawing and general custom views retain their existing behavior and restrictions. An eligible selection that fails a check stops without posting a mouse event or retrying.

## What Takeoff verifies

Takeoff binds the foreground app, selected display, visible window, document identity when available and focused text field. It checks the exact text and selected range before review and again after moving its overlay. Only editable, non-secure fields with readable content up to 5,000 UTF-8 bytes and writable selections qualify. The text stays in memory during this operation.

The Mac can provide the [character at a screen point](https://developer.apple.com/documentation/applicationservices/kaxrangeforpositionparameterizedattribute?language=objc) and [bounds of a range](https://developer.apple.com/documentation/applicationservices/kaxboundsforrangeparameterizedattribute). Takeoff compares the character and its two insertion edges. When the caret heights refer to another row, the full characters on both sides must independently identify the same line and ordering. Unclear midpoints, line wraps, clipped neighbors and split characters can therefore be refused.

One native text area reported [AXEnabled](https://developer.apple.com/documentation/applicationservices/kaxenabledattribute) as unsupported. This route requires explicit confirmation that the attribute is unsupported and absent from the element’s list. It then requires positive focus, writable value and selection, a single selection supported by both range attributes, and the adjacent-character checks. An explicit disabled state or any other error stops the action.

Only the selected range is written, once. Confirmation requires unchanged text, the exact requested selection, the same endpoint geometry, and, for nonempty selections, matching selected text. Accessibility checks and the write are separate calls. The receiver can change between calls. Inspect the field after an uncertain result.

### When a keyboard action follows

Takeoff checks the range reported by the editor because a blinking insertion point can be invisible to the normal pixel-change check. The ordinary click path still requires its own checks.

Takeoff retains the local field bytes, UTF-16 range, focus and window information for a single handoff within the active task. A keyboard action checks the live selection around any review and immediately before its first key. Typing also checks the proposed edit's starting cursor, including exact bytes. Missing, stale or changed evidence stops the operation. Subsequent typing chunks use the normal per-chunk acknowledgement. A replacement write, cancelled task or completed task clears the pending handoff. The final check and the keystroke are separate calls. A field can still change between them.

The offline suite checks 168 combinations of layouts and endpoints, with changes of text, caret, range length, region and field capabilities. It also checks two canonically equivalent characters encoded as different bytes. These checks leave the complete selection-to-keyboard handoff on a live desktop unverified.

## Reproduce

Run these commands at the repository root.

- `bash Tests/test-selection.sh --offline` checks generated positions, direction, Unicode boundaries, malformed attributes, cancellations, write counts and missing acknowledgements. It opens no window.
- `bash Tests/test-selection.sh --build-only` compiles the controller and disposable AppKit editor and prints their hashes.
- On an authorized, unlocked, idle test desktop, run `bash Tests/test-selection.sh --supervised-read-only`. Confirm that a selectable read-only editor is refused.
- After checking the first result, run `bash Tests/test-selection.sh --supervised` on the same test desktop. The controller selects only its own generated text. Leave the pointer and keyboard untouched. Each supervised mode requires at least 20 seconds of input inactivity when the controller starts. A harness running under a terminal can have different access from the distributed app.

The live checks require existing Accessibility, event-posting and screen access. They make no requests for permissions and capture no images. The child reports its own hit tests, bounds, selection and unchanged text status. Changing focus or moving the cursor invalidates the trial.

## Component results on December 16

The integrated controller `ec35568c985c` and generated editor `f557b846fbc0` refused a selectable read-only field and three impossible window IDs. The six permitted operations matched the receiving NSTextView, including one reverse selection. Its text and the system cursor stayed unchanged at the checks.

| Window position | Caret | Selection |
| --- | ---: | ---: |
| Upper left, inset | 219 ms | 273 ms |
| Lower right, inset | 211 ms | 278 ms |
| Center | 216 ms | 276 ms |

These Fast measurements include preparation, overlay motion timing, authorization checks, the Accessibility write and readback. The receiver independently confirmed its own state after another 70 ms. The benchmark exercises the same selection and Drive methods as the application, with no visible overlay, user prompt, planner, speech or session. It establishes no timing for the full app. Third-party editors, web content, other displays and arbitrary canvas events remain unverified.

## Checking the full selection session

Build a separate test app and disposable tools from the repository root. Use an authorized, unlocked Mac with an idle desktop. Stop if a permission prompt appears. Keep any approved ordinary app separate. No credential or microphone is required. The test captures the generated window into memory. It does not write images or send data to a provider.

```bash
umask 077
trial="$(mktemp -d "${TMPDIR:-/tmp}/takeoff-selection.XXXXXXXX")"
./build.sh --testing "$trial"
swiftc -swift-version 5 -parse-as-library Benchmarks/TextWindow.swift -o "$trial/Takeoff Notebook"
swiftc -swift-version 5 -parse-as-library Benchmarks/EditorGuard.swift -o "$trial/EditorGuard"
swiftc -swift-version 5 -parse-as-library Benchmarks/ReadPanel.swift -o "$trial/ReadPanel"
```

Run one case at a time. Leave the pointer and keyboard untouched for the entire command. The guard requires more than 20 seconds of inactivity. If the desktop changes or the guard halts, stop and inspect the failure. Evidence stays in the private trial directory. The second command only scores the result and can run offline.

```bash
sleep 22 && python3 -IBS Benchmarks/text_window.py range "$trial/results" --supervised "$trial" --app "$trial/Takeoff.app"
python3 -IBS Benchmarks/text_window.py range "$trial/results"
```

Repeat with `caret`, `reverse`, `readonly`, `highlight`, `drift`, `document`, `stop` and `escape`. Use a fresh directory for repeats. To test pairs of Escape handler calls, add `--gap 200`, `--gap 900` or `--gap 1200` to both commands with `escape`. A gap below one second should stop work. A single call or the longer gap should permit the subsequent approval.

The generated NSTextView independently derives and checks character hits after normalizing each endpoint. It reports selection changes, text integrity and pointer position. Takeoff receives a direct step in its scoped scenario runner. A passive Accessibility reader checks the review text, coordinates and appearance of the Allow once label before the scenario invokes the bar handler. It never presses a button or sends global input.

### December 16 session results

The initial testing executable `c1adf70af101` refused both a caret and a range because no explicit display was bound. Resolving the screen from the uniquely owned window fixed both in `5e561c7e62b5`. Nine cases completed with no receiver mouse or keyboard events, cursor movement, provider calls or unexpected text changes.

| Case | Result | Time to receiver | Time to confirmed range |
| --- | --- | ---: | ---: |
| Caret | UTF-16 offset 50 | 206 ms | 222 ms |
| Forward selection | Offset 34, length 15 | 128 ms | 172 ms |
| Reverse selection | Offset 34, length 12 | 134 ms | 159 ms |
| One Escape then approval | Offset 34, length 15 | 140 ms | 171 ms |

Caret timing starts at acceptance. Reviewed selections start at approval and exclude the wait for review. Each row is one observation. Two probes per reviewed case confirmed the description and coordinates and saw the Allow once label only in the later sample. Read-only text and preselected text were refused. A changed caret and a changed document during review each prevented the requested write. Stop cancelled in 16.52 ms from the handler and a scheduled later approval caused no change.

A follow-up double-Escape run halted before any app action when the usable screen area changed. Pair timings remain unverified. The portable driver now watches the usable area for a longer interval before starting. The completed runs used an earlier launcher with the same case instructions and a shorter startup interval. The portable scorer accepted all nine, rejected both original failures and rejected the aborted trial. The trials exclude physical input, speech, cloud planning, the ordinary installed app, a remote caret followed by typing, and transfer to other editors. The measurements do not establish overall task speed.
