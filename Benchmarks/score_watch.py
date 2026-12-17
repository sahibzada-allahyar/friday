#!/usr/bin/env python3
"""Pair receiver changes, frame detections and actual edits using system uptime."""
from pathlib import Path
from statistics import median
import argparse, json
def records(path):
    return list(map(json.loads, path.read_text().splitlines()))
def evaluate(path):
    ui=records(path/'truth.jsonl')
    app=records(path/'events.jsonl')
    changes=[e for e in ui if e['event']=='code']
    edits=[e for e in ui if e['event']=='text']
    detects=[e for e in app if e['event']=='scene_change']
    requests=[e for e in app if e['event']=='model_request']
    first=next(e['uptime_ms'] for e in app if e['event']=='accepted')
    assert ui[-1]['event']=='summary' and len(changes)==2 and ui[0]['initial']['text']==''
    times=[e['uptime_s']*1000 for e in changes]
    target='even' if int(changes[-1]['value'])%2==0 else 'odd'
    seconds=ui[0]['changes_s']
    valid=bool(len(detects)==2 and times[0]<=detects[0]['uptime_ms']<times[1]<=detects[1]['uptime_ms']
               and detects[0]['frame']<detects[1]['frame'])
    observed=bool(valid and requests and requests[0]['frame']>=detects[1]['frame']
                  and requests[0]['uptime_ms']>=detects[1]['uptime_ms'])
    result=ui[-1]['text']
    success=bool(observed and ui[-1]['send_count']==0 and ui[-1]['draft']==1
                 and [e['text'] for e in edits]==[target] and result==target
                 and edits[0]['uptime_s']*1000>requests[0]['uptime_ms']
                 and any(e['event']=='finished' for e in app))
    return dict(name=path.name,sha256=(path/'binary.sha256').read_text().strip(),
        scheduled_s=seconds,observed_codes=[e['value'] for e in changes],
        detection_ms=[round(e['uptime_ms']-t,2) for e,t in zip(detects,times)],two_fresh=valid,
        request_after_both=observed,observations=[e['frame'] for e in detects],
        requests=[e['frame'] for e in requests],first_frame_age_ms=round(requests[0]['age_ms'],2) if requests else None,
        last_change_to_edit_ms=round(edits[0]['uptime_s']*1000-times[-1],2) if edits else None,
        accepted_to_edit_ms=round(edits[0]['uptime_s']*1000-first,2) if edits else None,
        expected=target,actual=result,errors=[e['reason'] for e in app if e['event']=='error'],
        active_at_deadline=next((e['active'] for e in app if e['event']=='scenario_end'),None),
        passed=success)
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('folders',type=Path,nargs='+')
    runs=[evaluate(path) for path in p.parse_args().folders]
    assert len({r['sha256'] for r in runs})==1
    delays=[x for r in runs if r['two_fresh'] for x in r['detection_ms']]
    actions=[r['last_change_to_edit_ms'] for r in runs if r['passed']]
    print(json.dumps(dict(runs=runs,passed=len(actions),total=len(runs),
        median_detection_ms=round(median(delays),2) if delays else None,
        median_success_delay_ms=round(median(actions),2) if actions else None),indent=2))
