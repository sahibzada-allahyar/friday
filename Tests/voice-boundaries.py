#!/usr/bin/env python3
"""Generate two deterministic file-only challenges for VoicePacing."""
import argparse
import json
from pathlib import Path
import random
import shutil
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('folder', type=Path)
parser.add_argument('--plans-only', action='store_true', help='Write test plans without audio.')
args = parser.parse_args()
voices = ['Samantha', 'Daniel', 'Moira', 'Rishi']
if not args.plans_only:
    available = subprocess.check_output(['/usr/bin/say', '-v', '?'], text=True).splitlines()
    for voice in voices:
        if not any(row.startswith(voice + ' ') for row in available):
            parser.error('Missing installed system voice ' + voice)
args.folder.mkdir(parents=True, exist_ok=False)


def generate(name, seed, controls_only):
    folder = args.folder / name
    folder.mkdir()
    rng = random.Random(seed)
    plan = []

    def emit(label, rate, words, positive=False):
        script = ' '.join(f'{word.capitalize()}. [[slnc {rng.randrange(395, 557)}]]'
                          for word in words) + ' [[slnc 600]]'
        if not args.plans_only:
            subprocess.run(['/usr/bin/say', '-v', voice, '-r', str(rate), '-o',
                            str(folder / (label + '.aiff')), script], check=True)
        expected = words if positive else [''] * len(words)
        plan.append(dict(name=label, voice=voice, rate=rate, script=script, expected=expected))

    for i, voice in enumerate(voices):
        if controls_only:
            prose = ['leftovers', 'uplink', 'downstairs', 'rightful', 'upper', 'upwards',
                     'upload', 'map', 'lap', 'it went up', 'down there', 'upside', 'unfit',
                     'app', 'next stop', 'do not cancel']
            rng.shuffle(prose)
            emit(f'p{i}', [178, 194, 158, 205][i], prose)
            continue
        rates = [(187, 205), (167, 156), (203, 166), (174, 190)][i]
        for j, rate in enumerate(rates):
            words = ['left', 'right', 'up', 'down'] * (2 if j == 0 else 1)
            rng.shuffle(words)
            if j == 1:
                words = [word for word in words for _ in range(2)]
            emit(f'd{i}{j}', rate, words + ['stop'], positive=True)
        for j, words in enumerate([
            ['download', 'uplift', 'leftover', 'rightly', 'upper', 'cup', 'step', 'done'],
            ['downward', 'upstairs', 'the bus stop', 'do not stop', 'right angle',
             'left side', 'stopwatch', 'up next'],
        ]):
            rng.shuffle(words)
            emit(f'n{i}{j}', [177, 197][j], words)
    (folder / 'cases.json').write_text(json.dumps(plan, indent=2) + '\n')
    if not controls_only:
        subset = args.folder / 'positive'
        subset.mkdir()
        items = [item for item in plan if all(item['expected'])]
        (subset / 'cases.json').write_text(json.dumps(items, indent=2) + '\n')
        if not args.plans_only:
            for item in items:
                source = folder / (item['name'] + '.aiff')
                shutil.copyfile(source, subset / source.name)


generate('mixed', 475628, False)
generate('controls', 22349579, True)
