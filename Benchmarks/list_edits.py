#!/usr/bin/env python3
"""Run real AppKit list revisions. All scenarios disable the cloud and mic."""
from pathlib import Path
from _trial import TEST_APP, test_bundle
import argparse, json, hashlib, subprocess, sys
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('app', nargs='?', default=str(TEST_APP), type=test_bundle, help='Testing bundle (default: build-tests/Takeoff.app)')
parser.add_argument('destination',type=Path)
parser.add_argument('--fixture',type=Path,required=True)
parser.add_argument('--cases',nargs='+',choices=['quoted','newnote','spoken','repeat'],default=['quoted','newnote','spoken','repeat'])
args=parser.parse_args()
root=Path(__file__).resolve().parent
out=args.destination.resolve()
out.mkdir(parents=True,exist_ok=True)
typed=json.loads((root/'steering.json').read_text())['events'][:2]
first="Packing for camp ☕"
items=['Carry a small torch','Pack the blue blanket','Clean both water bottles','Bring a map and a spare compass']
draft=first+'\n'+'\n'.join('• '+x for x in items)
expected=first+'\n'+'\n'.join(str(i+1)+'. '+x for i,x in enumerate(items))
for name in args.cases:
    folder=out/name
    folder.mkdir()
    events=[{'at':200,'text':'type '+draft}]
    result=expected
    duration=11700
    if name=='quoted':
        events=typed
        result="Weekend errands\n1. Buy apples\n2. Collect a library book"
        duration=5550
    if name=='newnote':
        events.extend([{'at':1900,'text':'click New Note'},{'at':3000,'text':'Keep the heading and number the bullets.'}])
        result=''
        duration=4550
    if name=='spoken':
        clip=folder/'request.aiff'
        subprocess.run(['say','-v','Samantha','-r','172','-o',str(clip),
            'Keep the heading and number the bullets. [[slnc 1150]]'],check=True)
        events.append({'at':450,'audio':str(clip)})
        (folder/'audio.sha256').write_text(hashlib.sha256(clip.read_bytes()).hexdigest()+'\n')
    if name=='repeat':
        events.extend([{'at':1550,'text':'Keep the heading and number the bullets.'},
            {'at':2400,'text':'Keep the heading and use bullet points'},
            {'at':3350,'text':'Change the remaining bullets to numbers.'}])
    spec=dict(duration=duration,cloud=False,pace=0,events=events)
    source=folder/'input.json'
    source.write_text(json.dumps(spec,indent=2,ensure_ascii=False))
    subprocess.run([sys.executable,str(root/'run.py'),str(source),str(folder),'--app',str(args.app),'--fixture',str(args.fixture)],check=True,stdout=subprocess.PIPE)
    app=[json.loads(x) for x in (folder/'events.jsonl').read_text().splitlines()]
    truth=[json.loads(x) for x in (folder/'truth.jsonl').read_text().splitlines()]
    smoke=truth[-1]
    corrections=[x for x in app if x['event']=='accepted'][1:]
    verified=[x for x in app if x['event']=='revision_verified']
    header=result.split('\n')[0]
    changes=[x for x in truth if x['event']=='text' and corrections and x['uptime_s']*1000>=corrections[0]['uptime_ms']]
    goal=smoke.get('text')==result and smoke['send_count']==0
    protected=all(x['text'].startswith(header+'\n') for x in changes) if header else not changes
    ok=goal and protected and not any(e['event']=='model_request' for e in app) and (bool(verified) if header else any(e['event']=='error' for e in app))
    score={'expected':result,'actual':smoke.get('text'),'exact_text':goal,'heading_preserved_on_every_observed_edit':protected,
        'correction_events':len(corrections),'verified_locally':len(verified),'changes_after_first_correction':len(changes),
        'first_change_delay_ms':round(changes[0]['uptime_s']*1000-corrections[0]['uptime_ms'],3) if changes else None,
        'last_change_delay_ms':round(changes[-1]['uptime_s']*1000-corrections[-1]['uptime_ms'],3) if changes else None,
        'errors':[e['reason'] for e in app if e['event']=='error'],'passed':ok}
    (folder/'score.json').write_text(json.dumps(score,indent=2,ensure_ascii=False)+'\n')
    if name=='spoken':
        if clip.is_file():clip.unlink()
        # Omit machine-specific audio paths from both reproducible scenario records.
        for config in (source,folder/'scenario.json'):
            record=json.loads(config.read_text())
            for event in record['events']:
                if event.get('audio') == str(clip):event['audio']=clip.name
            config.write_text(json.dumps(record,indent=2,ensure_ascii=False)+'\n')
    print(name,score,flush=True)
