#!/usr/bin/env python3
"""Reproduce timing observations on the English OpenAI launch movie, ID suIHOhNhgao.

Needs Python 3, NumPy, ffmpeg and ffprobe. No network or accounts.
The signal detectors and human-read board checkpoints are specific to this movie.
Use --proof NEW_DIRECTORY for frames to check by eye.
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
from statistics import mean, median
import subprocess

import numpy as np


# Manual readings at stable points on either side of the request to accelerate.
# Each entry gives time in seconds, score, and the nonempty tiles in reading order.
CHECKPOINTS = [
    (177.70, 32, [2, 2, 4, 2, 8, 8]),
    (184.50, 188, [4, 8, 2, 2, 16, 32]),
    (192.45, 728, [2, 8, 32, 8, 8, 32, 64, 32]),
]


def checkpoint(t, score, values):
    # A v tile made entirely from 2s would have accumulated v * (log2(v)-1)
    # score on the way. Each 4 that instead spawned skips one 4-point merge.
    potential = sum(v * (v.bit_length() - 2) for v in values)
    fours, remainder = divmod(potential - score, 4)
    if remainder or fours < 0:
        raise ValueError('Inconsistent tile and score readings')
    spawns = sum(values) // 2 - fours
    return dict(t=t, score=score, tiles=values, inferred_spawns=spawns,
                inferred_four_spawns=fours)


def rates():
    values = [checkpoint(*row) for row in CHECKPOINTS]
    segments = []
    for a, b in [(0, 1), (1, 2), (0, 2)]:
        left, right = values[a], values[b]
        n = right['inferred_spawns'] - left['inferred_spawns']
        seconds = right['t'] - left['t']
        segments.append(dict(start=left['t'], end=right['t'], valid_moves=n,
                             moves_per_second=round(n / seconds, 3)))
    return dict(manual_checkpoints=values, inferred_segments=segments)


def media(path, stream):
    info = subprocess.check_output([
        'ffprobe', '-v', 'error', '-select_streams', stream,
        '-show_entries', 'stream=width,height,codec_name,r_frame_rate,start_time,duration',
        '-of', 'json', str(path)])
    digest = sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1 << 20), b''):
            digest.update(chunk)
    return dict(sha256=digest.hexdigest(), stream=json.loads(info)['streams'][0])


def frames(path, start, stop, box):
    x, y, w, h = box
    args = ['ffmpeg', '-hide_banner', '-nostats', '-nostdin', '-ss', str(start),
            '-t', str(stop - start), '-copyts', '-i', str(path), '-an',
            '-vf', f'scale=854:480,crop={w}:{h}:{x}:{y},showinfo',
            '-fps_mode', 'passthrough', '-pix_fmt', 'rgb24', '-f', 'rawvideo', 'pipe:1']
    p = subprocess.run(args, capture_output=True, check=True)
    times = np.array([float(v) for v in re.findall(rb'\bpts_time:\s*([\d.]+)', p.stderr)])
    pixels = np.frombuffer(p.stdout, np.uint8).reshape(-1, h, w, 3)
    if len(times) != len(pixels) or len(times) < 2:
        raise ValueError(f'Cannot pair frames with timestamps at {start}s')
    if np.max(np.diff(times)) > 0.040:
        raise ValueError(f'Unexpected gap in footage at {start}s')
    return times, pixels.astype(np.int16)


def first(t, mask):
    hits = np.flatnonzero(mask)
    if not len(hits):
        raise ValueError(f'No visual transition near {t[0]}s. Check the source encoding.')
    return round(float(t[hits[0]]), 4)


def transitions(video):
    t, pixels = frames(video, 164.5, 174.3, (438, 146, 126, 124))
    count = (np.abs(np.diff(pixels, axis=0)).max(axis=3) > 25).sum(axis=(1, 2))
    active = t[1:][count > 300]
    onsets = active[np.r_[True, np.diff(active) > 0.24]]
    if len(onsets) != 10:
        raise ValueError(f'Found {len(onsets)} board transitions, need 10. Inspect frames.')

    results = {}
    for title, start, end, box, signal, limit in [
        ('reply_dot', 134, 135.5, (406, 102, 380, 122), 'dark', 42),
        ('red_ink', 137.9, 139.6, (406, 102, 380, 122), 'red', 30),
        ('enlarged_text', 141.0, 143.0, (406, 102, 380, 122), 'dark', 3500),
        ('cleared', 145.0, 146.5, (406, 102, 380, 122), 'no_dark', 20),
        ('browser', 208, 209, (304, 140, 380, 158), 'change', 35000),
        ('compose', 210.4, 211.4, (534, 342, 68, 28), 'blue', 450),
        ('send_review', 278.5, 279.5, (574, 326, 84, 16), 'dark', 200),
        ('review_closed', 280, 281, (574, 326, 84, 16), 'no_dark', 80),
        ('draft_closed', 281, 282, (534, 342, 68, 28), 'no_blue', 100),
        ('window_closed', 192.3, 192.9, (438, 146, 126, 124), 'change', 12000),
        ('voice_badge_fading', 658.4, 659.4, (474, 56, 48, 36), 'no_blue', 80)
    ]:
        t, p = frames(video, start, end, box)
        if signal == 'change':
            values = (np.abs(np.diff(p, axis=0)).max(axis=3) > 25).sum(axis=(1, 2))
            t = t[1:]
        elif signal.endswith('dark'):
            values = (p.max(axis=3) < 65).sum(axis=(1, 2))
        elif signal.endswith('blue'):
            values = ((p[..., 2] > 130) & (p[..., 2] > 1.5 * p[..., 0])).sum(axis=(1, 2))
        elif signal == 'red':
            values = ((p[..., 0] > 100) & (p[..., 0] > 1.5 * p[..., 2]) &
                      (p[..., 0] > 1.5 * p[..., 1])).sum(axis=(1, 2))
        results[title] = first(t, values < limit if signal.startswith('no_') else values > limit)
    return [round(float(t), 4) for t in onsets], results


def levels(audio):
    data = subprocess.check_output([
        'ffmpeg', '-v', 'error', '-nostdin', '-i', str(audio), '-t', '661',
        '-vn', '-ac', '1', '-ar', '16000', '-f', 's16le', 'pipe:1'])
    signal = np.frombuffer(data, '<i2').astype(np.float32) / 32768
    if len(signal) < 660 * 16000:
        raise ValueError('Audio ends before the last event. Use the full English track.')
    bins = signal[:len(signal) // 160 * 160].reshape(-1, 160)
    return 10 * np.log10(np.mean(bins ** 2, axis=1) + 1e-12)


def timings(level, db, onsets, events):
    def bounds(start, end):
        offset = round(start * 100)
        hits = np.flatnonzero(level[offset:round(end * 100)] >= db)
        if not len(hits):
            raise ValueError(f'No voice energy near {start}s')
        return (offset + int(hits[0])) / 100, (offset + int(hits[-1]) + 1) / 100

    # Word windows identified by listening to the broadcast. The fifth instruction
    # has no possible left shift. The final word follows an abandoned syllable.
    utterances = [
        ('left', 164.7, 165.4), ('down', 165.7, 166.5), ('left', 166.5, 167.2),
        ('up', 167.2, 167.75), ('left', 167.8, 168.6), ('down', 168.6, 169.5),
        ('right', 169.6, 170.3), ('up', 170.4, 171.1), ('left', 171.4, 172.1),
        ('down', 172.1, 172.9), ('right', 173.58, 174.2)
    ]
    board = []
    visible = iter(onsets)
    for index, (word, t0, t1) in enumerate(utterances):
        start, end = bounds(t0, t1)
        onset = None if index == 4 else next(visible)
        delta = round(1000 * (onset - end)) if onset is not None else None
        board.append(dict(word=word, start=start, end=end, motion=onset, delta_ms=delta))
    delays = [b['delta_ms'] for b in board if b['delta_ms'] is not None]
    interactions = {}
    for key, a, b in [
        ('reply_dot', 133.3, 135.0), ('red_ink', 136, 138.1),
        ('enlarged_text', 139.8, 141.2), ('cleared', 144.9, 145.75),
        ('browser', 207.7, 211.4), ('compose', 207.7, 211.4),
        ('send_review', 278, 278.9), ('review_closed', 279.7, 281.21),
        ('draft_closed', 279.7, 281.21), ('window_closed', 191.1, 192.4),
        ('voice_badge_fading', 658.13, 660.1)
    ]:
        start, end = bounds(a, b)
        interactions[key] = dict(start=start, end=end, response=events[key],
                                 delta_ms=round(1000 * (events[key] - end)))
    return dict(dbfs=db, speech_to_board=board, median_delta_ms=median(delays),
                mean_delta_ms=round(mean(delays), 2), speech_to_other=interactions)


def proof(video, destination, onsets, events):
    destination.mkdir(parents=True, exist_ok=False)
    def save(filename, ts):
        subprocess.run(['ffmpeg', '-v', 'error', '-nostdin', '-ss', f'{ts:.5f}',
                        '-i', str(video), '-frames:v', '1', '-update', '1',
                        str(destination / filename)], check=True)
    for at, _, _ in CHECKPOINTS:
        save(f'board-{at:.2f}.png', at)
    for i, at in enumerate(onsets):
        save(f'move-{i+1:02d}-{at:.3f}.png', at + .21)
    for name, at in events.items():
        save(name + '-before.png', at - .055)
        save(name + '-after.png', at + .11)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('video', type=Path)
    cli.add_argument('--audio', type=Path, help='Optional separate English audio track')
    cli.add_argument('--proof', type=Path, help='Save diagnostic frames to a new directory')
    args = cli.parse_args()
    v, a = args.video, args.audio or args.video
    visual, detections = transitions(v)
    volume = levels(a)
    if args.proof:
        proof(v, args.proof, visual, detections)
    report = dict(youtube_id='suIHOhNhgao', video=media(v, 'v:0'), audio=media(a, 'a:0'),
                  measurements=timings(volume, -40, visual, detections),
                  sensitivity_median_ms={str(th): timings(volume, th, visual, detections)['median_delta_ms']
                                         for th in [-35, -45]},
                  board=rates())
    print(json.dumps(report, indent=2))
