#!/usr/bin/env python3
"""Compare three action speeds from request acceptance to real external editor state."""
import json, argparse, subprocess, sys, statistics
from pathlib import Path
from _trial import TEST_APP, test_bundle, require_logs

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('run', type=Path, help='New directory for running, existing directory for --score')
parser.add_argument('--app', type=Path, default=TEST_APP, help='Testing bundle (default: build-tests/Takeoff.app)')
parser.add_argument('--fixture', type=Path)
parser.add_argument('--score',action='store_true')
args=parser.parse_args()
folder=args.run
phases=[('Balanced',1350),('Fast',850),('Deliberate',2100)]
t=450
events=[]
for speed, spacing in phases:
    if speed != 'Balanced':
        events.append({'at':t, 'text':'go faster' if speed=='Fast' else 'slow down'})
        t+=300
    for n in range(1,6):
        events.append({'at':t,'text':f'click Pin then press cmd+a then type Draft {n}'})
        t+=spacing

if not args.score:
    args.app=test_bundle(args.app)
    folder.mkdir(parents=True,exist_ok=False)
    spec=folder/'input.json'
    spec.write_text(json.dumps(dict(duration=t+300,pace=1,events=events),indent=2))
    cmd=[sys.executable,str(Path(__file__).with_name('run.py')),str(spec),str(folder),'--app',str(args.app)]
    if args.fixture:cmd+=['--fixture',str(args.fixture)]
    subprocess.run(cmd,check=True)

def rows(name):
    return [json.loads(r) for r in (folder/name).read_text().splitlines()]
require_logs(folder)
app=rows('events.jsonl')
truth=rows('truth.jsonl')
cmds=[e for e in app if e['event']=='accepted']
report={'sha256':(folder/'binary.sha256').read_text().strip(),'counts':{},'trials':[]}
assert len(cmds)==15 and truth[-1]['event']=='summary' and truth[-1]['send_count']==0
assert [e['pace'] for e in app if e['event']=='speed']==['Fast','Deliberate']
for i,cmd in enumerate(cmds):
    t0=cmd['uptime_ms']
    t1=cmds[i+1]['uptime_ms'] if i+1<len(cmds) else float('inf')
    same=[e for e in truth if t0<=e['uptime_s']*1000<t1]
    pins=[e for e in same if e['event']=='button' and e['id']=='pin']
    edits=[e for e in same if e['event']=='text']
    ok=len(pins)==1 and pins[0]['pin']==(i%2==0) and bool(edits) and edits[-1]['text']==f'Draft {1+i%5}'
    report['trials'].append(dict(mode=phases[i//5][0],repetition=1+i%5,correct=ok,
        pin_ms=round(pins[0]['uptime_s']*1000-t0,2) if pins else None,
        final_text_ms=round(edits[-1]['uptime_s']*1000-t0,2) if edits else None))
medians=[]
for name,_ in phases:
    a=[r['final_text_ms'] for r in report['trials'] if r['mode']==name and r['correct']]
    med=statistics.median(a) if a else None
    report['counts'][name]=dict(correct=len(a),median_ms=med,max_ms=max(a) if a else None)
    medians.append(med)
report['passed']=all(r['correct'] for r in report['trials']) and medians[2]>medians[0]>medians[1]
print(json.dumps(report['counts'],indent=2))
(folder/'pace-score.json').write_text(json.dumps(report,indent=2)+'\n')
sys.exit(0 if report['passed'] else 1)
