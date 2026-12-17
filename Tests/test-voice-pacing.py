#!/usr/bin/env python3
"""Exercise the pacing report scorer with generated, silent timing records."""
import json
import tempfile
from copy import deepcopy
from pathlib import Path
from voice_pacing import score

goals = ['a', 'a', 'b', 'stop', '']
plan = [dict(name='sample', expected=goals)]


def row(i, goal, seen, delay):
    start = 200 + i * 400
    return dict(case='sample', cue=i + 1, goal=goal, gap_ms=200,
                start_ms=start, end_ms=start + 200, core_start_ms=start + 10, core_end_ms=start + 150,
                observed=seen, after_core_ms=delay, after_end_ms=[d - 50 for d in delay],
                order=True, passed=seen == ([goal] if goal else []) and
                (goal == 'stop' or all(d >= 0 for d in delay)))


rows = [row(i, g, [g] if g else [], [95] if g else []) for i, g in enumerate(goals)]
with tempfile.TemporaryDirectory() as root:
    report = Path(root)/'trial.jsonl'

    def check(records):
        report.write_text(''.join(json.dumps(r) + '\n' for r in records))
        return score(plan, report)

    assert check(rows)['complete_positive_files'] == 1
    # A late first cue falls into the next identically worded interval.
    paired = [row(0, 'a', [], []), row(1, 'a', ['a', 'a'], [-100, 110]),
              rows[2], row(3, 'stop', ['stop'], [-50]), rows[-1]]
    result = check(paired)
    assert result['strict_directions'] == 1 and result['strict_stops'] == 1
    assert result['ordered'] == {'directions': 3, 'stops': 1}
    assert result['ordered_core_ms_median_p95']['directions'] == [110, 300]
    assert result['strict_core_ms_median_p95'] == {'directions': [95, 95], 'stops': [-50, -50]}
    assert not result['unmatched_callbacks'] and result['complete_positive_files'] == 0
    invalid = [[], rows[:-1], rows + rows[-1:]]
    for key, value in [('case', 'other'), ('cue', 2), ('goal', 'wrong'), ('gap_ms', 201),
                       ('core_start_ms', 0), ('start_ms', 10), ('after_core_ms', [600]),
                       ('passed', False), ('order', False), ('after_end_ms', [])]:
        copy = deepcopy(rows)
        copy[0][key] = value
        invalid.append(copy)
    for altered in invalid:
        try:
            check(altered)
        except ValueError:
            continue
        raise AssertionError('Invalid pacing evidence accepted')
    # The first interval also catches callbacks from the 200 ms lead-in.
    # Treat them as false positives, never as a successful first Stop.
    plan = [dict(name='sample', expected=['stop'])]
    early = row(0, 'stop', ['stop'], [-151])
    try:
        check([early])
    except ValueError:
        pass
    else:
        raise AssertionError('Credited a Stop before the first sound')
    early['passed'] = False
    result = check([early])
    assert result['strict_stops'] == result['complete_positive_files'] == 0
    assert result['unmatched_callbacks'] == 1
    assert check([row(0, 'stop', ['stop'], [-150])])['strict_stops'] == 1
print('Voice pacing checked repeats, early Stop, ordered matches and invalid evidence.')
