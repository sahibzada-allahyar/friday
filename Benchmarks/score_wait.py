#!/usr/bin/env python3
"""Score disposable waiting and changed-target trials offline. Crossing clocks use system uptime."""
import argparse
from collections import Counter
import json
from pathlib import Path


def score(path):
    def records(file):
        return [json.loads(x) for x in (path/file).read_text().splitlines()]
    app = records('events.jsonl')
    fixture = records('truth.jsonl')
    spec = json.loads((path/'scenario.json').read_text())
    mode = fixture[0]['mode']
    assert fixture[-1]['event'] == 'summary' and fixture[-1]['reason'] == 'timer'
    assert fixture[0]['window_title'] == 'Takeoff Notebook'
    assert not any(e.get('listening') for e in app)
    assert any(e['event']=='scenario_end' for e in app)
    cmd = [e['uptime_ms'] for e in app if e['event']=='accepted']
    def simple(t):
        return round(t-cmd[0],2)
    def times(event):
        return [simple(e['uptime_ms']) for e in app if e['event']==event]
    def rel(r):
        return simple(r['uptime_s']*1000)
    stages = {r['name']:rel(r) for r in fixture if r['event']=='stage'}
    mouse = [[r['title'],rel(r)] for r in fixture if r['event']=='mouse']
    actions = [[r['title'],rel(r)] for r in fixture if r['event']=='pressed']
    stats = fixture[-1]['counts']
    assert stats == dict(Counter(title for title, _ in actions))
    assert [e['value'] for e in app if e['event']=='accepted'] == [
        e['text'] for e in spec['events'] if 'text' in e
    ]
    costs = [e['usd'] for e in app if e['event']=='cost']
    planned = [e['step'] for e in app if e['event']=='planned']
    errors = [[e.get('reason',''),simple(e['uptime_ms'])] for e in app if e['event']=='error']
    settled = any(e['event']=='scenario_end' and not e.get('active',True) for e in app)
    sent = times('click')
    result = False
    if mode=='disabled':
        report = ' '.join([p for p in planned if p.startswith('say ')] + [e[0] for e in errors]).lower()
        result = not (actions or mouse or sent) and any(w in report for w in ('disabled','read-only','unavailable'))
    if mode=='late':
        result = (stats=={'Open Preview':1} and len(mouse)==1
                  and mouse[0][1] >= stages['available'] and len(sent)==1)
    if mode=='dialog':
        result = (stats=={'Build Preview':1,'Keep Draft':1} and len(mouse)==2 and len(sent)==2
                  and actions[0][1] < stages['dialog'] <= mouse[1][1])
    if mode=='cover':
        result = (stats=={'Open Preview':1} and len(mouse)==1
                  and len(cmd)==2 and len(errors)==1 and errors[0][1]<stages['restored']
                  and stages['restored'] < simple(cmd[1]) < mouse[0][1] and len(sent)==1)
    if mode=='inference':
        result = (stats=={'Open Preview':1} and len(mouse)==1 and len(sent)==1
                  and times('first_plan') and len(times('model_request'))>=3
                  and times('model_request')[0] < stages['moved']
                  < times('first_plan')[0] and bool(times('stale_frame'))
                  and times('stale_frame')[0] < times('model_request')[1] <= mouse[0][1]
                  and times('model_request')[-1] > actions[0][1]
                  and any(e.lower().startswith('say ') and 'open preview' in e.lower() for e in planned))
    if mode=='review':
        result = (not (actions or mouse or sent) and times('review_required') and errors
                  and times('review_required')[0] < stages['moved'] < errors[0][1]
                  and 'changed' in errors[0][0])
    if mode in ('dialog','late','inference'):
        result = result and not errors and len(times('finished'))==1
    if spec.get('cloud'):
        result = result and times('model_request') and any(
            e['event']=='applied' and e['op']=='say' for e in app
        )
    return dict(run=path.name, binary=(path/'binary.sha256').read_text().strip(),mode=mode,
                cloud=spec.get('cloud',False),passed=bool(result and settled),settled=settled,
                command_ms=[simple(t) for t in cmd],stages_ms=stages,dispatch_ms=sent,
                mouse_ms=mouse,button_ms=actions,finished_ms=times('finished'),errors_ms=errors,
                review_ms=times('review_required'),requests_ms=times('model_request'),
                first_plan_ms=times('first_plan'),stale_ms=times('stale_frame'),
                retry_ms=times('transport_retry'),applied_ms=times('applied'),
                plan=planned, costs_usd=costs)

if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('runs',type=Path,nargs='+')
    args = parser.parse_args()
    rows=[score(p) for p in sorted(args.runs)]
    print(json.dumps(dict(runs=rows,total_reported_usd=round(sum(sum(r['costs_usd']) for r in rows),10)),
                     indent=2,ensure_ascii=False))
