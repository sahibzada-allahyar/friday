# Timed views during typing

An independent AppKit window draws a circle moving at one revolution every three seconds. It starts at a random angle. At the beginning and end the positions are nearly identical. The two intermediate views distinguish clockwise from counterclockwise motion. A stationary control redraws at the same cadence. A separate text area receives a 326-character draft while this happens. The question, local progress requests and Stop all use the bar.

This checks the [timed observation](../Docs/TaskQuestions.md) and concurrency paths. A draw callback precedes physical screen scanout. This task cannot establish video understanding between samples. All requests in this benchmark are typed, including the spoken-style prefix.

## Reproduce

`python3 -B Tests/test-motion.py` checks the nine schedules and the movement scorer without opening a window. `python3 -B Benchmarks/motion_question.py right` prints the planned inputs.

For the desktop trial use an authorized test Mac with sufficient visible space for the window, no private content on screen and no other active test copy. Start with `private`, which disables cloud sharing. Other cases enable visual assistance. They may contact OpenRouter, send the generated question and up to four synthetic window crops, and incur charges. A stopped request can still be billed. Run only a case you have reviewed. Keep the outputs local. They include cropped proof images, task text and timing records. The runner checks the test bundle identity, a passive guard and a deliberately unavailable target before the fixture opens. Wait for 20 seconds of inactivity before starting and supervise throughout.

Run these commands from the repository root. Use a fresh working directory for each case.

```bash
set -e
umask 077
d="$(mktemp -d)"
case_name=private
./build.sh --testing "$d"
swiftc -O Benchmarks/MotionNotebook.swift -o "$d/Takeoff Notebook"
swiftc -O -parse-as-library Benchmarks/EditorGuard.swift -o "$d/EditorGuard"
swiftc -O Benchmarks/PressureProof.swift -o "$d/Proof"
python3 -B Benchmarks/motion_question.py "$case_name" > "$d/inputs.json"
variant="$(python3 -B - "$d" "$case_name" <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, "Benchmarks")
from _trial import check_editor
from motion_question import variant
d = Path(sys.argv[1])
check_editor(d / "Takeoff.app", d / "EditorGuard")
print(variant(sys.argv[2]))
PY
)"
TAKEOFF_MOTION_SUPERVISED=yes python3 -B Benchmarks/run.py "$d/inputs.json" "$d/evidence" \
  --app "$d/Takeoff.app" --fixture "$d/Takeoff Notebook" --operator "$d/EditorGuard" \
  --proof-right --text "$variant"
python3 -B Benchmarks/motion_question.py "$case_name" --score "$d/evidence" --proof "$d/Proof"
```

| Case | Required evidence |
| --- | --- |
| `right`, `left`, `still` | Four views with active typing in each interval. Correct movement from the receiver’s draw history. At least two readable correct answers after the receipt. Local progress during observation and again while awaiting the reply. Exact final text. |
| `stop`, `interrupt` | Typed Stop while sampling, then in a separate trial the Stop button during a pending request. No later dispatches, edits or stale answer. |
| `redirect` | The new instruction takes over mid-observation. The generated editor confirms a prefix of the draft followed by the new ending. |
| `document` | Change the represented document of the same field after edit 33. No further typing or pending request. |
| `private`, `nosequence` | With cloud sharing or sequence sharing off, the corresponding notice appears. No timed captures for the question or model requests. |

The scorer uses the three-second interval and scripted status times as coverage checks. An unusually fast reply may end before the status check or Stop. Report that timing as a missed test window. Keep failed traces when repeating a trial. The last OCR sample bounds visibility only at the measured instants. Visual review is still needed if OCR disagrees.

## Local evidence on December 16

The evaluation used a separate testing bundle with transport and credential access removed. A local detector measured red and blue centroids directly from the JPEGs delivered at the request boundary and waited 800 ms before answering. The detector is external to the checkout. Running the above protocol on the normal test build evaluates the configured model instead. No model judgment or inference speed is established by the local results.

Eight of nine first trials passed. In the stationary control the detector included blue pixels from the editing region. Rechecking eight independent proofs showed a 1.23° range with the original region and 0° when limited to the animation. Only the detector’s region changed. All three direction cases passed on repeat.

| Repeat | View times in ms | Scheduled question to request | Edits between views | Edits awaiting reply | First matching OCR proof after request |
| --- | --- | --- | --- | --- | --- |
| Clockwise | 0, 1017, 2005, 3026 | 3185 ms | 12, 11, 11 | 10 | 1080 ms |
| Counterclockwise | 0, 1025, 2013, 3033 | 3179 ms | 11, 11, 10 | 9 | 1084 ms |
| Still | 0, 1019, 2001, 3057 | 3201 ms | 11, 11, 11 | 10 | 1066 ms |

The repeats each delivered all 163 edits and four correct answer proofs. The moving cases finished within nine points of their starting positions on a circle of radius 112 points. Their intermediate samples were 117–125° apart. The largest gap between edits across repeats was 147.4 ms.

