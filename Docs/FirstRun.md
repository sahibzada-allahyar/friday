# Ordinary launch and control access

## Checking the running copy

When multiple builds have the same name, open **Access help** and check the location. Use **Show in Finder** to locate the actual running app. Compare the 12-character build fingerprint in setup to the first 12 characters of `CDHash` in the following read-only check. Replace the example path with the exact app you intend to run.

```sh
codesign -d --verbose=3 "/path/to/FRIDAY.app" 2>&1 | grep '^CDHash='
```

On December 16, after the user completed setup for a new build, the only active FRIDAY was an older copy with the same bundle identifier and version. A ready bar belonged to that older process. Opening the intended copy directly showed microphone authorization with Accessibility, input and Screen Recording still off. The observation did not establish which launch method reopened the old copy.

When macOS offers **Later**, keep the app open, finish granting access for the exact copy and select **Restart FRIDAY** inside setup. If macOS has already relaunched the app, check the running identity again. Preserve any previous working copy and its access entries. Never rely on an older build's grant as evidence for a replacement.

On an in-app restart, the caller checks the bundle and executable locations, identifier and live signature. A replacement with the new startup code validates its expected identity and waits up to six seconds to obtain exclusive control. The new session starts only after the previous one has exited. Ordinary launches also check for running FRIDAY and Takeoff copies. A separate launch of an older app without this guard remains possible. An external system relaunch can choose another copy. Confirm the code signature, current access indicators and an actual disposable task after a restart.

Run `./Tests/test-access.sh` to exercise access combinations, identity changes and an isolated process lock. These checks use command-line processes and cannot grant macOS permissions, test the System Settings interface or prove a live restart. An ad hoc signature can change with every build. Stable releases require consistent signing and verification on another Mac.

## Editor identity and visible phrases

A December 16 local trial of `snapshot-153` verified a single running FRIDAY and a ready bar after the owner enabled access. The first text edit failed within 135 ms. The disposable TextEdit file stayed empty. A separate request for an arrow on a phrase in a prefilled file failed in 542 ms.

The text area advertised a description but returned a general Accessibility failure for it. Twenty individual and twenty batched reads agreed. FRIDAY had discarded the initial failure and then rejected it during cursor verification. The fix retains that status only for an otherwise unnamed native editor. A changed status or label still blocks input. The guidance path also checks the visible character range and stable bounds in the focused text area. It cannot arm a later “click it”.

An isolated read-only caller used the new methods on a real disposable document. It verified the cursor 12 times and found the same phrase 12 times. The first lookup took 40 ms and the others at most 2 ms. These checks exclude input delivery and drawing the overlay. See `Tests/DraftEditorTests.swift` and `Tests/FrameTests.swift` for regressions. To exercise a full build, type a short phrase in a blank disposable document, replace it, ask for a circle on a unique visible word, repeat with a duplicate, and check that a failed lookup cannot direct a later click. Confirm the receiver contents and pointer location independently.

The [first-run driver](../Benchmarks/FirstRun.swift) tests the regular Mac app. LaunchServices opens the exact supplied URL without app arguments. The driver checks the bundle path, executable, supported bundle identifier, launch time and regular activation policy. It refuses to start if Takeoff is already running, if the driver lacks Accessibility access or if the saved cloud preference is enabled.

## Observed result on December 15, 2026

A supervised launch on macOS 26.7.3 of executable `e80fdf1d28715faafa07d43eb4d240db38778b2718ff693b55ecd262b417b272` **failed the TextEdit check**. This is a baseline for that executable. Permissions and behavior must be tested separately for every distributed build.

| Ordinary interaction | Observation |
|---|---|
| Launch | The regular app’s bar became accessible after 740 ms. Settings opened with screen access available, control unavailable and microphone optional. |
| Setup | All three permission controls were present. The bar reported local readiness despite the missing control access. That status was misleading. |
| Local note | The field cleared, ready status appeared and one more app window appeared. The driver did not inspect rendered text pixels. |
| Stop | The active indicator appeared during a two-second wait. The stopped state was observed 148 ms after the test initiated the button press and remained past the original deadline. The measurement includes Accessibility dispatch and polling. |
| Hide and reopen | Hide removed the bar and left Settings visible. Opening the same app URL restored the bar in the original process. This exercises LaunchServices reopening, without a physical Dock click. |
| First edit | The new, focused TextEdit document remained empty. Takeoff reported “Allow Accessibility in Privacy & Security.” The app and disposable editor both quit. Replacement and the focus-loss test were not reached. |

The status showed a discrepancy between screen and control access. This test did not inspect or change macOS privacy settings and cannot establish the cause. The driver’s own Accessibility access does not establish Takeoff’s ability to post input. Successful tests of a separate test build cannot establish that access either.

