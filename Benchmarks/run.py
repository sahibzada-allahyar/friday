#!/usr/bin/env python3
"""Launch the built app against a separate AppKit fixture, serializing access to the Mac."""
import argparse,fcntl,json,os,pathlib,subprocess,sys,tempfile,time,hashlib
from pathlib import Path
from _trial import TEST_APP, test_bundle
root=Path(__file__).resolve().parents[1]
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('scenario',type=Path)
p.add_argument('output',type=Path)
p.add_argument('--app', type=test_bundle, default=str(TEST_APP), help='Testing bundle (default: build-tests/Takeoff.app)')
p.add_argument('--fixture',type=Path)
p.add_argument('--grid',type=float,help='Target trial duration in seconds')
p.add_argument('--delay',type=float,default=3)
p.add_argument('--proof-right',action='store_true',help='Place the Notebook below the question overlay for cropped proof')
p.add_argument('--change',help='Example: 2,5')
p.add_argument('--text')
p.add_argument('--edit-drift', choices=('selection', 'content', 'document', 'unavailable'), help='Alter the generated editor after edit three')
p.add_argument('--operator', type=Path, help='Optional local test input driver. Receives new app and fixture PIDs only.')
a=p.parse_args()
if not a.scenario.is_file():
    p.error(f"Missing scenario {a.scenario}. See Benchmarks/README.md.")
spec=json.loads(a.scenario.read_text())
for event in spec['events']:
    if 'audio' in event and not Path(event['audio']).is_file():
        p.error(f"Missing replay audio {event['audio']}. Regenerate the scenario before running.")
    if 'audio' in event and 'audio_sha256' in spec:
        if hashlib.sha256(Path(event['audio']).read_bytes()).hexdigest() != spec['audio_sha256']:
            p.error("Replay audio differs from its scenario hash. Regenerate both together.")
out=a.output.resolve()
out.mkdir(parents=True,exist_ok=True)
if (out/'truth.jsonl').exists():sys.exit('Use a new directory for each run.')
app=a.app.resolve()/'Contents/MacOS/Takeoff'
fixture=a.fixture
if fixture is None:
    name='Grid' if a.grid else 'Notebook'
    fixture=out/('Takeoff '+name)
    subprocess.run(['swiftc','-O',str(root/'Benchmarks'/(name+'.swift')),'-o',str(fixture)],check=True)
args=[str(fixture.resolve()),'--duration',str(a.grid or (spec['duration']/1000+2.5)),'--log',str(out/'truth.jsonl')]
if a.grid:args+=['--delay',str(a.delay)]
if a.proof_right:
    if a.grid: p.error('--proof-right requires Notebook')
    args+=['--proof-right']
if a.change:args+=['--change',a.change]
if a.text:args+=['--text',a.text]
if a.edit_drift:
    if a.grid: p.error('--edit-drift requires Notebook')
    args+=['--edit-drift', a.edit_drift]
(out/'scenario.json').write_text(json.dumps(spec,indent=2,ensure_ascii=False))
with open(Path(tempfile.gettempdir())/('takeoff-desktop-test-%s.lock'%os.getuid()),'a') as lock:
    fcntl.flock(lock,fcntl.LOCK_EX)
    print('Starting isolated desktop trial',out.name,flush=True)
    (out/'fixture.sha256').write_text(hashlib.sha256(fixture.read_bytes()).hexdigest()+'\n')
    (out/'binary.sha256').write_text(hashlib.sha256(app.read_bytes()).hexdigest()+'\n')
    with (out/'errors.log').open('w') as err:
        proc=subprocess.Popen(args,stdout=subprocess.PIPE,stderr=err,text=True)
        try:
            line=proc.stdout.readline()
            if not line:sys.exit('No test window. Check errors.log.')
            r=json.loads(line)
            if r.get('pid') != proc.pid or not r.get('window_id'):
                sys.exit('The fixture did not identify its own window.')
            with (out/'events.jsonl').open('w') as log:
                cmd=[str(app),'--scenario',str(out/'scenario.json'),'--window',str(r['window_id']),'--pid',str(r['pid'])]
                timeout=spec['duration']/1000+15
                if not a.operator:
                    status=subprocess.run(cmd,stdout=log,stderr=err,timeout=timeout)
                else:
                    # The optional driver never has to discover apps by name. It
                    # operates exclusively on these two newly launched processes.
                    with (out/'operator.jsonl').open('w') as op:
                        status=subprocess.Popen(cmd,stdout=log,stderr=err)
                        try:
                            driver=subprocess.run([str(a.operator.resolve()),str(status.pid),str(proc.pid),
                                str(r['window_id']),str(out/'events.jsonl')],stdout=op,stderr=err,timeout=timeout)
                            if driver.returncode:sys.exit('Operator exit '+str(driver.returncode))
                            status.wait(timeout=timeout)
                        finally:
                            if status.poll() is None:status.terminate()
            print(proc.communicate(timeout=10)[0][-950:])
            if status.returncode:sys.exit('App exit '+str(status.returncode))
        finally:
            if proc.poll() is None:proc.terminate()
rows=[json.loads(line) for line in (out/'events.jsonl').read_text().splitlines()]
for row in rows:
    if row['event'] not in ['click','text_chunk','transcript']:print(row)
if not rows or any(r['event']=='scenario_failed' for r in rows): sys.exit(1)
