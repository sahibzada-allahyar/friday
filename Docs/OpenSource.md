# Source release checklist

Source publication and a downloadable macOS release need separate reviews. Record who approved the release, which tree they reviewed and how to reproduce the checks.

## Ownership and license

The checkout contains the [MIT license](../LICENSE) with the copyright line “2026 Takeoff contributors”. Confirm the publishing entity, the actual copyright holders, employee and contractor rights, and authority to license all contributions. Confirm MIT is the intended outbound license and whether contributors will provide sign-offs. No contributor agreement or sign-off history was established by this review. The [OSI license text](https://opensource.org/license/mit) requires the copyright and permission notice to accompany copies or substantial portions. The build includes the notice in `Contents/Resources/LICENSE.txt` and the release gate checks it. Confirm branding, the publishing account, bundle identifier and rights to the name and icon before announcing a release. Avoid implied affiliation or endorsement.

## Dependency and rights inventory

| Component | Inspected use | Before publication |
|---|---|---|
| Swift app | Compiled directly using Apple SDKs. No package manager, bundled model, vendored runtime or third-party checkout. The [icon source](../Resources/Takeoff.icon/Assets/Takeoff.svg) and [Swift renderer](../Tools/Icon.swift) use a folded mark. Document the original reference and its license or permission, along with the contributors’ rights to the redrawing. Confirm provenance for earlier versions if publishing history. System symbols, fonts, voices and recognition models are accessed through the OS. | Review the [Apple agreements](https://developer.apple.com/support/terms/) for the actual build and distribution process. Do not export Apple-supplied assets into the project. |
| External references | [Four pinned codebases](PriorArt.md) informed the research. A local comparison of 135 candidate text versions against 574 reference texts found no whole-file reuse. Common code included keyboard constants, Carbon event registration and AppKit idioms. The hardcoded keyboard table was subsequently replaced with layout translation. | A similarity check cannot establish provenance. Confirm any intentional imports with contributors. Preserve applicable licenses and notices for any incorporated material, or remove it. |
| Reference media | The documentation uses links and independently measured timings. The app and tests do not bundle other services’ videos, frames, captions or audio. | Supply only authorized research copies outside Git. The README GIF shows the project’s own [Reflex benchmark](../Benchmarks/Reflex/README.md). Review every frame and its metadata before replacing the GIF. |
| Optional tests | Python 3, NumPy, FFmpeg/ffprobe and yt-dlp may be used externally. Some tests use a locally installed macOS voice. None is vendored. | If bundling tools, assets or generated speech in future, review the exact versions, build options and rights first. |
| Inference | The local client calls the [OpenRouter model endpoint](https://openrouter.ai/deepseek/deepseek-v4.1-flash-1214) with the user’s key after opt-in. No weights or service credits ship. | Review [OpenRouter terms](https://openrouter.ai/terms), the selected provider’s obligations and [data handling](https://openrouter.ai/docs/guides/privacy/data-collection). Document charges, transmission of screen images, typed and recognized text, preferences and context. Do not promise zero retention. |

## Privacy review

1. Inspect the exact files to publish, including binary assets, export archives, hidden paths, test inputs and commit metadata. Look for names, personal accounts, machine paths, keys, tokens, identifiers tied to a person and internal discussions. Check all frames of media and examine the soundtrack and metadata.
2. Scan the staged tree and all reachable history offline with redaction. Review any findings privately. Revoke an exposed credential before addressing copies in Git. Keep raw scanner output out of the repository.
3. Inspect branches, tags, pull requests, issues, workflow output, release assets, hosting account details and earlier clones separately. A clean default branch alone cannot remove everything GitHub may serve. Follow [GitHub’s guidance on retained history](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/removing-sensitive-data-from-a-repository). For a clean separation, publish a reviewed snapshot in a new repository and keep prior collaboration private.
4. Verify a fresh clone. Check the commit and tree IDs, the build, the tests and all required notices. Document any missing prerequisites. Designate a maintainer and a private channel for reporting security problems.
5. Review the [privacy and control boundaries](Design.md) and get explicit owner approval for publication. Use the [distribution checks](Distribution.md) separately for signed downloads.