## Independent permission diagnosis

In a separate read-only diagnostic, macOS recorded two Accessibility preflights and a PostEvent preflight for the first launch. All three checked an earlier build’s code requirement and failed with OSStatus `-67050`. The ScreenCapture check matched the running app’s code hash and succeeded. An older development build had the exact hash required by the input checks. This explains how a similarly named entry could appear enabled while the current app lacked control. The initial diagnosis used the system log. After the owner reauthorized the intended app, a separate read-only query scoped to Takeoff’s permission records matched its Accessibility and Screen Recording records to the same signature. A separate Accessibility record matched the development app. The older input requirement was absent. That local build used the filename `Takeoff Local.app` and a separate bundle identifier. The current ordinary local target builds `FRIDAY.app`.

To identify a particular local copy, open **Access help** from onboarding or **Settings → Manage access**, select **Show in Finder** and compare the displayed fingerprint to the first twelve characters of `CDHash` from `codesign -d --verbose=3 /path/to/FRIDAY.app`. An [ad hoc signature](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) can change after a rebuild. The shell’s own Accessibility result cannot diagnose a separately launched app.

## Retesting the original executable after reauthorization

The same executable received successful Accessibility and PostEvent checks. The first edit arrived in a fresh TextEdit document in all three runs. These trials used an ordinary launch without special arguments. They exercised the original executable, before the subsequent source changes.

| Run | Result |
|---|---|
| First | The bar appeared after 361 ms and Stop was observed after 103 ms. Replacement failed. Both the editor and the saved file still contained only the first edit. The cause was not isolated. |
| Second | The bar appeared after 247 ms and Stop was observed after 108 ms. Exact replacement arrived. The disk copy had not caught up at 26 seconds. A later check verified the expected replacement both in the editor and on disk and the test editor quit. |
| Third | The bar appeared after 303 ms. Stop was observed after 114 ms and held. The first edit appeared after 116 ms and the replacement after 283 ms. Both remained exact. Moving focus during the delayed third instruction prevented the stale edit. The file matched at cleanup. Both processes quit. |

Edit timings begin with the request to press the bar’s Send button and include Accessibility dispatch and observer polling. They exclude composing the command, speech recognition and cloud planning. In the third run, a focus-change refusal appeared 1,848 ms after the switch during the two-second delay. The observed state was unchanged at the end. No real message was sent. The setup window stayed closed on the authorized launches, so there was no in-window fingerprint to compare.

The new driver checks the displayed hash if present and allows up to 55 seconds for the test file to reach disk before cleanup. The source now rechecks the keyboard target and verifies a bounded editor replacement without repeating keystrokes on failure. That code needs its own authorized real-app tests.

## Local build with access unavailable

A second supervised launch on the same Mac on December 15 tested `org.takeoff.desktop.local`, executable SHA-256 `5599a15c9e3540f123b822df393578832312aedb8da7d7ef406cd7477a9feebd`. The new process matched the requested bundle and executable paths. Settings showed the exact bundle path, the identifier and a 12-digit hexadecimal fingerprint. Independent signature verification succeeded and yielded the expected CDHash prefix `357b65f43e17`. The driver checked the displayed fingerprint’s format only. Its value still needs comparison.

The bar became accessible after 1,190 ms. Settings reported Screen, Control, Accessibility and Input unavailable, with the microphone optional. The bar showed **SETUP** at launch, after a successful local note and after Stop. The driver observed the stopped state 130 ms after initiating the press during a two-second wait, including dispatch and polling. It persisted beyond the original deadline. Hide left Settings visible and reopening restored the bar in the same process.

Takeoff refused the first TextEdit instruction with “Allow Accessibility in Privacy & Security.” The new document and saved file remained empty, and both test processes quit. No prompt appeared and no permissions changed. This confirms safe refusal in that state. The driver returned `passed=false` and `edit_refused` because editing requires access. Replacement and focus loss remain untested for this build.

## Guidance and interruption

In an ordinary on-device run with a separate disposable [Notebook](../Benchmarks/Notebook.swift), all four typed instructions completed. The receiver confirmed exact text, one Pin activation after the follow-up, zero button changes before the explicit click and zero sends. The first delivered key event to exact text took 49.6 ms. Pin activated 409.6 ms after the click command returned from Accessibility. The bar was ready at 568 ms. Guidance paint time was not measurable because another floating window was present before the guidance request. This result measures one controlled target.

