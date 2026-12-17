# Checking reviewed arrow navigation

This test uses AppKit to move the selected row. It observes real selection callbacks and key pairs in a disposable process. It does not automate an installed editor or modify the Takeoff source.

## Start with local tests

Use [the Mac build prerequisites](../README.md) and the standard test target in a clean checkout. The pure frame and stream tests need neither GUI access nor an account. The desktop checks require an authorized, unlocked Mac, Screen Recording and Accessibility for the test environment and an idle supervised desktop. A separate testing build can have different permissions from your ordinary app. The preflight stops if the required access is missing.

```sh
bash Tests/test-frame.sh
bash Tests/test-stream.sh
python3 -B Tests/test-arrow-score.py
trial="$(mktemp -d)"
bash build.sh --testing "$trial/app"
app="$trial/app/Takeoff.app"
sleep 22 && python3 -B Benchmarks/selection.py "$trial/offline" --app "$app"
```

The passive operator needs 20 seconds without user input. The offline case uses the ordinary typed request with sharing off. Expect a refusal with zero reviews, zero keys, zero cost and no model request. No microphone is used. If a permission dialog appears, stop the trial.

## Check one live request

Use an already configured OpenRouter account and review [what Takeoff shares](../GUIDE.md#optional-visual-reasoning) first. Each `--cloud` trial enables the test process to contact OpenRouter and request a paid model proposal from a crop of the generated table. An additional unauthenticated warm-up request may establish a connection without sharing any screen content or instruction. No ordinary app preferences are changed. The testing driver schedules the approval through the normal panel at 5.5 seconds for movement cases. The receiver accepts only the expected marked arrow keys. Run only on a supervised desktop with no personal content in the receiver.

```sh
sleep 22 && python3 -B Benchmarks/selection.py "$trial/forward" --app "$app" --cloud
python3 -B Benchmarks/selection.py "$trial/forward"
```

Omitting `--app` scores existing evidence without running any application. Keep the entire trial directory local. Each run requires a fresh output folder. Select the case with the last path component.

| Case | Expected receiver evidence |
| --- | --- |
| `forward` | Four Down events move from Gold to Violet, rows 1 through 5. |
| `reverse` | Three Up events move from Violet to Bronze with source-list styling. |
| `shift` | Repeat forward near the other edge of the display. |
| `status` | Answer a progress question locally during the provider request. Finish reverse with one proposal. |
| `cancel` | Stop during review. No approval, no key, at least a second of quiet observation. |
| `focus` | Lose first responder after proposal. Even a scheduled approval must deliver zero keys. |
| `drift` | Change to row 4 during review. The receiver must retain that change without an assistant key. |

A slow response can miss the scheduled review. A very fast response can finish before the status question. Treat either as a missed test condition. Record the refusal or interruption and check the receiver before any new test. The scorer checks recorded events after the run. It is not an outbound network filter. Each successful movement needs the correct initial and final rows, one paired key and an AppKit callback at each transition, and confirmation before any further key. Times use system uptime. `verified_ms` includes the scheduled review delay.

## What was measured

Five earlier provider trials used one generated table crop per request. Four reviews each moved to the intended row, with 14 matched key pairs in total. Proposals appeared in 733–1,174 ms. Median approval to first selection was 90.9 ms and median time between keys was 99.8 ms. The review itself waits at least two seconds. Stop at the fifth review took 17.55 ms in the handler. No key reached the receiver. The five receipts totaled $0.001300172. These observations predate the [capture timing correction](../Docs/Design.md#when-the-callback-arrives-first).

The follow-up used the revised capture clock and fixed local proposals inside a separate test build. The four movement cases again reached the intended row with all 14 key pairs. Median time from approval to first change was 113.31 ms and median time between keys was 103.03 ms. Stop returned in 18.95 ms with no keys or selection changes for the next 3.45 s. Status sent during review was ignored. It did not exercise a question during inference. Diagnostics used a restricted generated window. Two native table styles were exercised. These results precede the additional owner and bounds checks immediately before input.

## Transfer to another app

Use a disposable table in an ordinary authorized app. Choose non-sensitive content and a control where moving the selection has no side effects. Keep all rows visible, focus one row and type `/arrows Select the row labeled Cedar` with a real visible destination. Approval is required after the proposal. Verify the app's actual selected row, change the layout, and repeat with an interrupted review. Test direct lists, tables and grids separately. Missing or nested Accessibility elements, occlusion, a changed window, stale captures and ambiguous routes can all cause a refusal. This procedure does not establish performance in a game or editor canvas.
