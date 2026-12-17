# Observable Skydive behavior

These are **reference observations**, separate from Takeoff test results. The most useful reference is the [OpenAI presentation](https://www.youtube.com/watch?v=suIHOhNhgao&t=133s). It keeps the shared desktop and a live presenter inset together for several sustained sequences. The [product film](https://www.youtube.com/watch?v=PTuBIC_1tmc) repeatedly cuts away from the screen. Treat it as an illustration of workflows. The [official timing clips](OfficialMeasurements.md) provide a separate typed-guidance and target-acquisition comparison.

The [interaction matrix](Interaction.md) pairs observations from all nine videos with new tasks that test whether the capability transfers.

## Speech and response

The launch recording used for analysis has 854 × 480 video at 29.97 frames/s and English AAC audio. The same video paired with English Opus places the same sounds about 0.10 seconds earlier. Both are public encodings. Changes smaller than this are weak evidence for a speed difference. The speaker's microphone, production mix, screen-share pipeline and original timestamps are unavailable.

| Observable endpoint | Launch video time in seconds | Relative to end of utterance, AAC | Relative to end of utterance, Opus |
|---|---:|---:|---:|
| First visible dot of an on-screen answer | 134.80 | +0.31 s | +0.41 s |
| Red ink first clearly visible after recolor request | 138.84 | +1.08 s | +1.18 s |
| Answer expands substantially | 142.78 | +1.96 s | +2.06 s |
| Answer completely cleared | 146.25 | +0.67 s | +0.77 s |
| Game window starts disappearing | 192.53 | +0.42 s | +0.52 s |
| Browser appears during mail request | 208.88 | −2.19 s | −2.09 s |
| Blue Send button appears in new draft | 210.88 | −0.18 s | −0.08 s |
| Send review prompt appears | 279.11 | +0.52 s | +0.62 s |
| Draft disappears after spoken confirmation | 281.88 | +0.83 s | +0.93 s |
| Listening badge starts fading back to typed mode | 659.03 | −0.63 s | −0.53 s |

The two mail milestones occur **while the person is describing the task**. The first one is the clearest evidence of early execution. The [send review](https://www.youtube.com/watch?v=suIHOhNhgao&t=277s) remains visible for roughly 1.70 seconds. A follow-up confirmation overlaps that interval. The recording cannot identify whether a keyboard press, elapsed time or voice triggered the commit. It cannot establish a default review timeout. The [voice disconnection](https://www.youtube.com/watch?v=suIHOhNhgao&t=656s) begins after the request to hang up but before the additional words finish. The microphone state in the operating system and the last injected event are invisible. A stop test must measure both.

### Spoken direction changes and autonomy

At [02:44–02:54](https://www.youtube.com/watch?v=suIHOhNhgao&t=164s), eleven spoken directions lead to ten visible board changes in the expected order. The fifth instruction requests a left shift from a position with no legal left slide. No visible movement follows. An attempted key press cannot be identified there. The final direction follows an abandoned syllable.

| Metric for the ten visible movements | AAC | Opus |
|---|---:|---:|
| Median end of direction to motion | 143 ms | 238 ms |
| Mean | 148 ms | 246 ms |
| Observed min–max | −51 to 375 ms | 49 to 475 ms |
| Median across −35 to −45 dBFS endpoint thresholds | 132–158 ms | 232–253 ms |

These single-run observations support a rough target of **a few tenths of a second** from the end of a short direction to motion, with all applicable directions executed in order. They cannot isolate the model's latency. The one small negative measurement reverses with the alternate audio track. Use recorded microphone audio and actual app outcomes on a common clock for Takeoff. A timer starting at transcription or an event-posting call misses part of the experience.

The [next request](https://www.youtube.com/watch?v=suIHOhNhgao&t=175s) hands over the game. As play continues, the presenters ask several times for increased speed. Stable board readings give the following rates under standard 2048 rules.

| Video interval | Score change | Inferred valid moves | Moves/s |
|---|---:|---:|---:|
| 02:57.70–03:04.50 | 32 → 188 | 18 | 2.65 |
| 03:04.50–03:12.45 | 188 → 728 | 57 | 7.17 |
| Combined 14.75 s | 32 → 728 | 75 | 5.08 |

This estimate counts successful state changes, excluding invalid keys. A tile of value *v* built from 2s contributes *v* × (log₂ *v* − 1) cumulative points. Each 4 spawned directly removes four points from that hypothetical score. Thus the number of 4s spawned equals (sum of those contributions − displayed score) / 4. Total spawns equal half the sum of visible tile values minus the number of spawned 4s. The three checkpoint totals are 12, 30 and 87. Their differences count valid moves if one 2 or 4 appears on every valid move, with no undo or reset. The measured window includes the request to close the game. Neither the number of model calls nor the use of batches can be read from the video. The late burst alone cannot characterize a general visual-control loop.

## Workflow tests from the videos

These cases extend test B11 in the [acceptance matrix](Acceptance.md). The middle column records a visible event, a presenter's request or a report. The last column proposes a measurable replay. Each replay still needs separate Takeoff evidence. Use disposable data, local previews, fake send targets and prearranged test windows for potentially consequential steps.

| Source and time | Observation | Test and success condition |
|---|---|---|
| [OpenAI film, 00:06–00:34](https://www.youtube.com/watch?v=PTuBIC_1tmc&t=6s) | Calendar, camera view of a handwritten recipe, list and music requests in one stream. | Move only the named test event by one day, transcribe every ingredient from a displayed test image into a checklist, open a preview and play a local track. No purchase. |
| [Film, 00:45–01:32](https://www.youtube.com/watch?v=PTuBIC_1tmc&t=45s) | Email link, map, elevation annotations, chart attachment, finger-snap instruction. | Open the supplied link and annotate specified points on the correct chart. Verify attachment dimensions and draft wording. A snap can advance a local counter only after it has been bound to that action. |
| [Film, 01:32–02:08](https://www.youtube.com/watch?v=PTuBIC_1tmc&t=92s) | Rapid revisions to code, preview, four objects, brief screen recording and draft attachment. | Show a running preview changing from one to four cells, attach a playable three-second capture of just the intended window and retain prior color constraints. |
| [Launch, 02:13–02:26](https://www.youtube.com/watch?v=suIHOhNhgao&t=133s) | A small answer appears, turns red, grows and disappears. | Match the cue order with one persistent answer. Verify the text survives restyling and all graphics clear. Measure the four milestones above. |
| [Launch, 02:44–03:13](https://www.youtube.com/watch?v=suIHOhNhgao&t=164s) | Voice directions give way to autonomous operation, speed changes and a window-close request. | Record legal moves and elapsed time on a comparable board. Require correct directions and preserved progress through redirection. Distinguish manually guided, initial autonomous and accelerated rates. |
| [Launch, 03:27–04:43](https://www.youtube.com/watch?v=suIHOhNhgao&t=207s) | Mail opens mid-request. A recipient, body, poem and formatting evolve. The overlay explains a subject-line limitation. A review appears at Send. | Verify draft contents, correct recipient, distinct paragraph styles, punctuation correction and a truthful explanation for unsupported formatting. Require a visible review and cancel test before local submission. |
| [Launch, 04:44–06:22](https://www.youtube.com/watch?v=suIHOhNhgao&t=284s) | A diagram grows in Excalidraw from a conversation. The speaker changes and later tells it to stop drawing. Parts of this scene cut to a presenter. | In an editable drawing canvas, require three named boxes and the specified links while narration continues. Include an unrelated aside. Stop further drawing and close only the requested window. |
| [Launch, 06:23–07:09](https://www.youtube.com/watch?v=suIHOhNhgao&t=383s) | A video is opened and scrubbed. Presenter corrects the desired scene and asks to pause. | Use a local test reel with two similar scenes. Pause in the second, inside a predefined one-second interval, with no seek after acceptance. |
| [Launch, 07:19–07:49](https://www.youtube.com/watch?v=suIHOhNhgao&t=439s) | Two people appear in Photo Booth. Labels, score changes and a drawn gesture are visible. | Use a consented two-person test video. Correctly label each side and update a score on the intended gesture. Trigger one offline counter only on the specified winner. |
| [Launch, 08:11–10:59](https://www.youtube.com/watch?v=suIHOhNhgao&t=491s) | Illustrator gains a clock. A suggested redesign and checklist appear beside it. The clock changes as the list is checked. A hand advances over time. | Inspect editable objects and separate overlay layers. Match current time, then measure one hand update per second for ten seconds, stop updates and exit voice mode on request. |
| [Launch, 13:01–14:10](https://www.youtube.com/watch?v=suIHOhNhgao&t=781s) | A separately produced Premiere demonstration includes a cut, zoom, color and audio adjustments, reversal, export and playback. | Verify cut time, new sequence, saturation 130, reverted exposure, two-unit audio increase and a playable export using a test project. Treat elapsed production-video time as edited. |
| [Productive Dude, 01:25–02:32](https://www.youtube.com/watch?v=UzjtndHScKc&t=85s) | Setup and a parachute drawing with labels on a blank browser page. | Require correct permission handoff, legible text, pointers and a multi-stroke drawing. Clear it without editing the page. |
| [Productive Dude, 04:04–04:36](https://www.youtube.com/watch?v=UzjtndHScKc&t=244s) | An account mismatch is called out. A visible note hands password submission to the user. | In a dummy sign-in view, stop before submitting, show why, and resume only after user handoff. Never read real credentials. |
| [Productive Dude, 07:23–10:48](https://www.youtube.com/watch?v=UzjtndHScKc&t=443s) | Creator requests help in another editor, looks for spoken replies and later tries clap-driven posting. | Distinguish a request to stop a recording from a session stop. Verify silent on-screen replies. Test one benign counter increment per intended clap with a subsequent veto, without posting. |
| [Rob Shocks, 03:18 and 05:20](https://www.youtube.com/watch?v=ku-poG2uOuQ&t=198s) | Help Center instructions and the official click grid are shown. | Test pointer takeover separately from task cancellation. Use the original grid totals once. |
| [Varun Mayya, 00:41–01:57](https://www.youtube.com/watch?v=nZ7w6HxRoNU&t=41s) | Presenter corrects the display. Four tiled views and a traffic summary appear. A human-check step is handed back. | Place four named test windows in their respective quadrants on the specified display. Read two values correctly and leave a human-check prompt to its user. |
| [Varun, 07:09–11:45](https://www.youtube.com/watch?v=nZ7w6HxRoNU&t=429s) | Photoshop poster work includes font browsing, reversing scroll and mixed-language requests. | Verify a test image, title, font change, reverse scroll, layer order and a spoken correction across English and Kannada. |
| [Varun, 14:48–16:44](https://www.youtube.com/watch?v=nZ7w6HxRoNU&t=888s) | The presenter asks to recover audio, play and pause, then shows speed and preference controls. | Undo only the last test edit, play and pause with the restored audio track, then locate distinct model and pointer settings. |
| [Developers Digest, 00:14, 01:42, 03:44 and 04:52](https://www.youtube.com/watch?v=Skj8yOAGEPI&t=14s) | Reuses the official guidance, grid, game and mail clips. | Count the primary source once. These extracts are not independent benchmark runs. |
| [Max Blade, 02:50–07:32](https://www.youtube.com/watch?v=xPQhHj4Gprw&t=170s) | The presenter tests game control, switches apps, reports play paused in another app, and contrasts continued motion with an eventual stop. | On a harmless local movement surface, hold a direction through a steering correction and a negated stop, then release all keys on explicit stop. Test focus change without leaking keys to another window. |
| [Theo, 03:40–05:54](https://www.youtube.com/watch?v=UJMrCTgJi0I&t=220s) | The presenter requests a tab, flags an unwanted view, asks to move a board item, redirects to drawing and asks how to mute while work continues. | Keep test windows in scope, move exactly one card, switch safely to a drawing task and mute. Verify ongoing work with no incorporation of speech during mute. |
| [Theo, 06:13–08:26 and 18:48–19:13](https://www.youtube.com/watch?v=UJMrCTgJi0I&t=373s) | Reports a failed race, questions about changing speed mid-task and an unintended window during streaming. | Include retries, observable control feedback and a wrong-window interruption. Do not count a failed attempt as a completed task. |
| [Theo, 21:21–21:58](https://www.youtube.com/watch?v=UJMrCTgJi0I&t=1281s) | Presenter contests a move, requests a stop and asks for an explanation. | Freeze inputs, explain the visible last move accurately and await explicit resumption. |

The gesture examples are demonstrations and requests. The evidence does not establish dependable acoustic classification, autonomous authorization, simultaneous input into multiple apps, or a guarantee of spoken output. In particular, matching an edited product film cannot establish performance parity.

## Reproducing the launch measurements

From the source directory, with Python 3, NumPy, ffmpeg and ffprobe installed, run the following commands. Choose an unused proof directory. Review the extracted source frames before using the numerical results. Supply your own permitted research copy. The repository excludes video and derived recordings.

```sh
python3 Benchmarks/reference_launch.py ../Videos/*suIHOhNhgao*.mp4 \
  --proof /tmp/takeoff-launch-frames > /tmp/takeoff-launch.json
```

The [analysis script](../Benchmarks/reference_launch.py) decodes original presentation timestamps and scales visual regions to a fixed 854 × 480 coordinate system. It marks movement where over 300 board pixels change by more than 25 RGB levels, grouping animation frames within 240 ms. Hand-selected word windows were checked against sound. The last 10 ms bin at or above −40 dBFS estimates each endpoint. The local AAC measurements include per-event timestamps, signal sensitivity, file digest, board readings and derived rates. The second Opus measurement checks audio alignment. To reproduce that comparison, run the same command on your own authorized Opus encoding and choose separate output files.

The timing analysis uses a single published presentation. The screen and audio can have a constant offset even within one file. Frame sampling adds about 33 ms, and RMS bins add 10 ms. These are sampling intervals, not confidence bounds. Caption timing alone is inadequate for these measurements. Creator videos were indexed with original English captions and selected frames, including edited sections and commentary. Use the timecodes as navigation aids. Claims about unseen implementation details require independent evidence.
