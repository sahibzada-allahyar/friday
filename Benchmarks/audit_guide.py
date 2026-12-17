#!/usr/bin/env python3
"""Score scoped cloud guidance trials, including short arrows drawn inside a button."""
import json, pathlib, subprocess, sys
from statistics import median

def score(d):
    rows=lambda name:[json.loads(l) for l in (d/name).read_text().splitlines() if l.strip()]
    p=rows("operator.jsonl")
    e=rows("events.jsonl")
    log=rows("truth.jsonl")
    w=log[0]
    t=lambda r:r['uptime_ms']
    event=lambda name:next(q for q in e if q["event"]==name)
    zero=t(event('accepted'))
    style=t(event('style'))
    clear=t(event('clear'))
    end=event('scenario_end')
    attempts=sum(r['event']=='model_request' for r in e)
    costs=[r['usd'] for r in e if r['event']=='cost']
    result=dict(binary_sha256=(d/'binary.sha256').read_text().strip(),requests=attempts,
        transport_retry=[r.get('code') for r in e if r['event']=='transport_retry'],
        reported_usd=sum(costs) if costs else None,provider=[r.get('name') for r in e if r['event']=='provider'],
        active_at_end=end['active'],end_ms=round(t(end)-zero,1),
        edits=sum(r['event'] in ('text','button') for r in log),frames=len(p))
    def first(name,lo,hi,cond):
        r=next((r for r in p if lo<=t(r)<hi and cond(r)),None)
        result[name+'_ms']=round(t(r)-lo,1) if r else None
        if r and r.get('image'):result[name+'_image']=r['image']
        return r
    before=[q for q in p if t(q)<zero][-1]
    first('status',zero,style,lambda r:r['busy']!=before['busy'])
    # A horizontal arrow can lie entirely inside the target, unlike a long diagonal.
    a=first('arrow',zero,style,lambda r:r['mint']>=100 and r['inside']>=30)
    note=first('text',zero,style,lambda r:r['white']>=60)
    first('substantial',zero,style,lambda r:r['white']>=500)
    if not a or not note:
        result['completed']=False
        return result
    g=first('green',style,clear,lambda r:r['green']>3500 and r['white']>350)
    c=first('clear',clear,t(end),lambda r:r['green']<10 and r['white']<10 and r['mint']<10 and r['residual']==0)
    result['green_from_schedule_ms']=round(t(g)-t(event('scenario_ready'))-9450,1) if g else None
    result['named_target']=any(r.get('step','').lower().startswith('say ') and 'new note' in r['step'].lower() for r in e)
    step=next(q['step'] for q in e if q.get('step','').startswith('arrow ')).split()
    target=w['targets']['new']
    dx=w['x']+w['width']*int(step[-2])/1000-target['cx']
    dy=w['y']+w['height']*int(step[-1])/1000-target['cy']
    result.update(tip_offset_pt=[round(dx,2),round(dy,2)],tip_inside=abs(dx)<=target['width']/2 and abs(dy)<=target['height']/2)
    if g:
        raw=subprocess.check_output(['ffmpeg','-v','error','-i',str(d/g['image']),'-frames:v','1','-pix_fmt','rgb24','-f','rawvideo','-'])
        for name in ('new','pin','notes'):
            b=w['targets'][name]
            x=int(g['x0']+b['x']-w['x'])
            y=int(g['y0']+b['y']-w['y'])
            count=0
            for yy in range(y,y+int(b['height'])):
                for xx in range(x,x+int(b['width'])):
                    i=(yy*g['w']+xx)*3
                    red,green,blue=raw[i:i+3]
                    if green>128 and green-red>65 and green-blue>68:count+=1
            result['green_pixels_on_'+name]=count
    result['completed']=bool(result['named_target'] and result['tip_inside'] and g and c and result.get('green_pixels_on_new',0)>45 and not result['edits'] and not end['active'])
    return result

runs={p.name:score(p) for p in map(pathlib.Path,sys.argv[1:])}
ok=[v for v in runs.values() if v['completed']]
summary={k:round(median(v[k] for v in ok),2) for k in ('arrow_ms','text_ms','green_ms','clear_ms')} if ok else {}
print(json.dumps(dict(completed=len(ok),attempted=len(runs),completed_medians=summary,runs=runs),indent=2))