The sampling and in-flight Stops completed in 9.3 and 8.4 ms from handler entry. There were zero later dispatches or edits over 5.71 and 3.76 seconds. The redirect, document replacement and both sharing controls passed. External providers, physical microphone input, ordinary applications and downloaded release builds still need separate tests.

## Spoken steering while the window moves

The [overlap scorer](overlap.py) checks five schedules against the receiver, the app and cropped OCR proofs. Run `python3 -B Tests/test-overlap.py` to check the schedules and challenge the scorer without opening a window or playing audio. Its controlled inputs test the scorer itself. They do not demonstrate speech recognition or desktop actions.

To generate a synthetic cue file on a Mac with the Samantha voice and FFmpeg already installed, run the following in the repository root. Replace `query` with another case from the table for a different schedule. Use a new output directory each time.

```sh
d="$(mktemp -d)"
python3 -B Benchmarks/voice_cases.py "$d" --only-overlap query
```

This writes only local audio and timing files. The source defines the matching schedule in `overlap.spec`. It expects the above motion receiver, regular voice mode, the Deliberate pace and an active question path. Replay starts at 100 ms. The synthetic draft starts at 640 ms. Keep the timing and file hash with the trace.

| Case | During the edit | Strict check |
| --- | --- | --- |
| `query` | Ask by voice to keep working and observe a three-second movement. Type a status request. Say Stop after the reply. | Confirm direction by draw history and visible reply. Require simultaneous listening and typing, status before dispatch, edits between each view and edits while awaiting the answer. |
| `during` | Type the motion question. Ask for progress. Say Stop during observation. | No dispatch to the provider. |
| `inflight` | Type the motion question. Ask for progress by voice. Say Stop while the four-image request is pending. | Edits reach the receiver during the pending interval. No subsequent answer appears. |
| `single` | Request only the final image after one second. Ask for progress by voice. Say Stop. | Four local sample times, one image handed off, visible timestamped answer and no proof spanning Stop. This tests timing and disclosure. |
| `redirect` | Type the motion question, then dictate a replacement instruction before the observation ends. | Confirm the replacement suffix byte for byte and the original prefix. No request from the displaced question. |

On an authorized lab Mac, create evidence only with independently reviewed safeguards. A stock test build can send generated speech text and images externally and incur charges. Misrecognized speech can enter the planner. The local measurements used a separate test build with all transport and credentials removed, the same local image detector as above and additional guards restricting input to the two synthetic edits. That instrumentation is external to this checkout. These scripts do not run an app, authorize sharing or grant access.

To evaluate existing evidence with a self-compiled local OCR reader, set `trace` to the trial folder, `audio` to the original generated WAV and `proof` to the PressureProof executable. Use `python3 -B Benchmarks/overlap.py query --evidence "$trace" --audio "$audio" --proof "$proof"`. Keep all inputs local. The scorer compares the cue plan and hash, relies on the original absolute audio path and rejects operator interventions or errors. It cannot independently prove isolation or provider behavior.

### Measurements on December 16

The first application test used the capture timestamp fix. The second added a bounded keyboard hold for a possible interruption from the secondary speech recognizer. Both used the same generated cues and an AppKit window refreshed at 30 Hz. The local image detector delayed its response by 800 ms. Speech endpoints are the last audible 10 ms block above −40 dBFS in each generated cue, relative to the app's replay-start event. Times exclude microphone capture and external model latency.

| Case | Original strict result | With the additional keyboard hold |
| --- | --- | --- |
| Spoken question | Passed once. 50 edits during speech, 10, 12 and 11 between views, 10 during inference. | Passed once. 50 edits during speech, 11 in each interval, 10 during inference. Three matching OCR proofs. |
| Stop while sampling | A two-character edit posted 18.93 ms before handler entry arrived 17.25 ms after entry. | Both repeats passed. Neither made a request. |
| Stop while awaiting reply | One edit posted 18.32 ms before handler entry arrived 1.10 ms after entry. | Both repeats passed. Seven and eight edits reached the receiver during inference. |
| Final image only | One image. A proof straddled Stop, leaving the timing unresolved. | One image in both trials. One proof straddled Stop. The second run passed. |
| Spoken redirect | The next edit arrived 47.7 ms after acceptance. Capitalization and the final period differed. | The next edit arrived 42.2 ms after acceptance. The same mismatch remained. |

In both spoken-question runs the typed progress summary and correct counterclockwise reply were visible during typing. First OCR evidence came 1,177 and 1,163 ms after request dispatch. The receiver changed after Stop in two of four initial interruptions and zero of seven repeats. Neither build posted new input after handler entry. The repeats entered the handler 289.5–299.3 ms after the spoken word ended. Cancellation took 10.1–12.7 ms. Three or four edits arrived between the word ending and handler entry. The receiver stayed unchanged for at least 4.20 seconds afterward.

No key actually paused on the secondary-hold build in these trials. Timing variance can explain different results. A queued key can reach the receiver after Stop. The stricter zero-late-effect requirement remains open. Some spoken progress checks were processed between proof samples, so their visibility remains unconfirmed.

The OCR reader now keeps proofs in schedule order across the ten-second boundary. Rechecking 96 earlier labels from all 12 typed trials left the previous verdicts and timings unchanged.
