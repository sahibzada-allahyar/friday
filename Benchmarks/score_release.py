#!/usr/bin/env python3
"""Recompute all distribution trials and retain interrupted runs separately without interacting with the desktop."""
from __future__ import annotations
import argparse
import hashlib
import json
import plistlib
from math import ceil
from pathlib import Path
from statistics import mean, median
import sys
sys.dont_write_bytecode = True
from audit_grid import audit, lines


def aggregate(folder: Path, app: Path | None, prefix: str = 'release'):
    matrices = {}
    test_ids, fixture_ids = set(), set()
    for pace in ('balanced','fast'):
        reports = []
        pooled = []
        excluded = []
        for path in sorted(folder.glob(f'{prefix}-{pace}-[0-9]*')):
            if not (path / 'truth.jsonl').exists():
                continue
            r = audit(path, None)
            events = lines(path/'events.jsonl')
            trial = lines(path/'truth.jsonl')
            spec = json.loads((path/'scenario.json').read_text())
            test_ids.add(r['binary'])
            fixture_ids.add((path/'fixture.sha256').read_text().strip())
            r['fixture_ready_utc'] = trial[0]['utc']
            r['side_pt'] = trial[0]['side_pt']
            r['backing_scale'] = trial[0]['backing_scale']
            r['local_grid_only'] = (
                spec == {'pace': 1 if pace == 'balanced' else 2, 'duration': 62000,
                         'events': [{'at': 100, 'text': 'keep clicking the blue square for 65 seconds'}]}
                and not any(row['event'] in ('model_request','voice_status','transcript')
                            or row.get('listening') for row in events)
                and [row['op'] for row in events if row['event']=='action'] == ['track']
                and [row['source'] for row in events if row['event']=='accepted'] == ['typed']
                and trial[0]['window_title'] == 'Takeoff Grid'
            )
            start = next(e['uptime_s'] * 1000 for e in trial if e['event'] == 'draw')
            stop = start + 1000 * trial[-1]['elapsed_s']
            r['covered_full_minute'] = (r['full_minute']
                and any(e['event'] == 'action' and e['op'] == 'track' and e['uptime_ms'] < start for e in events)
                and any(e['event'] == 'scenario_end' and e['uptime_ms'] >= stop for e in events)
                and not any(e['event'] in ('error', 'stopped', 'takeover', 'tracking_end', 'scenario_failed')
                            and e['uptime_ms'] < stop for e in events))
            click_marks = [e['uptime_ms'] for e in events if e['event'] == 'click']
            native_hits = [t for t in trial if t['event'] == 'hit']
            r['dispatch_minus_hits'] = len(click_marks) - len(native_hits)
            # A board stops accepting events at exactly 60s. Retain unmatched sends
            # without treating them as successful, even if only milliseconds from expiry.
            if len(click_marks) > len(native_hits):
                r['extra_dispatches_relative_to_timer_ms'] = [
                    round(t-stop, 3) for t in click_marks[len(native_hits):]]
            if click_marks and native_hits:
                rel = [t['event_uptime_s'] * 1000 - stamp for t, stamp in zip(native_hits, click_marks)]
                delays = [(t['uptime_s'] - t['event_uptime_s']) * 1000 for t in native_hits]
                r['median_abs_event_to_log_ms'] = round(median(abs(d) for d in rel), 3)
                r['max_abs_event_to_log_ms'] = round(max(abs(d) for d in rel), 3)
                r['median_event_to_receipt_ms'] = round(median(delays), 3)
            r['matched_all_dispatches'] = r['hits'] == r['dispatch_count']
            r['all_clicks_verified'] = (
                r['matched_all_dispatches'] and not r['misses_inside_view'] and
                not r['early_clicks'] and not r['actions_after_timer'] and
                not r['interruptions'] and not any(t < 0 for t in r['errors_relative_to_timer_ms'])
            )
            if not r['covered_full_minute']:
                excluded.append(r)
                continue
            pooled.extend(row['reaction_ms'] for row in trial if row['event']=='hit')
            reports.append(r)
        if not reports or not pooled:
            raise SystemExit(f'Need a full {pace} run with hits under {folder}/{prefix}-{pace}-N. See Benchmarks/Grid.md.')
        ordered = sorted(pooled)
        matrices[pace] = {
            'runs': reports, 'interrupted': excluded,
            'all_attempt_hits': [q['hits'] for q in reports+excluded],
            'median_including_interruptions': median(q['hits'] for q in reports+excluded),
            'total_hits': len(pooled),
            'total_dispatched': sum(r['dispatch_count'] for r in reports),
            'in_view_misses': sum(r['misses_inside_view'] for r in reports),
            'post_expiry_clicks': sum(r['actions_after_timer'] for r in reports),
            'verified_all': all(r['all_clicks_verified'] and r['covered_full_minute']
                                and r['local_grid_only'] for r in reports),
            'median_hits_per_minute': median(r['hits'] for r in reports),
            'median_first_hit_ms': median(r['reaction_ms']['first'] for r in reports),
            'median_command_to_hit_ms': median(r['command_to_first_hit_ms'] for r in reports),
            'median_trial_mean_ms': median(r['reaction_ms']['mean'] for r in reports),
            'median_trial_p50_ms': median(r['reaction_ms']['p50'] for r in reports),
            'median_trial_p95_ms': median(r['reaction_ms']['p95'] for r in reports),
            'median_trial_interval_ms': median(r['interval_ms']['p50'] for r in reports),
            'median_trial_interval_p95_ms': median(r['interval_ms']['p95'] for r in reports),
            'pooled_mean_ms': round(mean(ordered), 3),
            'pooled_median_ms': round(median(ordered), 3),
            'pooled_p95_ms': round(ordered[ceil(len(ordered)*.95)-1], 3)
        }
    if len(test_ids) != 1 or len(fixture_ids) != 1:
        raise ValueError('A binary changed between runs. Report these conditions separately.')
    release_sha = test_ids.pop()
    if app:
        name = plistlib.loads((app/'Contents/Info.plist').read_bytes()).get('CFBundleExecutable')
        if name not in ('FRIDAY', 'Takeoff'):
            raise ValueError('Unexpected benchmark executable.')
        current = hashlib.sha256((app/'Contents/MacOS'/name).read_bytes()).hexdigest()
        if current != release_sha:
            raise ValueError('App binary does not match recorded release.')
    return {'binary_sha256': release_sha, 'fixture_sha256': fixture_ids.pop(), **matrices}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--evidence', type=Path, required=True, help='Directory containing the new grid trials')
    parser.add_argument('--app', type=Path, help='Optionally verify the delivered executable hash.')
    parser.add_argument('--prefix', choices=['release','current','b16','b17','b18'], default='release', help='Use b18 for distribution, b17 or b16 for prior trials, current for build 15 or release for the measurement baseline.')
    args = parser.parse_args()
    if not args.prefix or any(c not in '._-' and not c.isalnum() for c in args.prefix):
        parser.error('Use a simple directory prefix')
    print(json.dumps(aggregate(args.evidence, args.app, args.prefix), indent=2, allow_nan=False))
