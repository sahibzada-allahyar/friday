#!/usr/bin/env python3
"""Generate mixed speech and direction cues for the file-only VoicePacing probe."""
import argparse
import json
from pathlib import Path
import random
import subprocess

rates = {'Karen': 179, 'Tessa': 191, 'Samantha': 178, 'Daniel': 190}
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('folder', type=Path)
parser.add_argument('--voices', nargs='+', choices=rates, default=list(rates))
parser.add_argument('--seed', type=int, default=774102)
parser.add_argument('--plans-only', action='store_true')
args = parser.parse_args()

if not args.plans_only:
    installed = subprocess.check_output(['/usr/bin/say', '-v', '?'], text=True).splitlines()
    for voice in args.voices:
        if not any(line.startswith(voice + ' ') for line in installed):
            parser.error('Missing installed voice ' + voice)

args.folder.mkdir(parents=True, exist_ok=False)
rng = random.Random(args.seed)
controls = ['the bus stop', 'do not stop', 'bus station', 'turn it up', 'downhill', 'the left side',
            'right here', 'leftward', 'the next stop', 'laptop', 'setup', 'upright']
rng.shuffle(controls)
plan = []
for i, (voice, rate) in enumerate(rates.items()):
    for j in range(2):
        words = ['up', 'left', 'right', 'down'] * 2
        rng.shuffle(words)
        for position, phrase in zip([1, 4, 8], rng.sample(controls, 3)):
            words.insert(position, phrase)
        words.append('stop')
        script = ' '.join(f'{word.capitalize()}. [[slnc {rng.randrange(499, 659)}]]'
                          for word in words) + ' [[slnc 600]]'
        # Selecting a subset must not change the schedule of any voice.
        if voice not in args.voices:
            continue
        name = f'v{i}{j}'
        if not args.plans_only:
            subprocess.run(['/usr/bin/say', '-v', voice, '-r', str(rate), '-o',
                            str(args.folder / (name + '.aiff')), script], check=True)
        expected = ['' if word in controls else word for word in words]
        plan.append(dict(name=name, voice=voice, rate=rate, script=script, expected=expected))

(args.folder / 'cases.json').write_text(json.dumps(plan, indent=2) + '\n')
