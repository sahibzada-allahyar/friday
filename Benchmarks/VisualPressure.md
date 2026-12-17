# Concurrent visual observations

Run one synthetic comparison between a primary visual task and an independent temporal question. An AppKit dashboard changes two quantities on different schedules while redrawing a chart about 60 times a second. The main task must report the final left value, and a concurrent question must report the second changed right value. The stop case interrupts both before a model call.

Use the existing isolated testing bundle on an idle, supervised Mac with prior control and screen access. The test requires enough space on the main display to show the 820 × 622 pt fixture and the answer above it. Use synthetic data only. The explicit live option permits sending the generated test window to the configured OpenRouter model. A complete comparison normally sends one current image and four chronological images, with a separate local stop before teardown. The portable script checks the recorded image counts after the run. It does not enforce provider spending limits.

From the checkout root choose a fresh private evidence directory. Replace `tight` by `stagger`, `overlap` or `stop` to change the timing. Use the same case when rescoring.

```sh
dest="$(mktemp -d)/trial"
python3 -B Benchmarks/visual_pressure.py tight "$dest" --supervised-share-synthetic
python3 -B Benchmarks/visual_pressure.py tight "$dest"
```

The second command replays evidence offline using local Vision OCR. No app or network is needed. Keep all JSONL logs and PNG samples private. The portable script requires the existing `Benchmarks/run.py` and its `--proof-right` option. It compiles only its own receiver for the live run. Keep the test session visible and end the trial on an unexpected prompt, focus change or unrelated window. The receiver rejects interaction and stops on activity or loss of the verified foreground window.

A pass requires independent evidence of all displayed values, one accepted primary task, the expected change counts, matching primary SAY output, and a timestamped secondary answer in the scoped proof samples. A missing proof fails the trial. Review incomplete OCR manually and preserve the original failure. For the stop case expect both tasks to have seen two changes, then no further changes, actions or model requests. Check cancellation and detection separately. The first clock is time since the primary command was accepted, and the second is delay from each quantity’s final update. The primary time is the first provider preview. The side time is the first proof sample containing a complete answer. A zero frozen interval indicates frame numbers advanced between samples, which cannot rule out shorter stalls. A shared log of changes gives ordinals without a lane identifier, so the scorer pairs timestamps within each ordinal chronologically.

The original validation also used a private external process and window supervisor, per-build fingerprints and model budgets. The portable replay reuses the repository test runner and checks recorded outcomes. Its shorter guard set does not reproduce the private supervisor.

## December 16 comparison

Two independently built test apps ran the four schedules. The dashboard updated continuously. The earlier app (`a708815e`, executable SHA-256 prefix) showed 596–601 ms without a new sampled frame while 36 chart draws arrived. It answered all three primary questions. The concurrent question never reached the provider. With [bounded capture storage](../Docs/Design.md#concurrent-frame-storage), the test app (`39a258ce`) delivered 29.3–29.4 sampled frames/s, both answers were correct in all three schedules and the Stop case passed. Each usable run showed all nine distinct readings. Two initial runs had a fixture drawing fault and a further attempt failed startup identity checks. They are excluded from the eight scored trials.

| Schedule | Main dispatch | Concurrent dispatch | Main preview | First sampled concurrent answer |
| --- | ---: | ---: | ---: | ---: |
| Staggered | 116 ms | 132 ms | 988 ms | 2,207 ms |
| Tight | 145 ms | 138 ms | 730 ms | 1,019 ms |
| Overlap | 127 ms | 151 ms | 1,537 ms | 2,067 ms |

Times start at each counter’s last update. Previews measure a logged text event. Samples measure a visible complete answer and can lag its first appearance. Change detection took a median 90 ms across 21 updates. In the overlap case, the later request started 965 ms before the first usage event. This proves client-side overlap only. Each successful pair used five generated images. Nine requests across both builds sent 18 generated images and reported $0.002963538.

Cancellation took 16.7 ms before and 18.1 ms after the storage change, measured from the Stop handler. No further action, request or change count occurred for 3.66 seconds. The original app saw one of the four pre-Stop changes. The revised app saw all four. This check uses typed commands and no controlled application input. It does not establish microphone or desktop action latency.
