#!/usr/bin/env python3
"""Score the parked-pointer Pin case by joining the fixture and independent panel monitor."""
from pathlib import Path
import json, sys

def score(folder):
    read=lambda name:[json.loads(row) for row in (folder/name).read_text().splitlines() if row.strip()]
    events,truth,observations=map(read,['events.jsonl','truth.jsonl','operator.jsonl'])
    target=truth[0]['targets']['pin']
    cx,cy=target['cx'],target['cy']
    def on_control(r):
        px,py=r.get('pointer',[float('inf')]*2)
        return abs(px-cx)<=1.5 and abs(py-cy)<=1.5
    before=[r for r in observations if r['ms']<2350]
    during=[r for r in observations if 2800<=r['ms']<=4800]
    after=[r for r in observations if r['ms']>=5000]
    labels=sorted({tuple(b) for r in during for b in r['close']})
    crosses=[dict(x=x+w/2,y=y+h/2,overlap=abs(x+w/2-cx)<(w+target['width'])/2
                  and abs(y+h/2-cy)<(h+target['height'])/2) for x,y,w,h in labels]
    buttons=[r for r in truth if r['event']=='button']
    pressed=[r['id'] for r in buttons]
    activated=truth[-1].get('pin',False)
    parked=all(on_control(r) for r in before+during) and len(before)==2 and len(during)==5
    visible=bool(crosses) and all(len(r['close'])==1 for r in during)
    covered=any(c['overlap'] for c in crosses)
    errors=[r['reason'] for r in events if r['event']=='error']
    requests=sum(r['event']=='model_request' for r in events)
    clicks=[r for r in events if r['event']=='click']
    authorizations=[r for r in events if r['event']=='accepted' and r.get('value')=='Click it']
    action_ms=None
    if len(authorizations)==1 and len(buttons)==1:
        action_ms=round(1000*buttons[0]['uptime_s']-authorizations[0]['uptime_ms'],1)
    exact=(pressed==['pin'] and activated and len(clicks)==1 and action_ms is not None and
           action_ms>=0 and clicks[0]['uptime_ms']>=authorizations[0]['uptime_ms'])
    result=dict(executable_sha256=(folder/'binary.sha256').read_text().strip(),errors=errors,
        target=target,parked=parked,close_centers=crosses,close_visible=visible,
        overlaps_control=covered,buttons=pressed,pinned=activated,only_pin_clicked=exact,
        requests=requests,pointer_before=[r.get('pointer') for r in before],samples_during=len(during),
        click_to_toggle_ms=action_ms,
        close_after=[r['close'] for r in after],has_local_label=any(r['event']=='local_guidance' for r in events))
    result['passed']=bool(parked and visible and not covered and exact and not requests and
                          not errors and result['has_local_label'] and truth[-1]['event']=='summary' and
                          not truth[-1]['send_count'] and not truth[-1]['text'])
    return result

if __name__=='__main__':
    print(json.dumps({p.name:score(p) for p in map(Path,sys.argv[1:])},indent=2))
