#!/usr/bin/env python3
"""Locate visible state changes in the official 4K Photoshop clip. Requires ffmpeg."""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
from subprocess import Popen, PIPE


def pixels(frame: bytes, left, top, right, bottom):
    for row in range(top, bottom):
        first = (544 * row + left) * 3
        end = (544 * row + right) * 3
        for p in range(first, end, 3):
            yield frame[p], frame[p + 1], frame[p + 2]


def measure(clip: Path) -> dict:
    turns = [{}, {}]
    with Popen(['ffmpeg', '-nostdin', '-loglevel', 'error', '-i', str(clip),
                '-vf', 'scale=544:306:flags=area,format=rgb24',
                '-f', 'rawvideo', 'pipe:1'], stdout=PIPE) as proc:
        i = -1
        while frame := proc.stdout.read(544 * 306 * 3):
            i += 1
            if not (190 <= i < 452 or 605 <= i < 870):
                continue
            first = i < 452
            events = turns[0 if first else 1]
            if 'blurred_prompt' not in events:
                if sum(max(c) < 130 for c in pixels(frame, 75, 28, 344, 42)) < 10:
                    events['blurred_prompt'] = i
            elif 'stop_visible' not in events:
                if sum(max(c) < 130 for c in pixels(frame, 355, 25, 376, 45)) > 150:
                    events['stop_visible'] = i
            elif 'dot' not in events or 'early_text' not in events:
                if first and 'dot' not in events:
                    n = sum(min(c) > 213 for c in pixels(frame, 100, 126, 123, 150))
                else:
                    colors = pixels(frame, 100, 118, 400, 173)
                    n = (sum(min(c) > 213 for c in colors) if first else
                         sum(g - r > 90 and g - b > 50 for r, g, b in colors))
                if n > 100:
                    events.setdefault('dot', i)
                if n > (2800 if first else 1400):
                    events['early_text'] = i
            elif 'arrow_begins' not in events:
                colors = pixels(frame, 47, 140, 83, 184)
                n = (sum(min(c) > 213 for c in colors) if first else
                     sum(g - r > 90 and g - b > 50 for r, g, b in colors))
                if n > 12:
                    events['arrow_begins'] = i
            elif 'stop_fading' not in events:
                if sum(max(c) < 130 for c in pixels(frame, 355, 25, 376, 45)) < 100:
                    events['stop_fading'] = i
        if proc.wait() or i + 1 != 930 or any(len(t) != 6 for t in turns):
            raise ValueError('Expected 930 frames and two complete turns. Verify clip version.')
    return {
        'sha256': sha256(clip.read_bytes()).hexdigest(),
        'turns': [
            {'frame_0_based': t, 'from_blur_ms': {
                name: round((frame - t['blurred_prompt']) * 1000 / 60, 2)
                for name, frame in t.items()}} for t in turns]
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('clip', type=Path)
    args = parser.parse_args()
    print(json.dumps(measure(args.clip), indent=2))
