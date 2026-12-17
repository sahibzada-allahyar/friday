# Revising a draft while it is being written

If you asked Takeoff to write text in an **empty, non-sensitive text area**, you can change that draft before it finishes or after it arrives. Put the original document in front, leave the insertion point at the end and submit a separate instruction in the bar. For instance, try `/revise Combine the middle paragraphs and keep the last sentence intact.` You can also say “Revise this draft, make it more concise.”

A second direct correction can replace a pending correction. Takeoff checks the text and selection already in the editor, even when the previous edit selected a range but has yet to type its first character. A new request needs fresh approval. Stop, manual takeover, a sharing change or an unrelated action abandons an unfinished draft. A pending provider request may already have incurred a charge.

Use one disposable document at a time. A window that reports document identity as unsupported cannot resume a draft. A document-aware window with no value yet, such as an untitled document, is still eligible. Two untitled documents can be indistinguishable if the app reuses the same window and field. Switching tabs or moving the caret during delivery can still put input in the wrong place.

## What you approve

1. The new instruction interrupts the old write. Takeoff checks the foreground document, field, selection and delivered text. It will refuse if it cannot verify them.
2. Read the sharing prompt. **Allow once** sends your change request and the complete text Takeoff planned to type, including any remaining text you have not seen in the editor. DeepSeek through OpenRouter receives text only. Each request can incur a charge. Stop before approval prevents that request. After approval, cancellation cannot recall bytes already sent.
3. Review the current text and proposed replacement. Scroll to check the entire draft. A second **Allow once** replaces the changed portion. Stop leaves edits already delivered in place. Check the result before continuing.
4. If the field changed, the caret moved, the provider returned an invalid reply or verification failed, inspect the editor. Takeoff does not retry a write automatically.

This requires DeepSeek enabled and a configured key. Both review controls have a two-second delay before approval becomes available. A separate `/status` can report progress. A screen question during this text-only task shares no image. The optional test log can include the original instructions. Keep test logs private.

The tool accepts a maximum of 5,000 UTF-8 bytes each for the intended draft and instruction. The provider also has an output limit. Edits with unsupported controls, ambiguous scope or sensitive data can be refused. Automated screening can miss secrets. Use only text you are comfortable sharing. The text reply has no authority to click, submit, open apps or invoke any other tool.

For basic bullet and numbering changes to an explicitly dictated list, the existing local list operation still works. For an offline session leave DeepSeek disabled. Recognition of natural wording is imperfect. An unrelated instruction can enter the general visual planner when that service is enabled.

Takeoff selects one continuous changed range. It leaves the common beginning and ending in place, so fixing a word near the start usually does not retype the rest of a long document. For a deletion it includes one neighboring character to type over the selection. If an intermediate insertion could join the unchanged ending into a single Unicode character, it retypes the ending too. A second correction must match the actual insertion point and the complete delivered text, including the retained ending. After a verified edit, the caret returns to the end.

## How to test

Run `./Tests/test-core.sh` and `./Tests/test-stream.sh` first. The [proposal benchmark](../Benchmarks/RevisionBench.swift) checks generated examples without a desktop window. By default it checks the local parser with expected replies. To test real proposals with the configured model, add `--run-paid` only to the last command. It can send seven generated text requests. It stops on a missing receipt or before the next request after $0.25 in reported charges. This cannot impose a provider-side cap.

```sh
scratch="$(mktemp -d)"
swiftc -swift-version 5 -parse-as-library Sources/Core.swift Sources/Revision.swift \
  Sources/Router.swift Benchmarks/RevisionBench.swift -o "$scratch/revisions"
"$scratch/revisions"
```

For a supervised desktop check use a disposable editor with visible plain text. Confirm that it is empty and that screen and input access belong to the copy being tested. Try the following, with a fresh draft for each negative case.

- Start with `Type Field notes` followed by several lines. Interrupt a long write with `/revise Sort the lines below the heading alphabetically.` Repeat on a completed draft. Verify the entire result, including untyped lines, and that no content was submitted.
- Move the caret or change the content first. Try a different document inside the same window. Require a refusal, no sharing and no replacement.
- Stop during the sharing review, during generation and during the replacement review. Observe for at least five seconds after each stop. The first case must make no request. All three must leave the preceding text intact.
- Try a request for local-only processing and a request without a prior draft. Confirm neither is sent. Verify ordinary typing in a separate native editor and a browser after the refusal.

## Evidence on December 16

