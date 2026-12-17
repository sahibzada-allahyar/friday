# Drawing previews

For a local transparent canvas, use `/draw blank` (1200 × 800) or `/draw blank 900x600`. Each side can be 32 to 4096 drawing units. Hold Shift and drag in the preview to add a continuous black or white path. Ink contrasts with the page background. Drag normally to reposition a path. A gesture that leaves the page, a click without travel, Stop or a new revision cancels pending ink. Each finished path is one editable mark for Undo, Redo and export. A crowded or very detailed drawing can reach the mark, point or byte limit. Use a shorter stroke if that happens.

Local sketching sends no data. A later cloud refinement sends the current drawing, including hand-drawn paths. This canvas belongs to FRIDAY. Use the export actions below to take the artwork into another editor.

To generate a drawing with a model, check your key and choose **Connect FRIDAY** in **Settings → OpenRouter**. The request goes to the same OpenRouter model as other cloud tasks. Use the typed command bar or regular voice mode.

| Goal | Typed | Spoken |
|---|---|---|
| Start a drawing | `/draw a cutaway of a greenhouse` | “Preview a drawing of a greenhouse in cross section.” |
| Revise it | `/refine label the parts and use a dark green outline` | “Refine this drawing, add labels and use a dark green outline.” |

A fresh drawing sends the description. A refinement also sends the current drawing’s shapes and labels. While a request is still running, another refinement interrupts it and carries the earlier request and corrections into a replacement turn. If a complete response fails local geometry or syntax checks, Takeoff can request one correction with the original request and a short validation hint. If that correction fails validation, the bar identifies the final problem without repeating any rejected content. A provider response cut short by its length limit is reported separately. FRIDAY rejects unexpected desktop actions and does not retry an interrupted stream. Each turn, including a correction, can incur a charge. The current session request and reported-cost limits apply. Vector preview requests exclude screen images and desktop action history. Screen awareness for other tasks retains its usual behavior.

To help interpret later references, refinements can also send up to four recent successful drawing instructions from that preview, at most 1,200 UTF-8 bytes. Current instructions get priority within the 20-instruction and 5,000-byte limits. Dragging, Undo and Redo update the geometry used for your next refinement. A new drawing starts without the old instructions. Closing the preview drops them. Both export formats omit the instruction history.

The preview has its own window. When a revision is ready, Takeoff replaces the artwork in place. A solid canvas color is optional. Transparent drawings appear on white in the preview and retain their transparency in SVG. A click alone leaves it unchanged.

Drag a shape, path or text in the preview to reposition it. An attached label moves its box or oval, and arrows between shapes follow their endpoints. An arrow stays straight when possible. If another box or oval blocks it, FRIDAY tries a short detour with up to two bends and recalculates it after each move or revision. Crowded diagrams can still have crossings. Arrows cannot be moved independently. A free text label moves on its own. Release outside the preview to cancel. If an edit would clip a mark or overlap linked shapes, the previous drawing stays in place. Editing pauses during generation and saving.

Dragging changes only the local drawing. A later refinement sends the updated drawing to the model. A refinement can replace specific marks by ID, remove named marks or add new ones. Omitted marks stay in their original order. Changing a mark type or attachment requires an explicit removal and a new ID. The same refinement can resize or recolor the canvas and update marks. Resizing keeps the original coordinates unless the edit explicitly changes them. If any part would clip, the entire change is rejected. A complete replacement scene is still accepted for canvas-only adjustments when every mark row is unchanged. Use `/draw` for a fresh design. These checks run again on a repair reply before anything reaches the preview.

* **Undo drawing edit** and **Redo drawing edit** step through the last 20 moves and refinements. Undo also restores the earlier instructions used for the next refinement. A new change after Undo discards later versions. A fresh drawing starts a new history. Canceling the Save dialog leaves it intact.
* Open **Export** and choose a copy action or **Save SVG…** or **Save Excalidraw…**. For a file, choose a location in the macOS Save dialog and confirm. Cancel returns to the same preview. Further steering is paused while you choose the destination.
* **Dismiss** closes the preview and drops its editable source. Stop cancels pending work and closes the preview. Start a new desktop task after saving any drawing you need to keep.

