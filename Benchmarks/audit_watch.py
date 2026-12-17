#!/usr/bin/env python3
"""Independent trace checks and subgroup counts for the conditional observation trials."""
from pathlib import Path
from statistics import median
from math import ceil
import argparse
import json
import sys

sys.dont_write_bytecode = True
from score_watch import evaluate, records


def inspect(path):
    result = evaluate(path)
    app = records(path / 'events.jsonl')
    desk = records(path / 'truth.jsonl')
    spec = json.loads((path / 'scenario.json').read_text())

    def entries(kind):
        return [evt for evt in app if evt['event'] == kind]

    assert desk[0]['window_title'] == 'Takeoff Notebook'
    assert spec.get('cloud') and not spec.get('acoustic') and not any(t.get('listening') for t in app)
    assert [e['value'] for e in entries('accepted')] == [e['text'] for e in spec['events'] if e.get('text')]
    initial = desk[0]['initial']['code']
    first, last = result['observed_codes']
    assert len(set((initial, first, last))) == 3
    assert last == desk[-1]['code']
    assert result['actual'] == desk[-1]['text']
    old = 'even' if int(first) % 2 == 0 else 'odd'
    decisions = [e['step'] for e in entries('planned') if e['step'].startswith('type ')]
    request = entries('model_request')
    receipt = [e['usd'] for e in entries('cost')]
    signals = [e['uptime_s'] * 1000 for e in desk if e['event'] == 'code']
    observed = entries('scene_change')
    frame_times = [r['uptime_ms'] - r['age_ms'] for r in request]
    same_input = (len(decisions)==1 and decisions[0] == 'type ' + result['actual'] and
                  [e['op'] for e in entries('action')] == ['type'] and
                  len(entries('text_chunk')) == 1 and not entries('click'))
    image_counts = [q.get('images') for q in request]
    cost = round(sum(receipt), 10)
    if entries('scenario_end'):
        assert abs(entries('scenario_end')[0]['cost']-cost) < 1e-8
    return dict(name=path.name,initial=initial,first=first,latest=last,expected=result['expected'],
                actual=result['actual'],passed=result['passed'],parity_changed=old!=result['expected'],
                matches_first_parity=result['actual']==old,plan_matches_only_edit=same_input,
                consecutive_changes=[t.get('count') for t in observed] == [1,2],
                images_per_request=image_counts,
                all_frames_after_second_change=bool(request) and min(frame_times)>=signals[1],
                frame_ms_after_second_change=[round(t-signals[1],2) for t in frame_times],
                requests_ms_after_second_change=[round(q['uptime_ms']-signals[1],2) for q in request],
                providers=[p['name'] for p in entries('provider')],
                cost_receipts=len(receipt),reported_usd=cost,
                retries=len(entries('transport_retry')),settled=result['active_at_deadline'] is False,
                accepted_to_edit_ms=result['accepted_to_edit_ms'],last_change_to_edit_ms=result['last_change_to_edit_ms'])


def analyze(paths):
    rows = [inspect(p) for p in paths]
    assert len({(p / 'binary.sha256').read_text().strip() for p in paths}) == 1
    assert len({(p / 'scenario.json').read_text() for p in paths}) == 1
    changes = [q for q in rows if q['parity_changed']]
    edit = sorted(r['last_change_to_edit_ms'] for r in rows if r['last_change_to_edit_ms'] is not None)
    return dict(runs=rows,correct=sum(r['passed'] for r in rows),total=len(rows),
                changed_parity_correct=sum(r['passed'] for r in changes),changed_parity_total=len(changes),
                observed_images_per_request=[q for r in rows for q in r['images_per_request']],
                median_last_change_to_any_edit_ms=round(median(edit),2) if edit else None,
                p95_last_change_to_any_edit_ms=edit[ceil(len(edit)*.95)-1] if edit else None,
                reported_usd=round(sum(r['reported_usd'] for r in rows),10))


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('paths',nargs='+',type=Path)
    print(json.dumps(analyze(cli.parse_args().paths),indent=2))
