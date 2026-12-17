# Reflex

A small AppKit app for testing moving targets. The yellow dot is a button. Every press moves it to a random spot at least 30% of the screen width from the last one. The game has no connection to FRIDAY and never tells it where to click.

## Run it

1. [Build FRIDAY](../../README.md#build-and-run). Check that this copy has screen capture and desktop control. Leave the microphone and OpenRouter off. Keep other controllers closed.
2. Use one clear display of at least 900 × 600 points. Close unrelated work. From the repository root, run the commands below.
3. Reflex fills the display and temporarily hides the menu bar and Dock. With Reflex in front, open the typing field on FRIDAY’s bar. Submit `Track the yellow dot for 8 seconds` once. Keep your hands off the mouse and keyboard.
4. Read the hit count in the game. **Stop** on the bar or two presses of Escape within one second interrupt tracking. Reflex exits after 35 seconds.

```sh
mkdir -p build
swiftc Benchmarks/Reflex/Reflex.swift -o build/Reflex
./build/Reflex
```

## What counts

Each button action increments the score and prints a count and monotonic timestamp to the terminal. A human click also counts. The rate on screen divides the intervals between hits by the elapsed time from the first hit to the last. It excludes startup and idle time.

The [README clip](../../Docs/Media/reflex.gif) shows one eight-second tracking command at normal speed. The test driver submitted the text through the bar. FRIDAY located the dot from screen images and directed the clicks. The game counted 38 hits. Display scaling, timing, pacing and competing colors can all change that number. This measures local tracking on a single target. It says nothing about speech recognition or model latency.

To test interruption, start a fresh round and press **Stop** mid-run. Watch the game count for late clicks. Report the display size, the command, the count at Stop and the final count. Include failed runs.

[Command parser](../../Sources/Core.swift) · [Input and tracking loop](../../Sources/Drive.swift) · [Game source](Reflex.swift)
