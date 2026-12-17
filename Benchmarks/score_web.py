#!/usr/bin/env python3
"""Audit Takeoff, host and JavaScript events from an offline WebForm trial."""
from pathlib import Path
from statistics import median
import json,sys

def score(path):
    def lines(name):
        return [json.loads(x) for x in (path/name).read_text().splitlines()]
    spec=json.loads((path/'scenario.json').read_text())
    app=lines('events.jsonl')
    start,*native,end=lines('truth.jsonl')
    assert start['window_title']=='Takeoff Notebook' and end['event']=='summary'
    assert not spec.get('cloud') and not spec.get('acoustic')
    assert not any(r.get('listening') or r['event']=='model_request' for r in app)
    commands=[e for e in app if e['event']=='accepted']
    assert [e['value'] for e in commands]==[e['text'] for e in spec['events'] if 'text' in e]
    mode=start['mode']
    c0=commands[0]['uptime_ms']
    c1=commands[-1]['uptime_ms']
    def marks(event):
        return [round(e['uptime_ms']-c0,3) for e in app if e['event']==event]
    def bounds(t):
        return [round(start['js_zero_'+side+'_s']*1000+t-c1,3) for side in ('min','max')]
    dom=end['events']
    phases={e['name']:e for e in dom if e['event']=='stage'}
    events=[e for e in dom if e['event']=='activated']
    touches=[e for e in dom if e['event']=='pointer']
    sent=marks('click')
    errors=[e['reason'] for e in app if e['event']=='error']
    result=dict(run=path.name,binary=(path/'binary.sha256').read_text().strip(),mode=mode,
                received=end['counts'],command_ms=marks('accepted'),dispatch_ms=sent,
                native_mouse_ms=[round(e['uptime_s']*1000-c0,3) for e in native],
                errors=errors,error_ms=marks('error'),review_ms=marks('review_required'),
                dom_stages_ms={k:round(v['t_ms'],2) for k,v in phases.items()},
                dom_action_ms=[e['t_ms'] for e in events],
                final_command_to_action_ms_range=[bounds(e['t_ms']) for e in events])
    ok=(len(native)==len(sent)==len(events)==len(touches)
        and all(e['trusted'] for e in touches+events)
        and all(e['event']=='mouse' for e in native)
        and not any(e['event']=='submit' for e in dom)
        and any(e['event']=='scenario_end' and not e['active'] and e['cost']==0 for e in app))
    if mode in ('late','supersede'):
        expected='Open Preview' if mode=='late' else 'Keep Editing'
        shown=phases['available']['t_ms']
        ok=ok and (len(events)==1 and not errors and events[0]['name']==expected
                   and touches[0]['name']==expected and end['counts']=={expected:1}
                   and 2980 <= shown <= 3400 and marks('finished')
                   and not any(x['name']=='Open Preview' for x in phases['initial']['controls'])
                   and any(x['name']=='Open Preview' for x in phases['available']['controls']))
        if mode=='late':
            result['appearance_to_activation_ms']=round(events[0]['t_ms']-shown,3) if events else None
            ok=ok and touches[0]['t_ms']>=shown and bounds(shown)[0]>0
        else:
            result['observation_after_appearance_ms']=round(marks('scenario_end')[0]-(c1-c0)-bounds(shown)[1],2)
            ok=ok and (commands[-1]['steering'] and bounds(events[0]['t_ms'])[0]>0
                       and events[0]['t_ms']<shown and result['observation_after_appearance_ms']>1500)
    elif mode=='disabled':
        ok=ok and (phases['initial']['controls'][0]['disabled'] and not native and not end['counts']
                   and errors and 'disabled' in errors[0] and not marks('finished'))
    elif mode=='review':
        initial=phases['initial']['controls'][0]
        moved=phases['moved']['controls']
        result['movement_after_request_ms_range']=bounds(phases['moved']['t_ms'])
        low,high=result['movement_after_request_ms_range']
        ok=ok and (initial['name']==moved[1]['name']=='Publish' and moved[0]['name']=='Archive Copy'
                   and initial['x']==moved[0]['x']!=moved[1]['x'] and not native and not end['counts']
                   and errors and 'changed' in errors[0] and marks('review_required')
                   and marks('review_required')[0]<low<=high<marks('error')[0] and not marks('finished'))
    else:
        raise ValueError(mode)
    return {**result,'passed':bool(ok)}

if __name__=='__main__':
    runs=[score(Path(q)) for q in sorted(sys.argv[1:])]
    assert len({q['binary'] for q in runs})==1
    timings=[q['appearance_to_activation_ms'] for q in runs if q['mode']=='late' and q['passed']]
    print(json.dumps(dict(runs=runs,passed=sum(q['passed'] for q in runs),
                         median_successful_late_ms=median(timings) if timings else None),indent=2))
