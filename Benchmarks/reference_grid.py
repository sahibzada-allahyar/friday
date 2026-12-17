#!/usr/bin/env python3
"""Measure grid *changes* in the 1080p official Skydive evaluation clip.
Only Python stdlib, ffmpeg and ffprobe are required. No model or network.
Usage: python3 Benchmarks/reference_grid.py "../Videos/Official/skydive-eval [1255220650].mp4"
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
from statistics import mean
from subprocess import check_output, Popen, PIPE


def summarize(frames: list[tuple[int, int]]) -> dict:
    intervals = [(f2 - f1) / 60 * 1000 for (f1, _), (f2, _) in zip(frames, frames[1:])]
    ordered = sorted(intervals)
    if not intervals:
        raise ValueError('Target detection failed')
    return {
        'visible_changes': len(intervals),
        'first_change_ms': round(intervals[0], 2),
        'mean_interval_ms': round(mean(intervals), 2),
        'p50_interval_ms': round(ordered[math.ceil(len(ordered) * 0.5) - 1], 2),
        'p95_interval_ms': round(ordered[math.ceil(len(ordered) * 0.95) - 1], 2)
    }


def measure(path: Path, events: bool) -> dict:
    stream = json.loads(check_output([
        'ffprobe', '-loglevel', 'error', '-select_streams', 'v:0',
        '-show_entries', 'stream=width,height,r_frame_rate', '-of', 'json', str(path)
    ]))['streams'][0]
    if (stream['width'], stream['height'], stream['r_frame_rate']) != (1920, 1080, '60/1'):
        raise ValueError('Use the 1920 × 1080, 60 fps video. Sampling geometry is fixed.')
    kinds = ('chatgpt', 'default', 'fastest')
    # Original square bounds are approximately 558 px wide, top-left (69 + 612*k, 233).
    # Area downsampling to 1/6 suppresses gridlines and cursor highlights.
    offsets = [[3 * (320 * int((233 + (row + .5) * 558 / 16) / 6) +
                     int((69 + lane * 612 + (col + .5) * 558 / 16) / 6))
                for row in range(16) for col in range(16)] for lane in range(3)]
    traces = [[] for _ in kinds]
    ambiguous = [0] * 3
    with Popen(['ffmpeg', '-nostdin', '-loglevel', 'error', '-i', str(path),
                '-t', '60', '-vf', 'scale=320:180:flags=area', '-pix_fmt', 'rgb24',
                '-f', 'rawvideo', 'pipe:1'], stdout=PIPE) as proc:
        count = 0
        while frame := proc.stdout.read(320 * 180 * 3):
            for lane, indices in enumerate(offsets):
                cells = [cell for cell, p in enumerate(indices)
                         if frame[p + 2] > 155 and frame[p + 2] - frame[p] > 100]
                if len(cells) != 1:
                    ambiguous[lane] += 1
                    continue
                trace = traces[lane]
                if not trace or trace[-1][1] != cells[0]:
                    trace.append((count, cells[0]))
            count += 1
        if proc.wait() or count != 3600:
            raise ValueError(f'Unexpected decode result with {count} frames')
    result = {'sha256': hashlib.sha256(path.read_bytes()).hexdigest(), 'frames': count}
    for lane, kind in enumerate(kinds):
        result[kind] = {**summarize(traces[lane]), 'ambiguous_frames': ambiguous[lane]}
        if events:
            result[kind]['frame_and_zero_based_cell'] = traces[lane]
    return result


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('clip', type=Path)
    cli.add_argument('--events', action='store_true', help='Include detected cell transitions')
    args = cli.parse_args()
    print(json.dumps(measure(args.clip, args.events), indent=2))
