#!/usr/bin/env python3
"""Create local file-only app-name, steering and dictation tests for VoiceProbe."""
import argparse
import json
from pathlib import Path
import random
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("folder", type=Path)
modes = parser.add_mutually_exclusive_group()
modes.add_argument("--pace", action="store_true", help="Check speed changes between single directions.")
modes.add_argument("--mixed", action="store_true", help="Check rapid controls and ordinary interruptions in four voices.")
modes.add_argument("--scope", action="store_true", help="Check task stops, microphone scope and near words.")
modes.add_argument("--transfer", action="store_true", help="Use different apps, voices and utterances.")
parser.add_argument("--seed", type=int)
args = parser.parse_args()
pair = [("Moira", 174), ("Rishi", 181)] if args.transfer else [("Samantha", 165), ("Daniel", 182)]
seed = args.seed if args.seed is not None else (411889 if args.transfer else 62261)
if args.scope:
    pair = [("Samantha", 138), ("Daniel", 168), ("Moira", 188),
            ("Rishi", 145), ("Rishi", 181), ("Tessa", 198)]
    seed = args.seed if args.seed is not None else 133097
if args.mixed:
    pair = [("Samantha", 172), ("Rishi", 196), ("Daniel", 183), ("Moira", 167)]
    seed = args.seed if args.seed is not None else 26783
if args.pace:
    pair = [("Samantha", 160), ("Daniel", 183), ("Tessa", 194)]
rng = random.Random(seed)
installed = subprocess.check_output(["/usr/bin/say", "-v", "?"], text=True).splitlines()
if not any(any(line.startswith(v + " ") for line in installed) for v, _ in pair):
    parser.error("No installed voices for this suite.")
args.folder.mkdir(parents=True, exist_ok=False)
cases = []


def emit(name, cues, *, rapid=False, negative=False):
    # Compute gaps even for absent voices so other files keep the same seed.
    lead, low, high, tail = (310, 465, 653, 700) if args.scope else (280, 550, 695, 650)
    if args.mixed:
        lead, low, high, tail = 200, 340, 480, 680
    script = f"[[slnc {lead}]] " + " ".join(
        f"{cue}. [[slnc {rng.randrange(low, high)}]]" for cue in cues
    ) + f" [[slnc {tail}]]"
    if args.pace:
        script = " [[slnc 550]] ".join(cue + "." for cue in cues) + " [[slnc 900]]"
    if not any(line.startswith(voice + " ") for line in installed):
        return
    path = args.folder / (name + ".aiff")
    subprocess.run(["/usr/bin/say", "-v", voice, "-r", str(rate), "-o", str(path), script], check=True)
    if path.stat().st_size <= 4096:
        parser.error("No synthetic speech produced.")
    expected = [cue.lower().replace("text edit", "textedit") for cue in cues]
    if negative:
        expected = [""] * len(cues)
    cases.append(dict(name=name, rapid=rapid, expected=expected, voice=voice, rate=rate, script=script))


for i, (voice, rate) in enumerate(pair, 2 if args.transfer else 0):
    if args.pace:
        emit(f"pace-{i}", ["Left", "Go faster", "Right", "Slow down", "Speed up", "Up", "Stop"], rapid=True)
        continue
    if args.mixed:
        sequences = [("sequence", ["Left", "Right", "Up", "Down"] * 2),
                     ("interruption", ["Stop listening", "Stop", "Stopwatch", "Stocking", "Cancellation",
                                       "Would you please stop now", "Do not stop", "Let it keep going", "Please cancel"]),
                     ("restricted", ["Stops", "Halted", "Cancelled", "Stopwatch", "Setback", "Right about now",
                                     "Do not stop", "Keep scrolling", "Upright", "Leftward"])]
        for group, cues in sequences:
            rng.shuffle(cues)
            if group == "sequence":
                cues.append("Stop")
            emit(f"{group}-{voice.lower()}", cues, rapid=group != "interruption", negative=group == "restricted")
        continue
    if args.scope:
        commands = ["Stop", "Please stop now", "Stop listening", "Stop listening please",
                    "Could you please stop listening", "Would you please stop", "Please cancel"]
        controls = ["Stopwatch", "Stopping", "Stocking", "Cancellation",
                    "Would you please stop the music", "Do not stop", "Keep scrolling"]
        for group, cues in [("commands", commands), ("controls", controls)]:
            rng.shuffle(cues)
            emit(f"phrase-{group}-{i}", cues)
        continue
    for op in ["Open", "Switch to"]:
        if args.transfer:
            names = ["Calendar", "Music", "Maps", "Numbers", "Keynote", "Weather"]
            rng.shuffle(names)
        else:
            names = ["Finder", "Safari", "Text Edit", "Preview", "Notes", "Slack", "Codex"]
        family = "app-next" if args.transfer else "app"
        emit(f"{family}-{op.split()[0].lower()}-{i}", [op + " " + app for app in names])
    if args.transfer:
        emit(f"next-edit-{i}", ["Type a new paragraph", "Make it smaller", "Now scroll up",
                                "Select the first word", "Keep scrolling", "Cancel"])
        emit(f"next-guide-{i}", ["Move to the left", "Scroll down slowly", "Continue the draft",
                                 "Change the title", "Open Maps actually open Music", "Stop listening"])
    else:
        emit(f"steer-{i}", ["Scroll down", "Scroll up", "Go faster", "Slower", "Move right",
                            "Move left", "Keep going", "Please stop"])
        emit(f"draft-{i}", ["Type a short note", "Type the new title", "Use bullets instead",
                            "Highlight the heading", "Make the text smaller", "Stop listening"])
        emit(f"clause-{i}", ["Open Safari actually switch to Preview", "Click the title and type a short note",
                             "Show me the heading then scroll down", "Open Notes and type the first paragraph"])

if not args.transfer and not args.scope and not args.mixed:
    cases.sort(key=lambda row: not row["name"].startswith("app-"))
(args.folder / "cases.json").write_text(json.dumps(cases, indent=2) + "\n")
