# Testing an update without disturbing a working app

## Run unattended

Run `./Tests/test-offline.sh` on a Mac with the [build prerequisites](../README.md#build-and-run). It compiles separate ordinary and test bundles in a new temporary directory and removes them at exit. It exercises command policy, stream handling, bar behavior, cancellation before speech startup, keyboard translation, navigation, setup, release guards and synthetic planner scoring. The setup test uses fake values and its own disposable home. The script leaves FRIDAY closed and uses only temporary local builds. It requests no desktop access and makes no provider calls. It uses no personal signing identity, input events or live microphone.

Use `./Tests/test-voice.sh`, `./Tests/test-voice-race.sh` and `./Tests/test-voice-end.sh` separately for silent file replays. They require previously installed speech assets and voices. The last one also uses FFmpeg. A replay does not exercise microphone permission, the device, room acoustics or hands-free interaction. For new live trials, follow the [supervised protocol](../Benchmarks/README.md).

## One supervised build with its own name

If different local versions have the same name, a checked Settings row and the correct Finder path can still coexist with a rejected code signature. In one supervised trial, toggling the row updated its timestamp while its code requirement stayed tied to the prior executable. Accessibility and screen capture failed in the new process. Microphone belonged to the current build and passed. Use the checks inside the running process. Avoid repeated toggles, broad resets and deleting working entries.

For a separate supervised session, create one ordinary app in a fresh directory.

```sh
dest="$(mktemp -d)"
./build.sh --isolated "$dest"
```

The printed path ends with `FRIDAY <12 hex digits>.app`. The suffix is a unique name for the export. Its bundle identifier ends with the same suffix. The signing fingerprint shown in Access help is a separate value. Keep this exact app for the entire session. The isolated build rejects `--rebuild`. Each new export requires separate macOS approvals and starts with fresh app preferences.

Quit other controllers before opening the app. Check the exact name in setup. Accessibility enables keyboard and pointer control. Screen & System Audio Recording enables screen capture. macOS may separately ask for direct capture. Microphone enables live speech. Once approved, restart this same copy if requested and verify its own status before sending any commands. For a local diagnostic leave the provider disconnected. Test only with a disposable document.

This option can isolate an ad hoc build for testing. For updates to an installed product use a stable signing identity and follow the distribution checks below.

## Check identities before replacing anything

Build to an empty directory outside the working copy. Compare the **two bundles of the same variant** before opening a new one. For example, with an existing local build in `build/`, run

```sh
candidate="$(mktemp -d)"
./build.sh "$candidate"
swift Tools/CheckUpdate.swift "build/FRIDAY.app" "$candidate/FRIDAY.app"
```

The command only inspects signatures on disk. It validates the bundles, compares identifiers and checks each copy against the other copy’s designated requirement using Security.framework. Always supply the intended working and candidate paths. Comparing one copy with itself checks the tool, and tells you nothing about an update. It reports short fingerprints for identification. Validation is offline. No app is launched, signed, moved or replaced by the checker. It does not inspect privacy databases.

| Exit | Interpretation |
|---|---|
| 0 | Both copies satisfy each other’s requirements. Preflight access from the actual running app before testing. |
| 1 | Requirements or identifiers differ. Preserve the existing app. Plan for a separate approval before live testing. |
| 2 | Identity could not be established. Check the paths and signatures. |

A successful comparison does not establish trust in the source, notarization, Gatekeeper acceptance, effective privacy access or the identity of a process already running. These need independent checks. Matching the app name or bundle ID alone is insufficient. A renamed copy still carries its original identity.

## Keep a trusted Preview while testing Candidate

Run `./build.sh --candidate` for a separate ordinary app. Open `build/FRIDAY Candidate.app` after quitting other copies. Use **Access help** to check the running app location and build fingerprint before granting anything. Candidate has separate preferences and its own identifier from Preview. The older Takeoff Candidate and FRIDAY Candidate share an identifier. Preserve the older app and compare its signature first if you depend on its grants. Check **Screen & System Audio Recording**, **Accessibility** and, for voice, **Microphone** for Candidate only. Reopen that exact app if requested. Leave Local and Preview untouched. A second Candidate uses the same identifier as the first one. Check the designated requirements before replacing it.

Two unlaunched ad hoc Preview builds from `snapshot-124` and `snapshot-126` passed strict verification separately. The comparison tool returned 1. The identical bundle identifier was insufficient for either to satisfy the other's designated requirement. This comparison did not check or change any privacy grants.

## Keep permissions across development iterations

Git operations alone do not rebuild the app. The local build script uses ad hoc signing. On the test Mac, different builds with the same Preview identifier had designated requirements bound to different code hashes. Authorizing the later one changed which build matched the stored permission. Ordinary local, Preview and test builds have separate identifiers. Approving each new hash can displace the earlier grant within the same variant. Avoid rebuilding in place on a Mac that depends on that variant.

An independent December 16 check used two fresh folder exports of the same commit, one tar and one ZIP. All 268 source files matched. Both ordinary builds passed strict verification. The checker returned 1 even with the same identifier and identical executable bytes before the signature. The compiled icon catalog differed, which changed the sealed resources and signature. This can happen without editing the Swift code. To reproduce on a Mac with Xcode, use a reviewed commit and clean folders. The result can vary by toolchain.

```sh
(
    set -euo pipefail
    dest="$(mktemp -d)"
    mkdir "$dest/tar" "$dest/zip"
    git archive --format=tar HEAD | tar -x -C "$dest/tar"
    git archive --format=zip -o "$dest/source.zip" HEAD
    ditto -x -k "$dest/source.zip" "$dest/zip"
    diff -qr "$dest/tar" "$dest/zip"
    for copy in tar zip; do
        (cd "$dest/$copy" && ./build.sh)
    done
    swift Tools/CheckUpdate.swift "$dest/tar/build/FRIDAY.app" "$dest/zip/build/FRIDAY.app"
)
```

Neither result is a reason to replace a working copy without supervision. The two built apps and archives remain in the temporary folder.

For a lasting development setup, the owner can provision an [Apple Development signing identity](https://developer.apple.com/forums/thread/739988) on a dedicated development Mac. Keep a consistent development identifier, signing team and location. Use the organization’s approved signing workflow on a separate candidate, retain the signed build and use the checker on each subsequent signed update. Confirm the first launch on that machine and allow only the permissions needed for that test. Verify that a second distinct build passes the comparison and can still perform a real capture and input check after an ordinary relaunch. Repeat for the microphone if voice is part of the test. macOS may require another decision after a change to code identity or privacy policy. This workflow needs validation with a real certificate.

Apple explains [designated requirements](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements) and their role in [privacy authorization](https://developer.apple.com/documentation/xcode/creating-distribution-signed-code-for-the-mac). Distribution uses a separate [Developer ID and notarization workflow](Distribution.md). Never copy or share a certificate’s private key through Git.

### Build a separate signed development candidate

Use this option only after the signing owner has approved the source, has an existing **Apple Development** certificate and corresponding private key, and is ready to handle any Keychain prompt. The normal local build and offline tests do not need either. A development build is for the signing team’s testing. Do not distribute it.

1. On the development Mac, identify the full Apple Development name locally using `security find-identity -v -p codesigning`. Keep its output private. Duplicate matching names cause the build to stop.
2. Set the shell variable `identity` to the exact name from the quoted portion of that local result. Prepare a new candidate from a reviewed checkout.

```sh
candidate="$(mktemp -d)"
./build.sh --development "$identity" "$candidate"
```

3. The result is **FRIDAY Development** (`org.takeoff.desktop.development`). This uses ordinary app code with the test entry point excluded. The script uses a fresh destination, verifies the signed candidate and leaves installation and launch to the operator. It cannot update in place. It neither provisions a certificate nor requests a privacy decision. The development build has a separate identity from the ordinary local build. It shares the development identifier with previous Takeoff Development versions. Retain the exact working copy in a stable location.
4. For the next candidate, set `working` to the full path of that earlier development app and run `swift Tools/CheckUpdate.swift "$working" "$candidate/FRIDAY Development.app"`. Preserve the old copy on mismatch. A match checks code identity only. Test an actual update and relaunch under supervision with disposable data.

The local and release scripts resolve the physical destination before creating directories. In a path that follows a symlink with `..`, the parent is the physical target’s parent. Missing intermediate directories before `..` are rejected. Keep build files outside app bundles. The offline suite exercises invalid invocations, occupied and linked destinations, missing parents and attempts to build inside another app. It never uses an Apple Development key. A positive two-build test and a real permission check remain open. [Apple describes why privacy decisions can change between signatures](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements).

## Where supervision is still required

- **Screen & System Audio Recording** permits observation of the selected screen. FRIDAY requests screen frames only. If macOS asks for direct capture or a relaunch, the owner decides.
- **Accessibility** permits control of the intended app. Check both Accessibility and actual input access in FRIDAY. Verify with disposable text and confirm the receiving app changed.
- **Microphone** is needed for live voice. A green permission indicator does not establish that speech support is installed or that the chosen device hears a command.
- **Private desktop content** stays local in the unattended tests. A live cloud test needs opt-in, a controlled display and a credential managed locally. A planner run on generated pictures alone can test model behavior without desktop access.

If a prompt appears, leave it to the operator. Record which test could not proceed. Never reset permissions, change a privacy database, weaken a code requirement or use a different program’s access to make an unapproved app look authorized.

## Keeping two local copies distinct

Use `./build.sh --local` to produce `build/FRIDAY Local.app` with the independent identifier `org.takeoff.desktop.friday.local`. This is a regular app with its own settings and grants. It keeps the release app and earlier Takeoff development copies separate. Quit the current controller first. Review the exact new app before launching it or granting access. A new ad hoc build of FRIDAY Local can still require fresh approval. Use consistent signing for updates that need to retain access.
