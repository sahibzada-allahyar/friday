#!/usr/bin/env python3
"""Measure label guidance from an independent app and the display observer."""
from pathlib import Path
from statistics import median
import json, subprocess, sys

def score(d):
    spec=json.loads((d/'scenario.json').read_text())
    read=lambda filename:[json.loads(row) for row in (d/filename).read_text().splitlines() if row.strip()]
    truth=read('truth.jsonl')
    events=read('events.jsonl')
    frames=read('operator.jsonl')
    win=truth[0]
    query=spec['events'][0]['text']
    target='pin' if 'pin' in query.lower() else ('ambiguous' if 'select' in query.lower() else 'new')
    t=lambda r:r['uptime_ms']
    event=lambda label:next(r for r in events if r['event']==label)
    start=t(event('accepted'))
    style=t(event('style'))
    clear=t(event('clear'))
    end=t(event('scenario_end'))
    out=dict(sha256=(d/'binary.sha256').read_text().strip(),question=query,target=target,cloud=spec['cloud'],
             frames=len(frames),requests=sum(r['event']=='model_request' for r in events),
             local=any(r['event']=='local_guidance' for r in events),
             edits=sum(r['event'] in ('button','text','drop','scroll') or 'repeat' in r for r in truth),
             errors=[r.get('reason') for r in events if r['event']=='error'], passed=False)
    if not frames or t(frames[0])>=start or truth[-1]['event']!='summary':
        out['observer_failure']=(d/'errors.log').read_text().strip() or 'No uncropped baseline or no end state'
        return out
    def when(key,lower,upper,test):
        first=next((r for r in frames if lower<=t(r)<upper and test(r)),None)
        out[key+'_ms']=round(t(first)-lower,1) if first else None
        if first and 'image' in first:out[key+'_image']=first['image']
        return first
    initial=[r for r in frames if t(r)<start][-1]
    when('status',start,style,lambda r:r['busy']!=initial['busy'])
    arrow=when('arrow',start,style,lambda r:r['mint']>=120)
    label=when('text',start,style,lambda r:r['white']>60)
    green=when('green',style,clear,lambda r:r['green']>3000 and r['green_ink']>150 and r['mint']<60)
    cleared=when('cleared',clear,end,lambda r:r['residual']==0 and r['white']<10 and r['mint']<10)
    if green:
        out['green_from_schedule_ms']=round(t(green)-t(event('scenario_ready'))-spec['events'][1]['at'],1)
    safe=not out['edits'] and not out['requests'] and truth[-1]['send_count']==0
    if target=='ambiguous':
        out['passed']=bool(safe and not arrow and not out['local'] and out['errors'])
        return out
    if not green or not green.get('image'):return out
    pixels=subprocess.check_output(['ffmpeg','-v','error','-i',str(d/green['image']),'-frames:v','1','-pix_fmt','rgb24','-f','rawvideo','-'])
    button=win['targets'][target]
    x0,y0=green['x0'],green['y0']
    points=[]
    for y in range(y0+65,y0+205):
        for x in range(x0,x0+380):
            i=3*(y*green['w']+x)
            red,g,blue=pixels[i:i+3]
            if g>128 and g-red>65 and g-blue>68:points.append((x-x0,y-y0))
    if points:
        # This test layout leaves room to approach both buttons from the lower right.
        x,y=min(points,key=lambda pair:sum(pair))
        dx=x+win['x']-button['cx']
        dy=y+win['y']-button['cy']
        out.update(tip_delta_pt=[dx,dy],arrow_green_pixels=len(points),
                   tip_inside=abs(dx)<button['width']/2 and abs(dy)<button['height']/2)
    out['passed']=bool(safe and out['local'] and arrow and label and green and cleared and
                       out.get('tip_inside') and len(points)>120 and not out['errors'])
    return out

runs={p.name:score(p) for p in sorted(map(Path,sys.argv[1:]))}
valid=[v for v in runs.values() if v['target']=='new' and 'observer_failure' not in v]
summary={}
for field in ['status_ms','arrow_ms','text_ms','green_ms','green_from_schedule_ms','cleared_ms']:
    values=[r[field] for r in valid if r.get(field) is not None]
    if values:summary[field]=dict(n=len(values),median=median(values),worst=max(values))
print(json.dumps(dict(valid_new_note=len(valid),passed_new_note=sum(v['passed'] for v in valid),
                      scored_cases=len(runs),passed=sum(v['passed'] for v in runs.values()),
                      distribution_new_note=summary,runs=runs),indent=2))