The SVG contains scalable shapes, paths and text. A shape followed immediately by its attached labels exports as a group. Labels separated from their owner by other marks stay in their original paint order. The SVG records the owner and connector endpoint IDs in `data-owner`, `data-from` and `data-to` attributes. A receiving app may discard these attributes, flatten groups or substitute fonts. After import, connectors are ordinary paths. The in-memory proposal retains anchors for boxes, ovals, arrows and labels during refinement. Preview and export share the same validated geometry. The preview shows a white page behind it. An SVG without an explicit background is transparent.

## Paste into an existing document

Use **Export → Copy Artwork** for a general graphics editor. FRIDAY offers one item with PDF, SVG and PNG representations. The receiving app chooses a format and can flatten the artwork. PNG uses the canvas dimensions, including transparency. A preview’s white surround, resize scale and controls stay out of the image.

Choose **Copy as Vector** to offer only PDF and SVG. This is useful if the editor otherwise picks the bitmap. Some apps cannot accept these formats. An app can still rasterize its input or convert text to outlines.

For an existing diagram, choose **Export → Copy for Excalidraw**, focus the destination canvas and press ⌘V. The [editor's clipboard format](https://github.com/excalidraw/excalidraw/blob/master/packages/excalidraw/clipboard.ts) carries the elements as JSON text. Pasting into a text field can expose the JSON. Labels and their shapes share group IDs and arrows refer to the new shape IDs. The selection omits page settings, source IDs and prompt history. When the drawing contains curves, the menu says **Copy for Excalidraw (curves as segments)**. Each curve becomes a series of editable straight segments. Use **Copy as Vector** for the original curves. Inserting again makes another copy. Editing the preview does not update an earlier paste.

Only choosing a copy action replaces the Mac clipboard. FRIDAY requests this Mac only, never reads the previous contents and sends no paste shortcut. Other local software, including clipboard managers, can retain the copied data. Stop, dismissal or a new revision cancels an unfinished copy. A completed copy remains available after the preview closes. Saving a file leaves the clipboard alone.

## Completion and interrupted replies

A drawing can arrive as one complete JSON array after `SAY`. When the provider signals a normal stop and the stream closes with its own completion marker, FRIDAY accepts that array for validation even if the model omitted its last line of text. Every drawing and edit must still pass the local geometry and syntax checks. A partial array, a missing transport marker, a length cutoff or any additional action fails this path. The selection and draft revision tools still require their explicit final line.

## Close shapes and long labels

An attached label uses the requested size as an upper bound. Multiple labels share the height of their shape in source order, with each centered in its own row. If necessary FRIDAY reduces the size down to six drawing units, checking the measured type, glyphs and editable text box against the row and the shape. The original wording stays intact. Free text keeps its specified size. A label that still cannot fit fails validation. Check the receiving editor for differences from local fonts.

For a short gap between linked shapes, FRIDAY tries the other sides of the shapes when the arrowhead cannot fit. It checks the canvas edge, line width and nearby shapes before accepting a route. When two clear detours are equally short, a free anchor takes priority so neighboring arrows can remain distinct. Moving an endpoint recomputes the connector. The editor gets an arrow with movable points and bindings to both endpoints. Some layouts have no clear route within the two-corner limit.

## Editable Excalidraw files (experimental)

Choose **Save Excalidraw…** for diagrams made of rectangles, ellipses, text, straight segments and arrows. Open the resulting `.excalidraw` file in your editor. Takeoff writes the [Excalidraw scene format](https://plus.excalidraw.com/docs/sdk/codebase/json-schema) locally. The JSON includes Excalidraw’s standard source URL as metadata. Saving sends nothing to that site. Check the labels before sharing the file.

The file contains individual [drawing elements](https://plus.excalidraw.com/docs/sdk/excalidraw/api/excalidraw-element-skeleton) in paint order, with fresh IDs. Each shape and its labels share a group. Arrows reference both endpoint shapes, which reference the arrows in return. A bent arrow exports as one arrow with editable intermediate points. The receiving editor controls how those points move after import. A solid page color becomes the editor background. A transparent page uses the editor default. Excalidraw has an infinite canvas. Choose SVG to retain exact page bounds, transparency or curves. For drawings with curves, **Save Excalidraw (curves as segments)…** approximates the curves locally using a tolerance of 0.25 drawing units. Each path stays one editable element. If a path collapses or the scene exceeds 16,384 line and arrow points, choose SVG instead. The original preview and later refinements retain their curves.

Run `./Tests/test-drawing.sh` to check local serialization after a move, text escaping, attachment references, invalid formats, cancellation and Stop. The offline suite also builds the real pull-down menu in a hidden window and checks the five actions, toolbar bounds and disabled state while updating. It reads the output back from a unique disposable macOS pasteboard. A logged-in session with the pasteboard service available is required.

A separate macOS command-line reader tested three runs of each transfer with original and revised synthetic drawings, including an opaque background, transparent artwork, curves and a larger 1920 × 1080 page. It checked the bytes of every format and decoded the native image or JSON. The reader selected a bitmap for all 12 general artwork copies and PDF for all 12 vector copies. The other 12 transfers decoded as text with editable element data. Median read and verification of the transferred bytes took 49.7 ms for artwork and 42.3 ms for vector data. These timings exclude preparing the drawing, editor insertion and display. The measured difference does not establish a speed advantage in another application.

Real editor import, paste and interactive Save behavior still need a supervised check. In a disposable scene with an existing object, paste once and verify the original object and background. Move a labeled shape, edit its text, reconnect an arrow, save a copy and reopen it. Inspect the order of overlapping marks and compare fonts, line weights and arrowheads with the preview. Editors can change their appearance.

## Checking edits before export

A page created with `/draw blank` may stay empty through a size or background revision. An initial generated drawing must contain a mark. FRIDAY also rejects a generated revision that removes the last mark from a populated drawing. Undo and Redo still let you return to an earlier blank page.

Six synthetic compact replies matched both the expected rows and SVG after a rename, color, removal, move, stroke and caption change. Separate offline checks rejected six complete replacements that removed, recolored or covered unrelated marks, including on repair. Ten equivalent coordinate rewrites preserved Redo. Eight cancellation checks covered both export formats, before opening and before completing a save, with and without existing files. These checks did not use a live model or import a file in another app.

Inspect the result before saving. Keeping rows intact does not guarantee visual contrast: changing a background to match a shape can hide it.

Renaming one label changed unrelated text pixels in 130 of 3,720 offscreen comparisons through the PDF preview. The preview now paints the validated vector marks directly, using the same transform as dragging. The repeat found no unrelated changes. A separate comparison went from 9/60 affected to 0/60, and 48/48 drag frames matched the corresponding committed drawing. `./Tests/test-drawing.sh` checks a rename at 1× and 2×.

This trades some repaint time for steady text. Median offscreen paint time for five labels rose from 0.176 to 0.184 ms at 1× and from 0.533 to 0.539 ms at 2×. For 60 labels it rose from 0.209 to 0.458 ms and from 0.424 to 0.681 ms respectively. These numbers exclude display refresh, event delivery, generation and export. Check the panel and the saved file separately on a real display.

The December 16 offline review moved nodes at six scales in 256 generated scenes. It checked 1,024 connector endpoints and 512 subsequent edits. All 768 stationary or invalid drops were rejected. A separate reviewer found that the hit margin of a thin line could take precedence over a painted shape at 600 of 3,300 sampled pixels. Checking actual hits first reduced this to zero. Two of nine accepted labels originally produced invalid SVG because a combining mark followed an XML delimiter. All nine round-tripped through an XML parser after correcting the escaping. The regression cases in `Tests/DrawingTests.swift` also exercise move history, branching after undo and preservation of the edited source for model refinement.

To avoid regenerating PDF and SVG for every pointer movement, drag frames use the validated geometry and a bounded bitmap. The immutable drawing is compiled again on release. In a separate 2× offscreen test, preparing and painting 80 marks across 32 updates per case took 1.42 ms at the 95th percentile for Latin text and 2.89 ms for repeated color glyphs. The original round trip through PDF took 2.68 ms and 94.30 ms respectively. These timings exclude mouse delivery, actual display refresh and the final drop. Drop, undo and redo still compile the full document and may take longer.

An in-process AppKit test passed 72 cases with simulated panel visibility and direct mouse callbacks, including resizing, invalid drops, dismissal and stale updates. A further 52 undo, redo and revision checks passed. The label in the original 352-point toolbar truncated. The 400-point toolbar passed 32 checks of placement, action and accessibility names. The test did not open a Save dialog or send external input. AppKit loaded ten edited SVGs in memory. Their rendered pixels differed from the PDF preview, particularly in text. Physical gestures, other editors, actual file dialogs and cross-app editing during speech still need live tests.

## Experimental drawing on the current surface

Choose a disposable local canvas, select a freehand drawing tool and keep that window focused. This action changes the open document. A Stop or a failed verification can leave partial marks. The verifier cannot tell which tool you selected, whether the document was saved, or whether an app syncs edits. Check the result before giving another instruction.

* For offline use, type `/stroke 200 300 700 800; 700 800 800 300` or say “Draw a line from 200, 300 to 700, 800 on this canvas.” Each line uses two endpoints. Mistyped numeric endpoints stop locally before any request for an image or model plan. Coordinates range from 0 to 1000 across the **whole focused window**, increasing rightward and downward from the top left.
* With DeepSeek enabled, a request such as “Sketch a triangle on this canvas” can send the description and one image of the focused window to OpenRouter. The image contains the screen area within that window’s bounds and may include overlapping content. Clear private content first. This route rejects every model action except a bounded proposal of straight strokes and its end marker. A normal desktop plan cannot use the stroke action.
* Check the destination and every proposed line before approving. A scale diagram shows the proposed paths in purple on a white drawing area inside the focused window. It previews placement only. The active tool determines ink and width. The full coordinate list remains scrollable beneath it. Each review applies once to one batch of 1–8 distinct lines on that surface. Stop to decline. A changed target, uncertain image or interrupted gesture ends the batch. Takeoff never retries a failed stroke automatically. An ordinary drag still requires a separate outcome check.

The window must start at the main display’s top left in Quartz coordinates, with its entire frame in the capture. Full screen on the main display can help. Offset windows are refused because public process-directed event coordinates can disagree with the receiving window’s local coordinates. Takeoff does not move the window or send a global click to compensate. Only a single visible, non-pressable Accessibility group or layout area is eligible. Strokes need at least 48 captured pixels of length and 12 points of lateral clearance. Irregular, broad, low-contrast or delayed marks can fail.

Two brief pauses check the growing line at different positions. An intermediate image can arrive while the receiving app is completing its redraw. A new image after release must show the completed mark and remain stable for 100 ms before another line can start. Idle capture updates can establish stability only. A visible change elsewhere on the protected drawing surface can stop the batch, including unrelated animations or status indicators. A 12-point corridor allows the delivered line. A perfectly synchronized animation could mimic the result. In an experimental simulation at 12–60 Hz and 0.5×–2× sampling, the detector rejected 90 of 2,700 intended marks and accepted 0 of 34,200 negative cases. This sample covered missing, transient, stale, displaced and independently animated responses. These results describe the detector on generated frames. Real applications, natural speech and model quality need separate testing.

### Visual verification under changing frame rates

The completion check now examines the sampled interior as well as the endpoints and overall coverage. If part of a line changes very little, it must already match the neighboring ink or blend toward that ink. This catches short breaks that could previously authorize another gesture. `./Tests/test-frame.sh` includes a gap during drawing, a break on release, a lightly tinted segment and an earlier stroke crossing. These tests use generated frames. Very thin strokes can still fail verification at low resolution.

In a later simulation the tracking check compared the color direction of the ink and recognized existing line crossings. On the same 2,700 intended trajectories, it accepted 2,655, up from 2,580 on the previous candidate. It rejected all 34,200 negative trials and a separate 8,100 clipped, shifted and stalled paths. The remaining 45 intended marks lacked a new image after release. Holding release closer to the last sample in simulation recovered these 45. It still missed 60 of 14,400 held-out cases with very thin marks at low resolution. A subsequent sampling experiment recovered those positives but accepted 115 clipped paths and was rejected. The live rates on the integrated build are unknown.

### Supervised stroke checks

Run `./Tests/test-stream.sh` and `./Tests/test-frame.sh` for offline checks. For the optional desktop trials, use a new isolated `--testing` build and follow the [custom-view benchmark prerequisites](../Benchmarks/Grid.md). Run each command separately while the desktop is idle. The testing app inserts a typed command into the actual bar and simulates Stop or approval on the disposable, offline receiver only. No macOS permission prompts are approved.

```sh
./Benchmarks/native-minute.sh --build-only
./Benchmarks/native-minute.sh --supervised-view draw-decline ./build-tests/Takeoff.app
./Benchmarks/native-minute.sh --supervised-view draw-pair ./build-tests/Takeoff.app
./Benchmarks/native-minute.sh --supervised-view draw-reverse ./build-tests/Takeoff.app
./Benchmarks/native-minute.sh --supervised-view draw-shift ./build-tests/Takeoff.app
```

A December 16 trial of an earlier candidate against `snapshot-049` opened one review 116 ms after typed acceptance. Takeoff verified two crossing strokes 781 and 1,494 ms after rechecking the surface following simulated approval. The independent receiver recorded one press, 18 drag callbacks and one release per stroke with 100% sampled coverage on both. Declining produced no input. A normal drag rendered a mark and remained unconfirmed. The offset receiver got no input. These observations are limited to the guarded test window.

A later isolated build used one generated blank canvas and one OpenRouter request. Review appeared after 1,425 ms. The receiver recorded both strokes with 40 callbacks and full sampled coverage. Takeoff verified the two lines 789 and 1,571 ms after rechecking the surface. Both historical trials omitted the approval event from retained measurements. The reported intervals exclude review time and the subsequent surface check. Time from approval to visible ink cannot be recovered. In the companion local desktop trials, 24 of 26 scenarios passed. Two failed a strict Stop check. A later audit of the scorer accepted 13 of 25 deliberately corrupted traces, including a missing approval event. Recheck the full sequence on a fresh receiver before treating the passing trials as release evidence. The revised scorer requires both the actual decision and the separate recheck, in order and in the accepted task. It rejected all 25 corrupted traces in the same challenge. Run `python3 -B Tests/test-custom-score.py` for four generated valid records and 30 tampering tests. One recorded a drag that was already queued when Stop was handled and arrived 0.75 ms later. Stop cannot withdraw events that are already in flight. Repeat the supervised tests after integrating changes to input or capture. These trials do not establish compatibility with other drawing tools.

### Checking the approval boundary

On December 16, an integrated test executable with SHA-256 starting `5113e0b0b7e7` used the new scale diagram. The host checked process and window identity, idle input and existing access. The test runner invoked Takeoff’s own approval or Stop handler only for a disposable offline pad. No person reviewed the diagram. A separate offscreen render checked the line orientation and scale.

The typed request reached the review handler after 87.03 ms. The test approval arrived 3,176.28 ms after acceptance. The surface recheck ended 80.53 ms after approval. **Measured from approval**, the first press arrived at 235.44 ms, the first line was verified at 908.38 ms and the second at 1,658.85 ms. All 40 receiver callbacks matched. The two lines each covered all 100 sampled intervals. A declined batch sent zero events. An offset window received nothing. One ordinary unreviewed drag reached the receiver but correctly stopped without claiming confirmation.

In a separate ordinary drag test, Stop handling took 10.34 ms. There was one balancing release, 8% of the requested line was visible and no further input arrived over 2.60 seconds. These results do not settle the earlier strict Stop failures during reviewed batches or verify live human approval.

### Interrupting reviewed lines

Five runs per mode on a separate test executable (SHA-256 prefix `b098d9216722`) passed the strict [receiver checks](../Benchmarks/Grid.md#supervised-custom-views). Each interrupted the first line in a two-line batch using the app’s test controls. The receiver saw partial ink, one matching release and no further movement or second press.

| Control | Release after interruption, median (range) | Additional evidence |
| --- | --- | --- |
| Stop | 3.82 ms (0.81–4.45 ms) | The handler completed in 9.98–13.87 ms. The shortest observation after Stop was 2.98 s. |
| Typed replacement | 0.92 ms (0.64–4.71 ms) | A new review was requested after 65.05–111.38 ms. The previous approval never carried over. Declining left the pad unchanged for at least another 1.68 s. |

The first clock starts at entry to Stop or at the task interruption recorded on typed submission. These intervals exclude recognition, physical input and display scanout. In each trial 35–67% of the first path remained on the pad. Stop leaves earlier ink in place. The two earlier failures still count. No controller can withdraw an event already sent to another process.

## Development

Run `./Tests/test-drawing.sh` from the repository root on macOS. The checks use synthetic scene data and temporary files. They exercise request separation, revision handling, preview rendering, drag geometry at four scales, connected labels and arrows, placement, rejection of malformed output, cancellation and single-use save approvals. They do not launch Takeoff or call OpenRouter.

For a supervised check, request a drawing with two labeled shapes and a connecting arrow. Drag a label and check its shape and arrow follow. Undo the move, redo it and verify the toolbar buttons update. Drag again and release outside to check cancellation. Refine the drawing, check that the moved position was retained, cancel the first Save dialog, then save into a disposable folder. Open the file in a trusted SVG viewer and compare the revised labels and positions. Check Dismiss, Stop, display changes and an interrupted refinement. Check that clicking inside the drawing leaves a harmless test app underneath unchanged. These steps require a live app and user interaction.

## Reproducing the model checks

The optional [drawing probe](../Benchmarks/Drawings/Trial.swift) exercises the app’s request, refinement, correction, parsing and preview code without launching the desktop client. It checks raster content, geometry and SVG markup against [16 synthetic requests](../Benchmarks/Drawings/Cases.swift). It never uses screenshots, recorded audio or a live document. The two edits use the immediately preceding drawing or a built-in synthetic starting state if the earlier scene could not be rendered.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -parse-as-library Sources/{Core,Router,Vector,VectorRender,Drawing}.swift \
  Benchmarks/Drawings/*.swift -o "$scratch/drawing-probe"
"$scratch/drawing-probe"
```

The default invocation tests the scoring rules offline. Use `"$scratch/drawing-probe" --run-paid` only if you want to send the synthetic requests to OpenRouter using your configured key. It stops at 32 model turns or when reported charges and estimates for interrupted turns reach $0.65 before the next request. That local check cannot guarantee provider billing. It prints aggregate scores without model replies. A nonzero result includes unmet geometry criteria.

On December 16, one comparison of two formats used the same 16 requests. The earlier format required counting a variable-length list of coordinates. It rendered 14/16 and met 13/16 strict checks. The revised path format identifies each line or curve separately. All 16 rendered and 14 met the strict checks. The request for a three-stage diagram was ambiguous about arrow count. The strict two-connector rule failed. A separate icon failed the shape and curve checks. Both remain failures in this comparison. That run used 17 requests including one correction, reported $0.002034 total, and took 941 ms median and 2,830 ms p95 from request to validated raster check. Provider behavior and costs can vary.

A separate group of four background requests all failed the earlier margin checks, including the single correction attempt for each. A full-size rectangle with any visible outline extends past the canvas. The format now supports an optional background color on the size row and borderless shapes with a fill. All four prompts then produced renderable scenes on the first attempt, with four explicit canvas colors and $0.001895 in total reported charges rounded up. The same clipping checks still apply to visible strokes. Offline tests compare preview pixels and exported SVG for a borderless rectangle and path touching the edges.

The runner still rendered all 16 proposals after adding fractional positions and scaling. It needed no repair and passed 14 strict checks. The two failures were an incorrect element count and a multi-part illustration with missing or misclassified features. Median time was 616 ms, p95 1,901 ms, with $0.007877 in reported charges rounded up. The sample is too small to infer an improvement in provider latency.

## Revisions while a request is active

An isolated test build of `snapshot-049` allowed only text-only drawing requests. An independent process checked the panel, artwork and a disposable receiver. An instruction added during generation replaced the initial request. The revised two-color image and baseline appeared in the same window. Takeoff committed the image 1,102 ms after steering, then a recolor 491 ms after the next command. Both visible circles matched. Save and Dismiss had separate Accessibility bounds. The receiver saw no input. A second trial stopped a pending edit in 18 ms with no preview reappearing over the next seven seconds. The run used synthetic commands. It did not exercise the microphone or a physical Save click.

The second image passed the palette check but failed the square check. A full-image test exposed two distinct problems. Measuring only half the canvas can crop shifted swatches. Also, two of twelve requests for squares produced unequal dimensions. The original trial did not retain exact dimensions, so that particular failure cannot be attributed to either cause. A second 14-pair test found no advantage to adding separate shape verbs.

The renderer now fits a small page to the available space using the same scale on both axes. Positions can use up to three decimal places to align even and odd dimensions. The offline tests exercise five aspect ratios, a mixed-size centerline, malformed coordinates and bounds. These changes cannot guarantee correct model geometry. Editing a live third-party canvas, physical export and round-trip import into a design app remain separate checks.

### Keeping edits with one open preview

A live synthetic test sent two text-only edits through the drawing method. The first completed while the transcriber was still listening. Once it completed, the second request included the latest scene but lost an earlier instruction about a specific swatch. An exact palette check failed. The first run did not capture the new color, so it cannot establish whether the shade was an acceptable alternative.

The preview now keeps a short history of successful drawing instructions. The most recent request and the current geometry always take precedence. Run `./Tests/test-drawing.sh` for fresh drawings, pending edits, manual moves, repair, cancellation and the history size limits.

A separate in-memory test dismissed a preview while a completed reply was waiting to install a new drawing. The old preview reappeared 32 times in 32 attempts. Dismissal now cancels a pending generation even if a layout change caused the dismissal. A repeated test passed 1,200 interleavings, including 100 such dismissals with zero reappearances. To repeat the live check, start a refinement and make the visible area too small to hold the preview before delivery. A late response must not reopen it. Actual display changes still need a supervised test.

### Testing spoken follow-ups during an edit

In the second component trial on December 16 a visible preview received the same two text-only synthetic instructions through OpenRouter. The first response completed in 1,413 ms. Its request overlapped 1,135 ms of paced file speech, with two partial transcripts. The second edit repainted 702 ms after the final transcript. Both target swatches matched exactly. The respective masks contained 8,323 and 6,445 changed pixels. Zero pixels outside the shapes changed. The two receipts totaled $0.001030344. The first run failed before recording its charges.

Eight further drag paints took 0.62–0.83 ms each. The final drop took 1.60 ms, Undo 2.19 ms, Redo 1.68 ms and close 2.23 ms. These are AppKit draw callbacks for synthetic view events. They exclude physical input and display scanout. The live first edit finished before the final spoken correction. In a separate trial with a delayed simulated provider, a final transcript canceled outstanding work in 0.17 ms. The new paint took 425 ms including a forced 420 ms wait.

To repeat, give a preview with two labeled shapes an explicit style preference. Start a typed change to one shape while replaying a refinement about the other. Check the actual rendered colors, geometry, attached labels and connector. Check fresh drawings and canceled changes for leaked instructions. Vary which request finishes first. In a full app test also check `/status` during generation. A screen question during a drawing stays local and explains the text-only scope. A separate check of the spoken command parser recognized all 90 combinations of nine supported prefixes and ten punctuation variants, and intercepted none of 17 unrelated requests. This measures routing after transcription.
