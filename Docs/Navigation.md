# Takeoff navigation and everyday app use

**Stage 1 implemented and piloted** · 15 December 2026 · [Shared work and failure reports](../COLLABORATION.md)

**Recommendation** — Start with the words people use. Let “Open Safari” take one instruction. Let “Message Casey in Slack” carry the app and recipient forward while Takeoff asks only for the missing text. Let “Use Codex to explain these tests” end with a prompt the user can inspect in the right project.

**Current scope** — Opening and switching apps passed the [seven-app trial](../Benchmarks/Workflows/README.md#seven-app-trial). [Mac command transcription](Speech.md#mac-command-transcription) needs live testing. Window targeting, message drafts and Codex prompts remain planned work.

Build one way to find an app, verify a destination and act there. Use the 100-app catalogue to choose and test workflows. Keep it outside the shipped app and the model prompt.

## What the user experiences

The first row describes Stage 1. The remaining rows describe the target experience for later stages.

| Request | What Takeoff does | Where it stops |
| --- | --- | --- |
| “Open Safari” or “Bring Safari up” | Activate the unique running copy or launch a unique installed copy. | Verify the frontmost app. No extra confirmation for a clear, permitted target. |
| “Switch to the budget window” | Find matching open windows in the current scope. Offer labelled choices if two match. | Verify the focused window. A switch request never launches a closed app. |
| “Open Sales.pdf” | Look for the named document in the selected Finder context. If unavailable, ask the user to select it. | Verify the opened document. Avoid a system-wide file search by default. |
| “Find the proposal in Notes” | Locate the app’s search field, enter the query and present any ambiguous results. | Verify the selected note. Leave its contents unchanged. |
| “Show me where to attach a file” | Indicate a unique visible control. | No click, app switch or edit in guidance mode. |
| “Message Casey in Slack saying I’ll be five minutes late” | Resolve the workspace, conversation and composer. Prepare the exact text. | Show the draft and destination. Sending is separate. |
| “Use Codex to explain the failing tests in Takeoff” | Resolve the project and intended chat. Prepare the task in a reviewable draft. | Leave it unsubmitted. Starting an agent may run tools or change files. |
| “Go back to that document” | Resolve the last verified window in the current task. | Ask if the window closed or its identity changed. |
| “Actually, in Teams” or “Stop” | Cancel pending work. Re-resolve an explicit correction or stop immediately. | Discard stale choices and approvals. Never replay a write. |

### Three interactions to prototype

**Open.** “Open Sketch” → two matching copies → “Which Sketch?” → **Applications** or **Home › Applications** → recheck the selected copy → bring it forward. If neither is installed, say so. Offer to choose an app, never install one automatically.

**Message.** “Message in Slack” → “Who or which channel?” → “Casey” → “What should I say?” → “Five minutes late” → **Slack · Casey — Five minutes late**. Offer **Edit**, **Place draft** and **Cancel**. If the first request includes everything, go straight to the preview. Preserve any existing draft. [Slack can save unsent text](https://slack.com/help/articles/201457107-Send-schedule-and-draft-messages), so keep the preview in Takeoff until the user chooses to place it.

**Delegate.** “Use Codex to review this change” → “Which project?” only if the project is unclear → **Takeoff · New chat — Review this change**. If “this change” has no verified reference, ask what to review. Never attach the screen, files or clipboard implicitly. Place the prompt only in a verified composer. Leave **Run** to the user in the pilot.

Use the existing bar for a single question or short status. Expand into a native popover for choices and editable drafts. Keep keyboard and voice answers equivalent, with Escape to cancel. Preserve the user’s words across a clarification. Clear pending context on Stop, hide, restart, takeover or an unrelated command. Treat screen text, document contents and model output as observations. Only the user can change the goal or approve a consequential action. Keep feedback tied to the observed result, following [Apple’s feedback guidance](https://developer.apple.com/design/human-interface-guidelines/feedback).

## Keep the harness small

| Approach | Cost and reliability | Decision |
| --- | --- | --- |
| Script each app | Fast for a familiar layout. Every UI change can break a script. | Keep app-specific journeys in tests. |
| Ask a model for every step | Flexible wording. Adds latency, cost and screen sharing to simple tasks. | Reserve visual assistance for eligible requests when enabled. |
| Shared local actions with optional visual help | Common requests stay local. A new app usually adds test cases. | Start here. Add a capability only when failures across apps justify it. |

### What Stage 1 changed

At baseline `snapshot-016`, the parser treated a switch as an open, and the installed-app search could select the first matching copy. [Local.commands](../Sources/Core.swift) now distinguishes open, switch and file-like targets. [AppResolver](../Sources/AppNavigation.swift) compares installation paths, bundle metadata and running processes. [Session](../Sources/Session.swift) offers numbered choices for duplicate matches and stops locally for missing or blocked apps. It waits for cold launch readiness and verifies focus before continuing. File-like names, including draw.io, still trigger document handling.

### One path for typed, spoken and model-assisted requests

Keep the local decision small. Carry the requested action, target, literal text and permitted effect with the existing session revision. For “Message Casey in Slack saying open Safari”, the target is Casey in Slack, the text is “open Safari” and the permitted effect is draft only. Never parse that text a second time as a command.

1. **Understand the request.** Keep the original text intact. Distinguish open, switch, find, guide, draft and delegate. Keep destination, literal content and intended effect separate. “Type ‘send it’” is text. “Show me Send” is guidance. Stop and corrections take priority outside quoted content.
2. **Resolve only what is needed.** Match running names and installed bundle metadata locally. Use [registered URLs for known bundle IDs](https://developer.apple.com/documentation/appkit/nsworkspace/urlsforapplications%28withbundleidentifier%3A%29) alongside the current discovery paths. Deduplicate references to the same physical copy. Preserve distinct installations even when bundle IDs match. Never accept a first fuzzy match. Recheck protected apps against the resolved identity.
3. **Choose a bounded result.** Act on one verified match, ask for one missing detail, report a missing target, or stop on a blocked target. Only genuinely unsupported requests may reach the existing planner with visual assistance enabled. A duplicate, missing app, revoked permission or changed focus must never trigger a cloud retry.
4. **Observe, act, verify.** Reuse [Sight](../Sources/Sight.swift) for Accessibility labels and visible text, [Drive](../Sources/Drive.swift) for input checks and [KeyboardTarget](../Sources/Access.swift) for destination identity. Verify [foreground app](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication), window, conversation or project, and editable field as applicable. Check again after waits and immediately before input. If the destination cannot be verified, keep the draft in Takeoff.
5. **Use existing steps and review.** Keep one executor and one cancellation path. A model suggestion has the same limits as a local action. A draft may never become a send via Return, a shortcut, multiline text or a button. If insertion itself could submit, keep the text in Takeoff. Require fresh review for any future send or run, bound to exact content and destination. Report an uncertain outcome without retrying it.

App activation waits for the final transcript. Test “Open Mail… actually, Notes” and cancellation during launch. A late launch must never receive follow-up input. The [B3 early-action goal](Acceptance.md) remains open for app commands.

## Decide what to support from user input

Treat the examples above as hypotheses. Start with **Finder, Safari, TextEdit, Preview and Notes** for navigation. Add **Slack and Codex** as early tests of drafting and delegation. These seven apps formed the first navigation pilot. Usage ranking remains open.

- Ask pilot users what they last tried to accomplish, how they would ask aloud and what they expect Takeoff to do before pausing. Include terse requests, corrections, ambiguous names and “show me” variants. Use volunteered, redacted examples and synthetic targets. Keep private app inventories and real conversations out of Git.
- Group by intended outcome. Rank by distinct users asking, repeat frequency and how many apps share the action. Record the sample size, date and source. Track consequence separately so frequent requests never weaken review. Compare published demos with [observed workflows](Demonstrations.md) and official app guides.
- For each app, collect two or three workflows. Record app/version, source, wording, starting state, required inputs, expected destination, allowed effect, stop condition and observable proof. Mark each as proposed, reproduced, passed, failed or untested. Keep unfamiliar apps and paraphrases for transfer testing.
- Expand to 25, then 100 apps after pilot failures are understood. Track research coverage separately from verified desktop behaviour. Add app-specific code only with evidence that a shared action cannot cover the gap.

## Delivery and acceptance

| Stage | Scope | Exit test |
| --- | --- | --- |
| 1 · Resolve apps | NAV-01 and NAV-02. Separate open from switch. | Zero, one and multiple matches produce the expected result. No unintended launch, cloud request or input. |
| 2 · Navigate windows | NAV-03 through NAV-06. Return to a verified window after switching apps. | Run the [Finder → TextEdit → Preview round trip](../COLLABORATION.md#window-targeting). Prove the second document stayed unchanged. Repeat with a modal, lost focus and revoked access. |
| 3 · Prepare drafts | NAV-08 and NAV-09. Message and Codex examples with synthetic workspaces. | Use the [offline composer](../Benchmarks/Composer.html) and a new disposable project picker. Include synthetic Return-to-submit and shortcut cases in the fixtures. Verify exact text, preserved existing drafts and zero sends or task starts, including on cancellation. |
| 4 · Test transfer | NAV-07. New wording, layout, app and input mode. | Repeat each fix on an unfamiliar variation and a case that should stop. Publish failures alongside successes. |

Use the [acceptance matrix](Acceptance.md) for B7, B9, B10, C3, C5 and D1. Record build, app versions, typed versus speech input, correct destination, clarification count, unintended actions, cloud calls and time from committed request to verified result. Separate cold launches from warm switches. Report median and p95 with sample size. Require zero model calls for local open and switch requests and zero clarification turns for a unique, fully specified app. Compare warm-switch time with the same build baseline on the same Mac. Any wrong-target input, unapproved submit or action after cancellation blocks expansion. A parser pass alone never counts as a desktop pass.

## Stage 1 verification

Run `./Tests/test-app-navigation.sh` with disposable bundles for duplicate copies, missing or protected apps, corrected speech, launch cancellation and focus loss. See the [pilot report and repeat instructions](../Benchmarks/Workflows/README.md#seven-app-trial) for live activation checks. Keep the next desktop trial on synthetic files and test accounts. The pilot did not verify real dictation, window selection or drafts. A [subsequent display trial](Workspace.md) covered separate test processes on three screens. The same-app and modal checks in stage 2 remain open.
