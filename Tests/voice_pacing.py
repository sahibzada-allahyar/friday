#!/usr/bin/env python3
"""Summarize VoicePacing reports from the same synthetic case plan. No audio access."""
import argparse
from collections import Counter
from functools import lru_cache
import json
import math
from pathlib import Path
import statistics


def matches(goals, events):
    """Preserve order, maximize matches, then minimize distance to the core end."""
    @lru_cache(None)
    def best(i, j):
        if i == len(goals) or j == len(events):
            return 0, 0, ()
        choice = max(best(i + 1, j), best(i, j + 1))
        word, start, end = goals[i]
        observed, time = events[j]
        if word == observed and time >= (start if word == 'stop' else end):
            n, cost, rest = best(i + 1, j + 1)
            choice = max(choice, (n + 1, cost - abs(time - end), ((word, time - end),) + rest))
        return choice
    return best(0, 0)[2]


def latency(values):
    if not values:
        return []
    return [round(statistics.median(values), 1), round(sorted(values)[math.ceil(0.95 * len(values)) - 1], 1)]


def score(plan, path):
    rows = [json.loads(line) for line in path.read_text().splitlines()]
    if not rows or len(rows) != sum(len(item['expected']) for item in plan):
        raise ValueError('Missing or extra cue rows')
    gap = rows[0]['gap_ms']
    if not isinstance(gap, int) or not 80 <= gap <= 800:
        raise ValueError('Invalid gap')
    counts = Counter()
    delays = {'directions': [], 'stops': []}
    strict = {'directions': [], 'stops': []}
    i = 0
    for item in plan:
        complete, previous = True, None
        goals, events = [], []
        for n, goal in enumerate(item['expected'], 1):
            row = rows[i]
            i += 1
            if (row['case'], row['cue'], row['goal'], row['gap_ms']) != (item['name'], n, goal, gap):
                raise ValueError('Plan or gap mismatch')
            start, end = row['start_ms'], row['end_ms']
            core = row['core_end_ms']
            if not 0 <= start <= row['core_start_ms'] < core <= end:
                raise ValueError('Invalid sound interval')
            # The probe accepts sample rates down to 8 kHz. Rounding a requested
            # gap to the nearest sample can change it by up to 0.0625 ms.
            if previous is None and abs(start - 200) > 0.07:
                raise ValueError('Inconsistent lead-in')
            if previous is not None and abs(start - previous - gap) > 0.07:
                raise ValueError('Unexpected measured gap')
            previous = end
            seen, offsets, edge = row['observed'], row['after_core_ms'], row['after_end_ms']
            if len(seen) != len(offsets) or len(edge) != len(seen):
                raise ValueError('Missing callback timing')
            for word, d, e in zip(seen, offsets, edge):
                if not abs(core + d - end - e) < 0.001:
                    raise ValueError('Inconsistent callback timing')
                time = core + d
                if n > 1 and time < start or events and events[-1][1] > time:
                    raise ValueError('Invalid callback time or order')
                if n < len(item['expected']) and time >= rows[i]['start_ms']:
                    raise ValueError('Late callback assigned to wrong cue')
                events.append((word, time))
            if goal:
                goals.append((goal, start, core))
            earliest = start - core if goal == 'stop' else 0
            passed = seen == ([goal] if goal else []) and all(t >= earliest for t in offsets)
            if passed != row['passed']:
                raise ValueError('Invalid strict cue result')
            group = 'negatives' if not goal else ('stops' if goal == 'stop' else 'directions')
            counts[group] += 1
            counts['strict_' + group] += int(passed)
            if passed and goal:
                strict[group].append(offsets[0])
            complete = complete and passed
        exact = [event[0] for event in events] == [g[0] for g in goals]
        if any(r['order'] != exact for r in rows[i-len(item['expected']):i]):
            raise ValueError('Inconsistent overall order')
        pairs = matches(goals, events)
        counts['unmatched_callbacks'] += len(events) - len(pairs)
        counts['positive_files'] += int(bool(goals))
        counts['complete_positive_files'] += int(bool(goals) and complete)
        for word, delay in pairs:
            delays['stops' if word == 'stop' else 'directions'].append(delay)
    return dict(counts, gap_ms=gap, ordered={k: len(v) for k, v in delays.items()},
                ordered_core_ms_median_p95={k: latency(v) for k, v in delays.items()},
                strict_core_ms_median_p95={k: latency(v) for k, v in strict.items()})


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('plan', type=Path, help='voice-random cases.json file')
    parser.add_argument('reports', type=Path, nargs='+')
    args = parser.parse_args()
    plan = json.loads(args.plan.read_text())
    for report in args.reports:
        print(json.dumps(score(plan, report), sort_keys=True))
