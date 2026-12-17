#!/usr/bin/env python3
"""Supervised ordinary-launch check. Requires a fresh local session with permission and a visible bar."""
import argparse, fcntl, hashlib, json, os, subprocess, tempfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('app',type=Path)
p.add_argument('evidence',type=Path)
args=p.parse_args()
out=args.evidence.resolve()
app=args.app.resolve()
tools=Path(__file__).resolve().parent
out.mkdir(parents=True,exist_ok=False)
with tempfile.TemporaryDirectory(prefix='takeoff-check-') as folder:
    d=Path(folder)
    probe=d/'ordinary'
    fixture=d/'Takeoff Notebook'
    subprocess.run(['swiftc','-O','-parse-as-library',str(tools/'Standalone.swift'),'-o',str(probe)],check=True)
    subprocess.run(['swiftc','-O',str(tools/'Notebook.swift'),'-o',str(fixture)],check=True)
    with open(Path(tempfile.gettempdir())/('takeoff-desktop-test-%s.lock'%os.getuid()),'a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX | fcntl.LOCK_NB)
        subprocess.run([str(probe),str(app),'--local-preflight'],check=True,timeout=5)
        binary=app/'Contents/MacOS/FRIDAY'
        (out/'binary.sha256').write_text(hashlib.sha256(binary.read_bytes()).hexdigest()+'\n')
        with (out/'errors.log').open('w') as err, (out/'operator.jsonl').open('w') as log:
            notebook=subprocess.Popen([str(fixture),'--duration','7','--log',str(out/'truth.jsonl')],
                                        stdout=subprocess.PIPE,stderr=err,text=True)
            try:
                first=json.loads(notebook.stdout.readline())
                if first['pid']!=notebook.pid:raise RuntimeError('PID mismatch')
                status=subprocess.run([str(probe),str(app),'--notebook-pid',str(notebook.pid)],
                                      stdout=log,stderr=err,timeout=10)
                notebook.communicate(timeout=10)
            finally:
                if notebook.poll() is None:notebook.terminate()
        result=json.loads((out/'truth.jsonl').read_text().splitlines()[-1])
        checks=dict(operator_ok=status.returncode==0,receiver_ended=result['event']=='summary',
            exact_text=result.get('text')=='Takeoff local test',pinned=result.get('pin') is True,
            no_send=result.get('send_count')==0)
        (out/'score.json').write_text(json.dumps(checks,indent=2)+'\n')
        print(checks)
        if not all(checks.values()):raise SystemExit(1)