A separate trial of entering a correction in the bar while the original build typed in TextEdit stopped on interference. A macOS permission prompt was active during that trial. It ended before the correction was submitted. No mid-stream steering or active-typing Stop success can be inferred. The driver now refuses to start alongside other Takeoff builds or while System Settings is frontmost, and refuses to queue behind another desktop test. Run desktop trials only when a person has explicitly set aside the desktop for testing.

## Verified local build and interruptions

On December 15–16, 2026, tests targeted the regular `snapshot-007` build on macOS 26.7.3. Executable SHA-256 was `321b886d430c3f28f679ef5dedbfbd123103d2a968b1c38df2f36fc5c1f2a074`. This build predates the new onboarding and navigation code. The app ran on device, with microphone and cloud sharing off.

Accessibility and event posting initially checked the previous local build’s requirement and failed. The screen grant already matched. Once the owner removed the stale local Accessibility entry and added this exact bundle, both records matched. The process passed its own checks, received a screen frame and delivered real input. Documents access remained off. A separate TextEdit trial observed exact accented text in 125 ms and exact replacement in 236 ms. Moving focus during a delayed action prevented the stale text. The saved file matched. The test checked the original document and did not instrument every other possible receiver.

### Typed steering

During a 4,250-character stream, enter a correction in the bar. Confirm the document continues to grow during entry. On submission verify the exact replacement, then stop a second stream in progress. Timings below include observer polling. Correction starts at the Send request. Stop starts immediately before the Stop button action. A one-second hold checks for late edits after each intervention.

| Bar input | Characters at three checkpoints | Replacement | Stop | Extra characters from Stop request through hold |
|---|---|---:|---:|---:|
| Accessibility field updates, first attempt | 48, 88, 120 | Aborted before Send | — | — |
| Accessibility field updates, rerun | 40, 80, 120 | 244 ms | 109 ms | 0 |
| Independent field updates | 48, 88, 128 | 224 ms | 107 ms | 0 |
| Individual key events | 328, 624, 1,168 | 232 ms | 111 ms | 0 |
| Independent key events | No complete set | Aborted | — | — |
| Individual key events, rerun | 312, 592, 1,144 | 224 ms | 115 ms | 0 |

A second document appeared in the first disposable editor. Inspection found the intended file still focused and its prefix correct. The revised driver requests no state restoration for that process and checks for a single unchanged window before typing. The independent per-key abort used a combined focus, prefix and stream-length guard. Its specific cause remains unknown. The current driver records separate reasons. Both interrupted trials left their editors open. Successful trials checked the saved bytes and closed only the processes they launched. Autosave took about 29 seconds after the interaction.

The bar received Accessibility value changes or synthetic Unicode key events delivered to its own process. The test does not measure a human typing or speaking, an interrupted network request or a focus switch to another document in the same app. See the [real board trial](WebKeys.md) for separate browser measurements.

## Compact bar driver

Use Small or Large for the current drivers. The driver locates a single bar belonging to the verified process. It can expand Small using **Type a command**. It requires a blank, enabled field and a supported Accessibility confirm action for Return. If a draft is present, the driver leaves it in place. Mini, setup, review, microphone activity, cloud sharing or missing controls prevent the test from proceeding. The driver checks the brief Stopped feedback and subsequent return to Ready. It does not reopen menus or change the user's size setting.

On December 16, a separate guarded host with the real panel passed nine trials. The bar accepted 32 exact command strings, split evenly between expansion and an already visible field. Four Stop tests passed. Five refusal cases preserved the original state. This isolates the bar and driver from ordinary-launch permission checks, real TextEdit steering and [WebKit input](WebKeys.md). Repeat those checks before assigning the earlier live results to a new build.

## Live Candidate check on December 16

An ordinary, already running Candidate built with the sources in `snapshot-130` matched its on-disk path and code signature. Preview quit normally. The candidate reported all three access controls enabled. Closing its settings without saving restarted capture and the app reached local Ready after a frame. Cloud sharing and the microphone stayed off. Microphone input, speech recognition and sustained capture remain separate tests.

A local driver used the same guarded bar and TextEdit checks as the commands below. It submitted synthetic text through the command field and read back the result from each new, single-document TextEdit process. Times below begin at confirmation of the typed command and include observer polling.

| Trial | First text | Select All and replace | Saved result |
|---|---|---|---|
| First | Exact at 135 ms | Paused at 250 ms with a Select All verification error | First line unchanged |
| Repeat | Exact at 110 ms | Exact at 307 ms | Replacement verified |

The second trial also stopped a 1,800 ms wait. Stopped appeared within 332 ms of starting the guarded button action. There was no late completion or text change past the original deadline. This includes control lookup and verification. Both test editors quit after autosave and the driver removed both disposable files. The refusal is intermittent. The first trial cannot distinguish a changed field, unavailable selection metadata or a transient read failure. Do not automatically retry an edit after a refusal.

