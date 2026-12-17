# How to contribute to FRIDAY

**Looking for a project?** [Pick an open problem](contributions.md) and see how to measure a fix in a real app.

Follow the [build and first-session instructions](README.md) from a fresh checkout. Start with the local tests before enabling desktop access or any paid provider.

## Development principles

- **Keep the harness thin.** Give the model clear observations, reliable tools and concise feedback. Keep permission checks, cancellation and verification under application control.
- **Do not overfit.** A demonstration, prompt or benchmark is an example. Avoid hardcoded screen coordinates, expected answers, app-specific exceptions and scripts that recognize a test.
- **Do not overengineer.** Use the smallest change that solves the underlying problem. Add complexity only when a measurable failure calls for it.
- **Fix the class of failure.** When a command fails, identify the missing capability. Improve the tool, observation or feedback so the same fix works across applications. If reasoning is the bottleneck, evaluate a stronger LLM on varied tasks and compare accuracy, latency, cost and privacy before switching.
- **Prove the improvement transfers.** Reproduce the failure, keep a regression test, then test an unfamiliar variation and a case where FRIDAY should stop. Verify the receiving app’s state.

For example, if an editor ignores Select All, check the focused element and actual selection before typing. Test another editor and a focus change. Hardcoding the original window title or adding a fixed delay would leave the failure mode intact.

## Unattended development

Use `./Tests/test-offline.sh` to compile and test in temporary directories. Preserve any approved working copy. Compare [update identities](Docs/Updates.md) before testing a replacement and separate the results of component tests from those of the signed app in front of a user.

## Working on a change

Check the [work plan](COLLABORATION.md) and open pull requests for overlapping changes. Share your test case and any work still in progress when handing off a change.

1. Start a focused branch from the latest `main` for independent work. If a change depends on an open pull request, start from its reviewed tip and identify that dependency in your pull request. Describe the user-visible failure and the expected outcome. Pick relevant cases from the [acceptance matrix](Docs/Acceptance.md).
2. Use a disposable document and synthetic data. Keep fixtures, timed commands and expected answers in `Tests/` or `Benchmarks/`. The normal app must work without a scenario, fixed window title or hidden test coordinates.
3. Test the smallest reusable change with `./Tests/test-core.sh` and a normal build. Use `./build.sh --testing` for the [supervised test protocol](Benchmarks/README.md). For repeat builds, quit the app and pass `--rebuild` after `--testing` if applicable.
4. For changes to perception, input or voice, verify the intended application actually changed. Interrupt midway, move focus, try an ambiguous target, and check for late input. Distinguish replay from a live mic, a scoped fixture from a normal launch, and a visible edit from a saved file.
5. In the pull request, state what changed, the macOS and toolchain versions, tests run, measured results and remaining gaps. For latency, specify the start and end events and include failures. Compare equivalent workloads and separate model calls from local commands.

## Stay in sync

Fetch before starting a change, before sharing it, and when a teammate lands work. Check the incoming changes before building or running them.

```sh
git status --short --branch
git fetch --no-tags --no-recurse-submodules origin
git log --oneline --left-right HEAD...origin/main
git diff --stat HEAD...origin/main
git diff HEAD...origin/main
```

Start new FRIDAY changes from the reviewed `origin/main` after fetching. From a clean checkout, create your own branch with an unused name.

```sh
git switch --no-track -c my-change origin/main
./Tests/test-offline.sh
```

Check [the work plan](COLLABORATION.md) for related tests. If you work from a fork, fetch the upstream project’s `main` before you branch and open your pull request against that branch.

On a clean `main` that is only behind, use `git merge --ff-only origin/main` after review. If both sides have commits, preserve both histories, integrate on a branch, resolve conflicts with the author and run the affected tests again. Keep unrelated edits out of the change. Stage explicit paths, review the diff, then push the reviewed branch and check the remote commit. If a push is rejected, fetch and inspect the intervening changes. Never force-push a shared branch.

## Review before sharing

Inspect the actual staged changes locally before pushing.

```sh
git diff --cached --stat
git diff --cached --check
git diff --cached
```

Keep credentials, environment files, signing assets, screenshots, transcripts, recordings, third-party media, generated apps, logs and real customer content out of Git. Keep trial output in a fresh temporary folder. Report findings with reproducible instructions and aggregate results. Use an offline secret scanner with redaction if available. If you discover an exposed credential, notify the owner privately and arrange revocation.

Never weaken a permission, review, secure-input or interruption guard to make a test pass. Do not use personal accounts or send real messages as test fixtures. A change to the model, provider or data leaving the Mac needs an explicit privacy and cost review.

## Rights and attribution

Contribute only work you have the right to provide under the [project license](LICENSE). Identify any imported material and preserve its license and attribution. Link to external resources instead of committing media, speech assets or other projects. Consult the [publication review](Docs/OpenSource.md) and [Mac distribution guide](Docs/Distribution.md) before preparing a release.

## Release checks

The local build is ad hoc signed. Before calling anything a production release, test a signed and notarized download on a different Mac, including first-run permissions, upgrades, offline operation, a real editing task, live steering, and Stop. Document anything you could not run.
