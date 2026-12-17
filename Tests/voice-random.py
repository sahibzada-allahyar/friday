#!/usr/bin/env python3
"""Generate seeded direction and negative controls for VoiceProbe. Files only."""
import argparse
import json
from pathlib import Path
import random
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('folder', type=Path)
parser.add_argument('--seed', type=int, default=817)
parser.add_argument('--voice', default='Samantha')
parser.add_argument('--challenge', action='store_true',
                    help='Also test repeated directions, compound words, sentence prefixes and negations.')
args = parser.parse_args()
available = subprocess.check_output(['/usr/bin/say', '-v', '?'], text=True)
if not any(row.startswith(args.voice + ' ') for row in available.splitlines()):
    parser.error('Use an installed English system voice.')
args.folder.mkdir(parents=True, exist_ok=False)
rng = random.Random(args.seed)
plan = []


def emit(name, rate, words, expected):
    script = ' '.join(f'{word.capitalize()}. [[slnc {rng.randrange(320, 470)}]]' for word in words)
    path = args.folder / (name + '.aiff')
    subprocess.run(['/usr/bin/say', '-v', args.voice, '-r', str(rate), '-o',
                    str(path), script + ' [[slnc 500]]'], check=True)
    plan.append(dict(name=name, expected=expected, rate=rate, script=script, voice=args.voice))


for i, rate in enumerate([164, 180, 196, 176]):
    words = ['right', 'left', 'down', 'up'] * 2 if i != 3 else [
        'done', 'cup', 'round', 'lift', 'red', 'blue', 'off', 'do not stop']
    rng.shuffle(words)
    expected = list(words) if i != 3 else [''] * len(words)
    if i != 3:
        words.append('stop')
        expected.append('stop')
    emit(f'trial-{i+1}', rate, words, expected)

if args.challenge:
    directions = ['up', 'right', 'left', 'down']
    rng.shuffle(directions)
    repeated = [word for word in directions for _ in range(2)] + ['stop']
    emit('repeated', 178, repeated, repeated)
    controls = [
        (164, ['down the street', 'left my phone here', 'right by the door', 'up on a shelf',
               'right now is fine', 'up to you']),
        (190, ['upstairs', 'downstairs', 'leftovers', 'rightly', 'upper', 'downward',
               'stopwatch', 'rightward']),
        (160, ['do not go up', 'do not stop', 'do not pause', 'do not cancel',
               'no need to stop', 'it is not right']),
    ]
    for i, (rate, phrases) in enumerate(controls):
        rng.shuffle(phrases)
        emit(f'ordinary-{i+1}', rate, phrases, [''] * len(phrases))

(args.folder / 'cases.json').write_text(json.dumps(plan, indent=2) + '\n')
