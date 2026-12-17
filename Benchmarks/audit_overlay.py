#!/usr/bin/env python3
"""Measure newly visible pixels from the independent, scoped overlay observer."""
import json
import sys
import subprocess
from pathlib import Path
from statistics import median

def score(d):
    read=lambda p:[json.loads(q) for q in (d/p).read_text().splitlines() if q.strip()]
    rows,events,truth=map(read,['operator.jsonl','events.jsonl','truth.jsonl'])
    spec=json.loads((d/'scenario.json').read_text())
    cloud=spec['cloud']
    typed=not cloud and 'steps' not in spec['events'][1]
    ready=next(e['uptime_ms'] for e in events if e['event']=='scenario_ready')
    actions=[e for e in events if e['event'] in ('accepted','style','clear')]
    anchor=[e['uptime_ms'] for e in actions]
    anchor.append(ready+spec['duration'])
    t=lambda r:r['uptime_ms']
    baseline=[r for r in rows if t(r)<anchor[0]]
    data=dict(binary_sha256=(d/'binary.sha256').read_text().strip(),cloud=cloud,
              valid_baseline=bool(baseline and baseline[-1]['mint']<10 and baseline[-1]['white']<20),
              frames=len(rows),errors=[e['reason'] for e in events if e['event']=='error'],
              usd=sum(e['usd'] for e in events if e['event']=='cost'),
              edits=sum(r['event'] in ('button','text') for r in truth),
              measured={},from_scheduled_ms={},images={})
    m=data['measured']
    def detect(name,idx,predicate):
        if len(anchor)<=idx+1:
            return
        result=next((r for r in rows if anchor[idx]<=t(r)<anchor[idx+1] and predicate(r)),None)
        m[name]=round(t(result)-anchor[idx],1) if result else None
        if result:
            data['images'][name]=result.get('image',result['n'])
            data['from_scheduled_ms'][name]=round(t(result)-ready-spec['events'][idx]['at'],1)
        return result
    detect('status_change',0,lambda r:baseline and r['busy']!=baseline[-1]['busy'])
    detect('note_characters',0,lambda r:r['white']>=60)
    detect('substantial_note',0,lambda r:r['white']>=500)
    if not cloud:
        detect('circle',0,lambda r:min(r['edges'])>35 and r['outside']<20)
    arrow=detect('arrow',0 if cloud else 1,lambda r:r['outside']>=(65 if typed else 180))
    style=1 if cloud else 2
    painted=detect('background',style,lambda r:r['green']>3500 and r['white']>350)
    if painted:
        data['outline_recolored']=painted['outside']<40 and painted['green_ink']>160
    if not cloud:
        detect('black_text',3,lambda r:r['green']>7500 and r['white']<25 and r['black']>=80)
        detect('replacement',4,lambda r:4400<r['green']<6300 and r['black']>45)
    detect('clear',2 if cloud else 5,lambda r:r['green']<10 and r['mint']<10 and r['white']<10)
    if typed:
        detect('clear_residual',5,lambda r:r.get('residual',1)==0)
        data['typed_arrow']=True
        if arrow and painted:
            data['mint_before']=arrow['outside']
            data['mint_after']=painted['outside']
            data['green_after']=painted['green_ink']
            # The arrow changes to green, leaving the circle mint. Find the arrowhead
            # in the captured image, using the independent target geometry.
            filename=next((r.get('image') for r in rows if t(r)>=t(painted) and r.get('image') and r['green']>3500),None)
            if filename:
                raw=subprocess.check_output(['ffmpeg','-v','error','-i',str(d/filename),'-frames:v','1','-pix_fmt','rgb24','-f','rawvideo','-'])
                w=painted['w']
                win=truth[0]
                button=win['targets']['new']
                x0,y0=painted['x0'],painted['y0']
                points=[]
                for y in range(y0+68,y0+220):
                    for x in range(x0,x0+260):
                        i=(y*w+x)*3
                        red,green,blue=raw[i:i+3]
                        if green>128 and green-red>65 and green-blue>68:
                            points.append((x-x0,y-y0))
                if points:
                    tx,ty=min(points,key=lambda pt: pt[0]+pt[1])
                    dx,dy=win['x']+tx-button['cx'],win['y']+ty-button['cy']
                    data.update(tip_offset_points=[dx,dy],green_arrow_pixels=len(points),
                                tip_inside=abs(dx)<=button['width']/2 and abs(dy)<=button['height']/2)
        return data
    # Compare independently logged target rectangle to emitted, normalized arrow tip.
    source=[e['step'] for e in events if e['event']=='planned'] if cloud else spec['events'][1]['steps']
    command=next((q.split() for q in source if q.startswith('arrow ')),None)
    if command and arrow:
        win=truth[0]
        target=win['targets']['new']
        x=win['x']+int(command[3])*win['width']/1000
        y=win['y']+int(command[4])*win['height']/1000
        delta=[round(x-target['cx'],1),round(y-target['cy'],1)]
        data.update(tip_offset_points=delta,tip_inside=abs(delta[0])<=target['width']/2 and abs(delta[1])<=target['height']/2,
                    first_arrow_mint_inside_button=arrow['inside'])
    return data

runs={d.name:score(d) for d in map(Path,sys.argv[1:])}
local=[v for v in runs.values() if not v['cloud'] and v['valid_baseline']]
summary={}
if local:
    for name in local[0]['measured']:
        values=[v['measured'][name] for v in local if v['measured'].get(name) is not None]
        if values:
            summary[name]={'observed':len(values),'median_ms':median(values),'max_ms':max(values)}
print(json.dumps(dict(local=summary,runs=runs),indent=2))
