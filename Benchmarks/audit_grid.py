#!/usr/bin/env python3
"""Correlate independent AppKit timestamps with scenario logs using machine uptime."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import re
from statistics import median
import subprocess
import sys

sys.dont_write_bytecode = True
from score_grid import score


def lines(path):
    return [json.loads(line) for line in path.read_text().splitlines()]


def sounds(path):
    args = ['ffmpeg', '-nostdin', '-hide_banner', '-i', str(path),
            '-af', 'silencedetect=noise=-43dB:d=0.25', '-f', 'null', '-']
    raw = subprocess.run(args, capture_output=True, text=True, check=True).stderr
    starts = [0] + [float(t) * 1000 for t in re.findall(r'silence_end: ([0-9.]+)', raw)]
    ends = [float(t) * 1000 for t in re.findall(r'silence_start: ([0-9.]+)', raw)]
    return list(zip(starts, ends))


def audit(folder, audio):
    fixture = lines(folder / 'truth.jsonl')
    events = lines(folder / 'events.jsonl')
    data = score(folder / 'truth.jsonl')
    data['run'] = folder.name
    data['binary'] = (folder / 'binary.sha256').read_text().strip()
    data['fixture_delay_s'] = fixture[0]['delay_s']
    data['dispatch_count'] = sum(e['event'] == 'click' for e in events)
    data['first_draw_to_end_ms'] = fixture[-1]['elapsed_s'] * 1000
    data['errors'] = [e.get('reason', '') for e in events if e['event'] in ('error', 'scenario_failed')]
    hits = [e['uptime_s']*1000 for e in fixture if e['event'] == 'hit']
    draws = [e['uptime_s']*1000 for e in fixture if e['event'] == 'draw']
    dispatch = [e['uptime_ms'] for e in events if e['event'] == 'click']
    begin = draws[0]
    end = begin + fixture[-1]['elapsed_s'] * 1000
    ready = next(e['uptime_ms'] for e in events if e['event'] == 'scenario_ready')
    accepted = [e['uptime_ms'] for e in events if e['event'] == 'accepted']
    data['command_to_board_ready_ms'] = round(begin - accepted[0], 3)
    if hits:
        data['command_to_first_hit_ms'] = round(hits[0] - accepted[0], 3)
        data['last_hit_to_timer_ms'] = round(end - hits[-1], 3)
    data['actions_after_timer'] = sum(t > end for t in dispatch)
    data['errors_relative_to_timer_ms'] = [
        round(e['uptime_ms'] - end, 3) for e in events if e['event'] in ('error', 'scenario_failed')]
    signals = [e for e in events if e['event'] in ('stopped', 'takeover') and e.get('source') != 'hide']
    data['interruptions'] = []
    for s in signals:
        t = s['uptime_ms']
        restart = next((a for a in accepted if a > t), end)
        last = [a for a in dispatch if a <= t]
        arrivals = [a for a in hits if t < a < restart]
        data['interruptions'].append({
            'source': s.get('source', 'takeover'),
            'control_ms': round(t - ready, 3),
            'handler_ms': round(s['cancel_ms'], 3) if 'cancel_ms' in s else None,
            'last_dispatch_minus_control_ms': round(last[-1] - t, 3) if last else None,
            'ms_observed_until_restart_or_timer': round(restart - t, 3),
            'post_control_dispatches': sum(t < a < restart for a in dispatch),
            'post_control_arrivals_ms': [round(a - t, 3) for a in arrivals]
        })
    # Correlate events visible in Takeoff's global monitor with posts to the fixture itself.
    if (folder / 'input.jsonl').exists():
        raw = lines(folder / 'input.jsonl')
        data['probes'] = []
        for p in raw:
            if p['event'] not in ('post', 'skipped'):
                continue
            t, key = p['uptime_ms'], p['kind']
            received = next((e for e in raw if e['event'] == 'received' and e['kind'] == key
                             and 0 <= e['uptime_ms'] - t < 250), None)
            seen = next((e for e in events if e['event'] in ('stopped', 'escape_once', 'takeover')
                         and 0 <= e['uptime_ms'] - t < 250), None)
            data['probes'].append({
                'kind': key, 'sent': p['event'] == 'post', 'fixture_received': bool(received),
                'time_ms': round(t - ready, 3), 'handler': seen['event'] if seen else None,
                'post_to_app_ms': round(seen['uptime_ms'] - t, 3) if seen else None,
                'hits_250_to_750_ms_later': sum(t + 250 <= a < t + 750 for a in hits)
            })
    speed_changes = [e['uptime_ms'] for e in events if e['event'] == 'speed']
    if speed_changes:
        data['pace_phases'] = []
        marks = [begin] + speed_changes + [signals[0]['uptime_ms'] if signals else end]
        for a, b in zip(marks, marks[1:]):
            selected = [h for h in hits if a <= h < b]
            intervals = [v-u for u, v in zip(selected, selected[1:])]
            data['pace_phases'].append({
                'from_scenario_ms': round(a - ready, 3), 'hits': len(selected),
                'median_hit_interval_ms': round(median(intervals), 3) if intervals else None
            })
    # The listening log follows replay scheduling and approximates audio time zero.
    if audio and any(e.get('status') == 'Listening to replay' for e in events):
        start = next(e['uptime_ms'] for e in events if e.get('status') == 'Listening to replay')
        data['speech_file_sha256'] = hashlib.sha256(audio.read_bytes()).hexdigest()
        data['speech'] = []
        for left, right in sounds(audio):
            a, b = start + left, start + right
            action = next((e for e in events if e['event'] in ('speed', 'stopped')
                           and a <= e['uptime_ms'] < b + 1000 and e.get('source') != 'hide'
                           and any(m['event'] == 'transcript' and 0 <= e['uptime_ms'] - m['uptime_ms'] < 65
                                   for m in events)), None)
            data['speech'].append({
                'audio_start_ms': round(left, 3), 'audio_end_ms': round(right, 3),
                'hits_during_phrase': sum(a <= h <= b for h in hits),
                'event': action['event'] if action else None,
                'acoustic_end_to_control_ms': round(action['uptime_ms'] - b, 3) if action else None,
                'hits_after_acoustic_end_to_control': sum(b < h < action['uptime_ms'] for h in hits) if action else None
            })
    return data


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('runs', type=Path, nargs='+')
    cli.add_argument('--audio', type=Path)
    options = cli.parse_args()
    print(json.dumps([audit(run, options.audio) for run in options.runs], indent=2, allow_nan=False))
