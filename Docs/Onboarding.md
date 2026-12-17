# First use

I watched the old flow ask for desktop access before demonstrating a single command. In the completed state, a path, a signing fingerprint and a restart remedy still competed with the next action. Rechecking access is the app’s job. Deciding what Takeoff can do is the person’s.

## Evidence

- [Skydive for Mac](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) separates asking for guidance from asking for action. Takeoff already has a third useful capability. It can put a local note on screen without reading another app.
- [Apple’s onboarding guidance](https://developer.apple.com/design/human-interface-guidelines/onboarding) recommends learning through use and deferring nonessential setup. [Apple’s privacy guidance](https://developer.apple.com/design/human-interface-guidelines/privacy) distinguishes explaining the need from granting access. I keep the OS decision in macOS.
- [AirPods setup](https://support.apple.com/en-us/102520) ties a physical gesture to visible feedback on a nearby screen. [Raycast’s quickstart](https://manual.raycast.com/quickstart) starts in its usual search interface. I took the same principle into the actual desktop, where a single reversible command shows what the bar does.
- [Things Quick Entry](https://culturedcode.com/things/support/articles/2785159/) makes its shortcut configurable. It shares Takeoff’s default, so the mouse and keyboard paths must work even with a shortcut conflict.

These are documented observations and my interpretation. The screenshot and native tests are direct evidence about Takeoff. I have no interview evidence that people prefer one sequence.

## Interaction sketches

| Direction | First ten seconds | Recovery and return |
| --- | --- | --- |
| Guided setup | Choose typing or voice → request screen → request control → enter bar | Go back one step, resume after relaunch. Clear, but each step delays the first result. |
| Intent first | Empty bar → type a goal → ask only for what the goal needs → verify before acting | Revise or abandon the goal. Fast for experienced people. A blank field gives few clues, and keeping an unfinished command through a restart risks surprising someone later. |
| A note on the desktop | Try the example → a real note appears outside the window → remove it → choose permissions in place | No external edit or permission required. Each row remains reachable, including after a restart. Continue into the everyday bar. The example teaches one narrow use of Takeoff. |

| Criterion | Guided setup | Intent first | Desktop note |
| --- | --- | --- | --- |
| Clarity and intent | One decision at a time | Goal is clear once entered | Result and purpose visible together |
| Effort and time to value | Multiple prompts first | Fast if the goal is known | One press |
| Discovery and confidence | Explicit, procedural | Depends on prior knowledge | Visible, reversible example |
| Accessibility and recovery | Repeated focus changes | Depends on text input and resuming a draft | Direct keyboard actions and stable rows |
| Technical integrity and everyday use | Separate tutorial | Must handle stale instructions | Real overlay, no pending command |

I chose the desktop note. It trades breadth for a safe first success. Voice stays optional. The system reports actual grants after each return. I never replay an unfinished request.

## The everyday bar

I kept [Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/liquid-glass) on the floating controls and the example. I used a grouped Mac form for preferences so that toggles, fields and menus behave like their counterparts elsewhere on the Mac. The Dock and the draggable grip use the same [folded mark](#takeoff-artwork). The [Icon Composer](https://developer.apple.com/icon-composer/) asset also has a static fallback for Command Line Tools builds.

I used [NSGlassEffectView](https://developer.apple.com/documentation/appkit/nsglasseffectview) for the bar and the display’s [safe areas](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets) to locate the camera. The centre position uses the gap between the two usable top regions. On a display without that gap the bar centres in the usable screen. The [compact bar](Workspace.md#design-decision) can move anywhere on a display. Microphone levels drive an aqua glow. Reduce Motion keeps the edge still. Stop appears during work and review.

## Evaluation

I checked the native first-run window, tried and removed the note, reopened setup from the bar, and restarted through Access help. I found that Escape could close the whole panel. I limited the change to that window and verified Escape dismisses the popover or the example, while ⌘Return deliberately defers setup. I verified a draft returned intact from the restart warning. I also checked an existing preview with Microphone and Screen Recording granted and Accessibility off.

The offline checks cover 32 combinations of permission state. The bar tests cover one notebook layout, two external display origins, invalid levels, mute, size changes and contextual controls. I used local synthesised speech to exercise the meter through the voice pipeline. These checks leave live microphone quality, individual privacy prompts across macOS versions, VoiceOver usability and whether new users discover the example to be validated in person.

## After the first blind trial

I saw three permissions described in a single muted line. The bar asked someone to open Settings even though the reported grants were complete. A missing grant, a failed capture and an unchecked key each require a different action.

| Sketch | Feedback | Recovery | Cost |
| --- | --- | --- | --- |
| Three badges only | Every permission has a state | Choose a badge | Leaves the bar without guidance |
| Four-step wizard | One prominent step | Revisit a page | Treats optional voice and cloud use as prerequisites |
| Two required steps, optional choices alongside | Green checks on individual grants, a ring for desktop permissions, a ready mark for live capture | Choose a badge or the action in the bar | Requires a clear distinction between access and a working screen feed |

I chose the third approach. I used [Apple’s progress guidance](https://developer.apple.com/design/human-interface-guidelines/progress-indicators) for the measured ring and [motion guidance](https://developer.apple.com/design/human-interface-guidelines/motion) for brief, optional feedback. Each permission keeps its own text and symbol. When the user reports a capture failure the bar can start a new stream without repeating the last command. The check beside OpenRouter reports an explicit [key check](https://openrouter.ai/docs/api/api-reference/api-keys/get-current-api-key). Choosing **Connect FRIDAY** authorizes requests with text, images and visual comparisons together. The button becomes available after verification. Previous grants retain their limits. **Disconnect** revokes sharing immediately and survives closing Settings without saving.

I used a fresh profile to check the route from the bar to Screen Recording, typed instruction persistence and key verification with sharing off. I rendered partial and complete states using sample grants. I replayed locally generated speech through the instruction editor’s transcription model and tested the copied command in an isolated home directory. The full sequence of macOS prompts, real microphone quality and recovery from an actual capture outage still need a supervised trial.

## Takeoff artwork

<img src="../Resources/Takeoff.icon/Assets/Takeoff.svg" width="140" height="140" alt="Takeoff’s two curved wings cross in a cobalt fold, with aqua and pink tips.">

The [SVG](../Resources/Takeoff.icon/Assets/Takeoff.svg) contains the folded mark. The Dock, onboarding and draggable bar share the app icon. A single foreground keeps the crossover aligned. Icon Composer supplies the porcelain background, corner mask and coloured shadow. The [fallback renderer](../Tools/Icon.swift) draws the same foreground and uses iconutil to encode all ten sizes and scales. See [Apple’s app icon guidance](https://developer.apple.com/design/human-interface-guidelines/app-icons).

| Treatment | At grip size | State feedback |
| --- | --- | --- |
| Bare wings on glass | The tips can disappear over changing wallpaper. | Strong colour competes with the rim. |
| Porcelain tile and a coloured rim | The tile separates the silhouette from the desktop. | The edge can respond to sound without moving the icon or controls. |

The [palette](../Sources/TakeoffPalette.swift) uses aqua for speech and violet through pink for work. Green checks confirm access or completion. Stop and the test badge stay red. Text and symbols carry the same meaning without colour. Reduce Motion keeps the rim steady and Increase Contrast uses a solid stroke. See [Apple’s colour guidance](https://developer.apple.com/design/human-interface-guidelines/color).

Run `Tests/test-brand.sh` to check the round-trip through iconutil. Pass a new output path such as `Tests/test-brand.sh /tmp/Takeoff-appearance.png` to render the fallback icon and native bar controls in light and dark appearances. The comparison uses solid backplates so it needs no desktop capture or microphone. Run `Tests/test-bar.sh` for interaction and recovery checks. Keep rendered previews outside Git.
