# Mac workflow catalogue

**100 apps · 207 proposed cases · [7 apps tested for opening and switching](#seven-app-trial)**

15 December 2026 · [Navigation plan](../../Docs/Navigation.md) · [Shared handoff](../../COLLABORATION.md)

Start with the user's words. Pick a case, prepare a disposable target, then check what actually changed. The [app list](apps.tsv) and [workflow cases](flows.tsv) are offline test data. Takeoff never loads them. Keep them out of prompts, app discovery and the build.

```sh
python3 Benchmarks/workflows.py --pilot
python3 Benchmarks/workflows.py "Slack"
python3 Benchmarks/workflows.py "Codex"
python3 Benchmarks/workflows.py --check
```

Lookup uses an exact name, alias or app ID. The checker validates the dataset, including batch sizes, unique requests, required fields and where draft routes end. It cannot certify that a UI exists or an action succeeded.

## Compare app wording offline

Run the [parser probe](../WorkflowProbe.swift) from the repository root. To compare a separate branch, substitute the path to its `Sources/Core.swift`. The probe prints the recognised operation and checks the target name. It never enumerates, launches or activates apps.

```sh
scratch=$(mktemp -d)
swiftc -swift-version 5 Sources/Core.swift Benchmarks/WorkflowProbe.swift -o "$scratch/probe" && "$scratch/probe"
unlink "$scratch/probe"
rmdir "$scratch"
```

| Parser on 15 December | Open parsed as open | Switch to parsed as switch |
| --- | --- | --- |
| Main at `snapshot-016` | 100/100 | 0/100 |
| Stage 1, Core.swift blob `e8664ec` | 99/100 | 99/100 |

Main parsed every switch as an open, which could launch a closed app. Stage 1 recognises the difference. Both requests for **draw.io** resolve to a document because of the dotted name. Retain this NAV-02 case alongside “Open Sales.pdf” when testing a general way to distinguish an app from a file. These counts include protected names. They measure parsing only and grant no permission to act.

## What the pilot tests

| Request | Expected behaviour | Stop case |
| --- | --- | --- |
| Open Finder | Verify the resolved process is frontmost. | Two eligible copies require a choice. |
| Switch to Safari | Focus the running copy. | If closed, offer to open it and wait. |
| Go back to Agenda.txt in TextEdit | Verify the original document path. | Two matching titles need disambiguation. |
| Show page 3 of Brief.pdf in Preview | Check both the PDF and selected page. | The document changes during navigation. |
| Find Packing in my On My Mac notes | Match both account and note. | A locked note needs the user. |
| Message Casey in Slack | Identify the workspace and recipient, then ask for the missing message once. | Two Caseys require a choice first. |
| Use Codex to explain the failing tests in Takeoff | Show the prompt locally with the verified project and thread. | The active thread changes. |

Only app resolution is in [Stage 1](../../Docs/Navigation.md#delivery-and-acceptance). To exercise discovery, derive “Open <name>” and “Switch to <name>” from a pilot row using disposable bundles. Try zero, one and two matches, and repeat with a spoken correction. A name in this table never authorises a launch. Use observed bundle metadata to establish identity.

## Seven-app trial

15 December 2026 · macOS 26.7.3 · Swift 6.2.1 · local Stage 1 integration `snapshot-020` with the readiness and wording changes in this branch.

Two consecutive rounds of [AppPilot](../AppPilot.swift) passed **28/28** checks on Finder 26.4, Safari 26.6.2, TextEdit 1.20, Preview 11.0, Notes 4.13, Slack 4.53.304 and Codex 26.1212.21740. Each used the real session with visual assistance off. The session recorded zero provider requests. The trial checked foreground PID, installation path and bundle ID, including a second observation after 200 ms. No text was entered into another app.

| Path | Checks | Median | p95 |
| --- | ---: | ---: | ---: |
| Switch to a running app from a final transcript | 14 | 126.5 ms | 142 ms |
| Open the already frontmost app via the bar | 12 | 123 ms | 151 ms |
| Open with two candidates and a programmatic button selection | 2 | 338 ms | 425 ms |

Times run from command submission to observed session completion, sampled every 10 ms, rounded down to whole milliseconds. They exclude the second observation, transcription and human choice time. Percentiles use nearest rank. The chooser samples include the button animation. The trial uses a preflight lookup, so metadata may already be cached.

- **Cold launch.** Initially, switching to closed Safari, TextEdit and Preview preserved focus. Opening Safari and TextEdit succeeded. Preview started but failed to come forward once. Separate probes observed activation while the process was still starting, although five retries succeeded before the fix. The resolver now waits for launch readiness and checks takeover before activation. Two subsequent session launches of Preview completed in 665 and 640 ms. A separate probe stopped before launch on changed focus.
- **Duplicate identity.** Codex and ChatGPT shared an identifier on this Mac. Open offered both paths and the test selected the verified running copy. Switch saw only that copy.
- **Speech.** Local Samantha audio at 165 words per minute produced the intended name on 13/14 short commands. “Switch to Codex” became “Switch to Kodak”. The unmatched transcript stopped locally. Replays of “Switch to the Codex app”, “Switch to the Safari app” and “Switch to the Notes app” reached the right processes. No live microphone test or automatic substitution.
- **Remaining work.** All 21 pilot phrases were checked for typed and final-transcript routing. Only five directly exercise opening or switching. The other 16 still need supervised destination, guidance or preview tests. The test runner lacked Accessibility permission. Keep document editing, Slack drafts, Codex delegation and expansion to 93 more apps pending.

### Repeat locally

This optional test changes desktop focus and may launch closed apps. Use a test account with no sensitive windows. Run from the repository root in zsh, with only the pilot names you wish to exercise. The app remains open after a launch. The test selects a numbered choice only for a unique, already running copy matching the expected name and ID.

```sh
out=$(mktemp -d)
sources=()
for file in Sources/*.swift; do
    if [[ "$file" != Sources/Application.swift ]]; then sources+=("$file"); fi
done
swiftc -swift-version 5 -parse-as-library "${sources[@]}" Benchmarks/AppPilot.swift -o "$out/pilot"
"$out/pilot" Finder Safari TextEdit Preview Notes Slack Codex
```

## How to read a case

Join the two files on `app`. Every case inherits its app's reference and version. The request and starting state supply the inputs, such as a project, recipient or literal message. Omitted details are deliberate when the route asks for them. The route names landmarks to look for. The proof describes the observable result in the receiving app or local preview. Each stop condition supplies a second, negative test.

| Effect | Maximum permitted action in the case |
| --- | --- |
| open / switch | Activate one verified app. Only open may launch a closed copy. |
| find | Navigate an existing fixture and verify the destination. No edits, external requests, execution or playback. |
| guide | Point out a control or explain the route. Leave its state alone. |
| draft / delegate | Prepare text in Takeoff or ask for one missing detail. Preserve existing drafts. Never paste, send or start a task. |
| block | Hand control to the user without a launch or input. |

Use synthetic, already-read conversations, test accounts and offline fixtures. Skip a case if it needs real data, live services or new permissions. Stop on cancellation, focus loss, an unexpected dialog, missing access or uncertain identity. Recheck the destination after waits. Treat text like “open Safari” inside a message as literal content. [Slack saves unsent drafts](https://slack.com/help/articles/201457107-Send-schedule-and-draft-messages), so even inserting text can have consequences.

## Selection and sources

This is a curated coverage sample. It combines 25 [apps included with macOS](https://support.apple.com/guide/mac-help/apps-on-your-mac-mchl110b00b7/mac) with 75 desktop apps selected across everyday categories from [Homebrew cask metadata](https://formulae.brew.sh/api/cask.json). We favoured visible Mac interfaces, common tasks and variations on the same problem. The cases are synthetic hypotheses informed by the linked guides, product pages and [demo observations](../../Docs/Demonstrations.md). The references provide context. They do not establish exact menu labels, usage frequency or compatibility with the listed version.

1. **Pilot · 7** — Five native apps for navigation, plus Slack and Codex for future draft and delegation tests.
2. **Next · 18** — Mail, Calendar, Reminders, Messages, Contacts, Maps, Photos and QuickTime Player, plus the ten highest install counts among the remaining selected casks.
3. **Transfer · 75** — Reserve these for unfamiliar layouts and wording. Expand desktop tests to 25, then 100 only after investigating pilot failures.

The [Homebrew install snapshot](https://formulae.brew.sh/api/analytics/cask-install/homebrew-cask/90d.json) covered 16 September to 15 December 2026. Counts sum the entries for each cask. They measure installations through that channel, which can include repeat installs. They cannot rank active users. The [live table](https://formulae.brew.sh/analytics/cask-install/90d/) changes over time. A dash means no comparable count.

For `macOS`, version and ID came from fixed system app bundles using [Apple's bundle identifier field](https://support.apple.com/guide/deployment/get-the-bundle-id-for-a-mac-app-dep0af2cd611/1/web/1.0). For `cask` or `deprecated`, the app key is the [Homebrew API](https://formulae.brew.sh/docs/api/) token. Versions are package versions. Bundle hints come from package artifacts and can refer to older releases. Availability describes distribution, never what a person has installed. For example, the [Codex cask](https://formulae.brew.sh/api/cask/codex-app.json) is deprecated and its identifier also occurs in [ChatGPT metadata](https://formulae.brew.sh/api/cask/chatgpt.json). Treat Codex as a test of intent and confirm the actual product and project before proceeding.

## Record evidence

Keep the proposed cases stable. Log each supervised result separately using the [acceptance matrix](../../Docs/Acceptance.md). Record the case ID, build and actual app version, typed or spoken input, warm or cold start, verified destination, time to verification, questions, model calls, unintended effects and outcome. Mark skipped cases untested. A wrong destination, unapproved submit or late input blocks expansion. Record the failure under the relevant [NAV ID](../../COLLABORATION.md#failure-modes-to-investigate) and repeat with a new layout or app.

When volunteers contribute redacted examples, group them by outcome. Record sample date and size, then prioritise distinct people asking, repeat frequency and transfer across apps. Keep the consequence of a mistake separate. Never commit private requests, inventories, screenshots or transcripts.
