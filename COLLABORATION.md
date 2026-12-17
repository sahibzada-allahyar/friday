# Working on FRIDAY together

Check open pull requests before picking a task. Start from the latest `main` and describe one failure someone else can reproduce. Include the test ID, the app and OS versions, what the receiving app did, and any work still in progress. Keep personal names, window titles, account details and raw trial data out of the report.

[Contribution guide](CONTRIBUTING.md) · [Acceptance tests](Docs/Acceptance.md) · [Trial results](Docs/Status.md) · [Workflow catalog](Benchmarks/Workflows/README.md)

## Window targeting

Start with a Finder → TextEdit → Preview round trip using disposable files. Put two documents in the same app. Confirm which window has focus, perform a small edit, and check both documents. Repeat with a changed layout, a duplicate title and an interruption during the edit.

Keep input scoped to the verified process and window. When the evidence changes, stop and ask for a new target. A successful event post alone cannot prove the intended edit happened. Check the receiving app and record whether anything arrived after Stop.

See [navigation](Docs/Navigation.md) and [speech](Docs/Speech.md) for related tests. Keep desktop trials exclusive to one controller. The [offline suite](Tests/test-offline.sh) can run separately.

## Failure modes to investigate

These are regression and exploration cases. See the [test notes](Docs/Status.md) for observations from particular builds. Reproduce a case on the build you plan to change, then repeat it in another app or layout.

| ID | Trigger | Expected behaviour |
| --- | --- | --- |
| WATCH-04 | Point to a phrase inside a document | Locate the visible text in the current editor without typing or clicking. |
| INPUT-05 | A native editor advertises AXDescription but returns an error for that optional value | Verify unchanged field identity and reject any change before typing. |
| DRAW-01 | Insert a preview into an existing diagram | Preserve existing work and offer the selected drawing as editable elements. |
| UI-02 | A long review is clamped down over the bar on a full-screen display | Keep Stop clear when choosing a side and sizing the review. |
| C5 | A typed or spoken question ends with an interruption | Separate Stop from microphone mute before capturing the screen. |
| SETUP-01 | A destination resolves inside a working bundle or setup encounters a special file | Reject the operation before writing. |
| D4–D6 | A receipt reaches halfway while work continues | Block new paid requests. Preserve Stop, review and local commands. |
| REVIEW-02 | A cancelled review or retry changes the next task | Recheck cancellation immediately before publishing UI. |
| INPUT-04 | Pointer input during a possible Stop | Hold new activations, release held input and reacquire a tracking target after withdrawal. |
| REVIEW-01 | Two long actions share the same opening words | Show the entire proposed step and target before accepting a decision. |
| WATCH-01 | The current and previous views omit a transient event | Preserve a bounded sequence with explicit sharing. Drop it on Stop or a changed target. |
| SPEED-01 | Multiple checks during travel invalidate the aim before a press | Keep fresh observations and permission checks at dispatch while avoiding duplicate work in animation. |
| FRAME-01 | A delayed callback makes old pixels appear new | Verify visible change after input using image presentation time. Stop on stale, ambiguous or covered visual targets. |
| STREAM-01 | A partial, stale or interrupted model plan reaches the desktop | Preview answer text immediately. Withhold actions until validation. Preserve cancellation. |
| UI-01 | Controls obscure a target or Stop appears while idle | Keep three draggable sizes, visibly acknowledge Stop and reserve green for completion. |
| INPUT-01 | App controls seize the physical pointer | Render a separate pointer, target only the selected process and yield on user input. |
| UI-04 | A rename leaves controls and test paths referring to the old app | Keep the old approved copies and separate the new FRIDAY app identity. |
| UI-03 | A small icon is corrupt or a state is unclear | Use one folded mark, check each scale and preserve status symbols. |
| UI-02 | Black strip overlaps the docked bar | Leave a visible gap below the camera in all three sizes. |
| INPUT-03 | A second revision during a write loses the partial draft or leaves text selected on reversal | Carry the actual selection and delivered text through corrections. Check for a different window before each edit. |
| WATCH-03 | First answer disappears before the screen updates | Allow the complete 900 ms while rechecking identity on every observation. |
| WATCH-02 | Asking for progress just after an action ends discards an outstanding answer | Preserve the question and deadline without issuing another action. |
| INPUT-02 | Click or scroll leaves the app unchanged | Check the target pane and receiving app. |
| NAV-12 | QA commentary replaces a task | Keep notes local and separate observed results from replies. |
| NAV-13 | A desktop action produces a question or an invalid app name | Use a bounded local operation for an explicit system request. |
| VOICE-01 | Spoken app name becomes a different word | Ask before using a second reading. Never substitute silently. |
| VOICE-03 | Work continues after an unexpected speech failure | Cancel active tasks, pending approval and unfinished speech on listener loss. Keep deliberate mute separate. |
| VOICE-02 | A repeated direction disappears or literal speech interrupts work | Preserve each distinct utterance and always honour Stop. |
| NAV-01 | Two installed apps match the requested name | Ask which copy to use. Launch neither until resolved. |
| NAV-02 | App missing, nested or known by another name | Resolve a unique installed identity or report what is missing. Avoid a guess. |
| NAV-03 | Multiple windows, a minimised document or a modal dialog | Verify the intended window before input. Ask when ambiguous. |
| NAV-10 | Capture or input stays on the old monitor | Clear stale context, move the bar and bound input to the chosen display. |
| NAV-11 | A command gets a reply about Focus instead of navigating | Distinguish keyboard focus, a protected app, an interrupted action and an assistant reply. |
| NAV-04 | Focus moves during a switch or before typing | Yield immediately. Verify the other app received no input. |
| NAV-05 | Two controls share a label, or the layout changes | Refresh the visible targets and ask if the choice remains unclear. |
| NAV-06 | Screen capture or Accessibility becomes unavailable | Stop and show the relevant recovery action. Do not replay an interrupted command. |
| NAV-07 | A demo works once but fails in a different app or layout | Keep the failing variation and verify the fix against both cases. |
| NAV-08 | Duplicate names, a changing conversation or a composer with an existing draft | Confirm the destination and preserve the original draft. No unintended insertion or send. |
| NAV-09 | Codex has multiple projects, or the active thread changes | Verify project and chat. Keep the prompt in Takeoff if uncertain. No task starts. |