Seven generated model requests covered rearrangement, renumbering, non-Latin text, deduplication, prose, an instruction embedded in the data and a request outside scope. All seven matched. Request-to-result times ranged from 451 to 1,203 ms and receipts totaled $0.0010008.

An independent reviewer changed field contents, selection, label, document and subrole at successive steps in a simulated editor. Initial checks passed 161/205. Preserving the original editor and exact delivered prefix raised this to 201/205. Verifying the receipt in that editor after the final edit reached 205/205.

Ten separate app trials used a generated AppKit editor, restricted outbound text and timed test approvals. All ten passed. Three live-model replacements matched exactly, including a correction after 17 earlier edits and an overlapping status request. Five requests contained no images. Four receipts totaled $0.0005928. The cost of one canceled request is unknown. Four responses reached review in 416 to 1,574 ms. First edits after the second approval took 12 to 20 ms. From acceptance to last edit the completed changes took 7.39 to 8.54 seconds including both scheduled reviews. Stop took 9.5 to 18.7 ms in the three phases, with no later keys. A protected case refused initial input, so it did not test disclosure of an already-entered secret.

The app trials preceded the whitespace and punctuation routing fix. The updated parser intercepted 164/164 synthetic malformed or local-only variants. A separate build including the parser change and a rapid-speech candidate passed [eight AppKit cases, five WebKit field cases and six mid-write checks](../Benchmarks/README.md). First native edits took 93 to 106 ms. Each of four mid-write changes to the document, available metadata, selection or content stopped further input within 25 ms of the change. These were local editor regressions, separate from the model trials.

The initial `./Tests/test-workspace.sh` run applied 372 changes across all three paces to an unattached `NSTextView`. It counted 934 verified insertions instead of the 6,781 chunks required by the old prefix-only algorithm on the same text. This is a count, not a latency measurement. Another test using simulated focus and delivery caught selection changes during metadata reads. After rechecking, 45/45 injected caret, label and subrole changes stopped before the affected selection or chunk and three unchanged controls completed. These reads are not atomic with input delivery.

### Consecutive corrections

Run `./Tests/test-workspace.sh` on macOS. The expanded suite checks 20 consecutive corrections and five ways to abandon a partial draft before dispatch. It uses a test session with an inert target. The native editor checks cover 399 pre-insertion selections and 1,429 subsequent chunks. A separate matrix applies 9,216 edits across three speeds and verifies text and selection after all 41,188 insertions. On the previous algorithm, 55 edits failed when the retained ending changed the grouping of the inserted characters. Counting characters alone missed that change.

Reversing a numbering request before the first replacement key could leave 11 characters selected. The next manual key deleted those characters. Takeoff now collapses its own selection at the end only when the draft and selection still match. The workspace test reverses to bullets and checks that a manual `X` appends without retyping the list.

For a supervised retest, type a multi-line list in a disposable empty document. Request a change while typing, then send a different correction during each review and while the provider is responding. Verify that the latest correction gets a new disclosure, that only its approved replacement arrives, and that unchanged text retains its formatting. Repeat with the same app showing another document, a changed selection and a Stop in each phase. No later disclosure, request or edit should cross a target change or Stop. A provider can still finish an earlier request.

### Checking the receiving window

A previously focused window can still return the expected text after another window takes focus. The final check compares two batches of value, selection, role, subrole, title and description around a fresh reading of the active window, field and document. `./Tests/test-core.sh` covers the check order and document support. Ordinary typing can still target stable controls without document support. Draft corrections check eligibility before a sharing prompt or local replacement.

In a two-buffer simulation at three paces, 27/27 unsupported-window corrections stopped before selecting or typing. All 36 normal and reversal controls passed. For 240/240 changes visible to the relevant checks, neither buffer received more input after the change. **129 of the 432 cases still allowed unintended output:** nine indistinguishable untitled swaps edited the other buffer, and 120 changes after the relevant last observation allowed input. Of those 120, 102 stopped afterward and 18 returned normally. The schedule deliberately injected races; these are not expected real-world rates.

The check and the receiving app's edit are separate operations. Measure extra read latency, refusals and late input in a real editor, including two windows with matching text, a tab change and a physical keystroke. Do not use a successful return as proof of delivery.

Still test real microphone corrections, actual user approvals, arbitrary wording, editor substitutions and downloaded builds on other Macs. Repeat on a corrected middle word followed by a long formatted ending. Change the caret during the replacement and check both text and formatting in the recipient. Keep raw traces, prompts, screenshots and recordings out of Git.
