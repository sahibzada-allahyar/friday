# Distributing FRIDAY for macOS

**Release status** — Local builds use ad hoc signatures. The release workflow has passed offline rejection checks only. Developer ID signing, Apple acceptance, ticket validation, Gatekeeper acceptance and first launch of a real GitHub download remain unverified.

## Before a release

Use a reviewed checkout on Apple silicon with macOS 26, Xcode and its macOS 26 SDK. Check the version and build number in `Info.plist` and increment them for each release. Run `./Tests/test-core.sh` and `./Tests/test-release.sh` from the project root. The latter exercises argument validation, output collision and digest failure without signing or submitting anything.

The release operator needs an existing valid **Developer ID Application** certificate with its private key and a working `notarytool` Keychain profile for the same team. Supply the full identity label and profile name only. Keep keys, certificates, passwords and Keychain exports outside the checkout. No OpenRouter key is needed.

## Build the release assets

Only execute the following command when authorized to sign and **submit the app to Apple**. Replace the example values. Profile names here accept letters, digits, periods, underscores and hyphens, starting with a letter or digit.

```sh
./Tools/release.sh --submit 'Developer ID Application: Example (ABCDE12345)' takeoff-notary
```

The script builds a fresh production copy in a private staging directory. It checks for the local bundle ID, replaces the name and identifier from the production plist inside staging, removes the local marker and checks the MIT license against the checkout. It requires `org.takeoff.desktop` and arm64 for distribution and rejects known test-harness strings. It signs with Hardened Runtime, a secure timestamp and the [Audio Input entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.device.audio-input). Microphone use still requires user consent. See [Apple’s signing guidance](https://developer.apple.com/documentation/xcode/configuring-the-hardened-runtime).

The script waits for Apple’s `Accepted` result, staples the ticket to the app, creates a fresh ZIP, expands it, verifies the signature, team and ticket, and runs macOS distribution and Gatekeeper checks. It writes a ZIP and matching `.zip.sha256` under `build/releases/FRIDAY-<version>-<build>-arm64/`. An optional final argument selects a new output directory. Existing destinations are refused. If any step fails, withhold the release. Retain the submission ID for [Apple’s notarization diagnostics](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow).

## Check the actual download

Publication is a separate manual decision. For an authorized GitHub release, use the two generated files as draft assets. Retain the original SHA-256 and Team ID independently. Download the draft ZIP through a browser and verify the exact bytes on the release Mac, replacing these placeholders.

```sh
./Tools/release.sh --verify /path/to/FRIDAY.zip "$EXPECTED_SHA256" "$EXPECTED_TEAM_ID"
```

The verifier expects the original lowercase 64-digit digest and ten-character Team ID. It checks the downloaded ZIP, then assesses the extracted app without launching it. Verification may contact Apple. A checksum downloaded alongside a ZIP alone cannot establish the publisher’s identity.

Before approving the release, test that same browser download on a clean Apple silicon Mac running macOS 26 without developer tools. Expand it with Finder, move FRIDAY to Applications and open it normally. Record the OS, digest, signer, first-launch result and any prompts. Check operation with permissions declined, then test the [first session](../README.md#first-session) using disposable data and only permissions the tester chooses. Repeat after relaunch. Keep the release on hold for a blocked launch, missing ticket, unexpected permission request or broken control. Never bypass macOS checks.
