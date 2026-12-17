#!/usr/bin/env python3
"""Validate Takeoff Grid JSONL and recompute reactions and target-to-target intervals."""
from __future__ import annotations

import argparse
import json
from math import ceil, isclose, isfinite
from pathlib import Path
from statistics import mean, median


def check(ok: bool, error: str):
    if not ok:
        raise ValueError(error)


def summary(values: list[float]) -> dict:
    if not values:
        return {}
    ordered = sorted(values)
    return {
        'first': round(values[0], 3),
        'mean': round(mean(values), 3),
        'p50': round(ordered[ceil(.50 * len(values)) - 1], 3),
        'p95': round(ordered[ceil(.95 * len(values)) - 1], 3),
        'max': round(ordered[-1], 3)
    }


def score(path: Path) -> dict:
    records = [json.loads(line) for line in path.read_text().splitlines()]
    meta, *events, result = records
    check(meta['event'] == 'ready' and result['event'] == 'summary', 'Missing metadata')
    side = meta['side_pt']
    check(side >= 160 and side % 16 == 0, 'Unexpected grid dimensions')
    elapsed = result['elapsed_s']
    check(0 <= elapsed <= meta['duration_s'], 'Invalid elapsed time')
    hits, misses, draws, intervals = [], 0, [], []
    current = None
    last_ms = 0
    last_uptime = 0
    for row in events:
        t = row['t_ms']
        check(isfinite(t) and last_ms <= t, 'Non-monotonic timestamp')
        check(isfinite(row['uptime_s']) and row['uptime_s'] >= last_uptime, 'Invalid uptime')
        last_ms = t
        last_uptime = row['uptime_s']
        check(row['index'] == len(hits), 'Unexpected target index')
        coord = (row['col'], row['row'])
        check(all(0 <= n < 16 for n in coord), 'Point outside board')
        if row['event'] == 'draw':
            check(current is None, 'Target changed before a hit')
            if draws:
                check(draws[-1] != coord, 'Target repeated immediately')
                intervals.append(t - since)
            else:
                check(t == 0, 'Start timestamp inconsistent')
                began = row['uptime_s']
            current = coord
            draws.append(coord)
            since = t
        else:
            check(t < elapsed * 1000, 'Late click')
            check(current is not None, 'Click without a target')
            actual = tuple(int(row[key] // (side / 16)) for key in ('x_pt', 'y_pt'))
            check(coord == actual, 'Click coordinates do not match cell')
            check(isclose(row['reaction_ms'], t - since, abs_tol=.001), 'Bad reaction time')
            if row['event'] == 'hit':
                check(coord == current, 'Incorrect hit')
                hits.append(t - since)
                current = None
            else:
                check(row['event'] == 'miss' and coord != current, 'Incorrect miss')
                misses += 1
        check(isclose(t, (row['uptime_s'] - began) * 1000, abs_tol=.001), 'Inconsistent clocks')
    check(len(hits) == result['hits'] and misses == result['misses'], 'Summary count mismatch')
    check(len(draws) == len(hits) + 1, 'Incomplete visual history')
    if hits:
        check(isclose(mean(hits), result['mean_reaction_ms'], abs_tol=.001), 'Bad average')
    cpm = 60 * len(hits) / elapsed if elapsed else 0
    check(isclose(cpm, result['clicks_per_minute'], abs_tol=.001), 'Bad throughput')
    complete = result['reason'] == 'timer' and elapsed == meta['duration_s'] == 60
    data = {
        'file': path.name, 'full_minute': complete, 'elapsed_s': elapsed, 'hits': len(hits),
        'misses_inside_view': misses, 'early_clicks': result['early_clicks'],
        'hits_per_minute': round(cpm, 4), 'reaction_ms': summary(hits),
        'interval_ms': summary(intervals)
    }
    if complete:
        for name, count, ms in (('default', 210, 276), ('fastest', 322, 178)):
            data[name] = {
                'hit_delta': len(hits) - count,
                'mean_reaction_delta_ms': round(mean(hits) - ms, 3) if hits else None,
                'meets_both_numbers': len(hits) >= count and mean(hits) <= ms
            }
    return data


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('logs', nargs='+', type=Path)
    args = parser.parse_args()
    runs = [score(path) for path in args.logs]
    report = {'runs': runs}
    if len(runs) > 1 and all(run['full_minute'] for run in runs):
        report['median_hits'] = median(run['hits'] for run in runs)
        if all(run['hits'] for run in runs):
            report['median_of_means_ms'] = median(run['reaction_ms']['mean'] for run in runs)
    print(json.dumps(report, indent=2, allow_nan=False))