## Reproduce

Record the foreground receipt separately from the background and cleanup checks. In the updated driver, `editor_check` identifies an interruption during the foreground read. `background_editor_check` and `cleanup_editor_check` cannot overwrite that result. Only a different verified document URL counts as `document_mismatch`. A missing window, changed field, dialog, unavailable URL or failed read makes that sample inconclusive. Keep these trials in the failure count. In older driver results, `document_mismatch` could also indicate an unavailable window or failed read.

Use a disposable Mac desktop with private windows closed. The regular app can observe the selected display when screen access is already available. Use a trusted local build, an already authorized test host and a quiet desktop. Do not type or switch apps during the test. If a setup window appears, the driver inspects it, reports the unmet precondition and leaves it open. Finish setup separately before running a desktop trial. The driver checks the full running signature against disk and waits for local readiness after the first frame. The driver never presses a permission or microphone control, approves a dialog or changes preferences.

Run from the source directory, replacing the bundle argument with the exact copy under test. To exercise Candidate, build with `./build.sh --candidate` and use `"$PWD/build/FRIDAY Candidate.app"`. The fresh-launch driver expects all Takeoff variants to be closed beforehand.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -O -parse-as-library -module-cache-path "$scratch/cache" \
  Benchmarks/FirstRun.swift -o "$scratch/FirstRun"
"$scratch/FirstRun" "$PWD/build/FRIDAY.app" --textedit "$scratch" > "$scratch/result.json"
cat "$scratch/result.json"
```

### Test a copy that is already open

For an approved running build, use the same compiled driver with `--attach` and its full 40-character CDHash. Compare the hash with a trusted build record and verify the exact absolute path. Keep the microphone idle and sharing off. The first command below reads status only. The other two submit disposable requests. Run them individually and check each JSON result before proceeding.

```sh
app="$PWD/build/FRIDAY.app"
"$scratch/FirstRun" "$app" --attach "$approvedCDHash"
"$scratch/FirstRun" "$app" --attach "$approvedCDHash" --textedit "$scratch"
"$scratch/FirstRun" "$app" --attach "$approvedCDHash" --textedit "$scratch" --steer
```

Attach mode checks the requested path, both signatures, the running process and the idle bar. It leaves the assistant running. It skips the separate hide, reopen and deliberate focus-loss trials. Require `passed`, `attached_preserved` and, for an editor trial, `saved` and `test_editor_quit`. These are automated diagnostics. Keep them separate from any recording of live user input.

### Interpret the results

To pin the build, set `TAKEOFF_EXPECTED_SHA256` in the driver’s environment to the previously verified executable digest. A mismatch stops before launch. Omit `--textedit "$scratch"` to check only Takeoff’s own interface. A nonzero exit or a false `passed` field indicates an unmet requirement. On the compact bar, Hide is a menu item. The driver reports `hide_reopen_skipped` and leaves this separate menu test open. Check that field alongside `passed`. The JSON contains checks, timings and an executable digest. The PID and launch time go to standard error. No screenshot, speech, credentials, document contents or user paths are written to the report.

Append `--steer` after `--textedit "$scratch"` for a separate test of continued progress while a typed correction is entered, exact replacement and Stop during typing. Use `--steer-keys` instead to post individual text key events only to the focused, verified Takeoff bar. This needs the driver’s own existing event-posting access. Both tests observe the editor for five seconds after each intervention. They require exact replacement, no observed further growth of superseded text, and a visible Stop within 100 ms. The timings include dispatch and polling. A change across the first read may have already been in flight. A failure can leave the disposable document open for inspection.

The steering report splits Stop into `stop_ax_roundtrip_ms` and `stop_observed_after_return_ms`. The second interval includes receiver and bar checks. The 100 ms target applies to the entire observation. The return of an Accessibility action does not establish when a frame was presented or when a physical click took effect. The optional `command_button_ax_ms` samples come from normal compact bar expansion and provide a same-process comparison. If stability fails, inspect `stability_cause` and `stability_elapsed_ms` to distinguish a changed document from loss of focus.

With `--textedit`, the driver creates a new empty file in a private scratch subdirectory and opens a fresh TextEdit process. It checks for a single matching window, the exact document URL, active text area and known starting content before every submission. It sends local instructions through Takeoff’s bar. The expected first text is “Café in Montréal”, followed by replacement with “North garden at noon”. In the fresh-launch test, a third command waits two seconds before typing. The test activates Takeoff during that wait and expects a focus-change refusal with the document unchanged. The driver checks autosave before asking its own TextEdit process to quit. A changed or unsaved file can leave the test window open. The scratch folder is retained for inspection.
