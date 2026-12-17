#!/usr/bin/env python3
"""Use TextEdit on a new test document. Pass --cloud for a natural language follow-up via OpenRouter."""
from pathlib import Path
import argparse
from _trial import TEST_APP, test_bundle
import tempfile,fcntl,os,subprocess,time,json,sys,uuid,hashlib
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('app', nargs='?', default=str(TEST_APP), type=test_bundle, help='Testing bundle (default: build-tests/Takeoff.app)')
parser.add_argument('output', type=Path)
parser.add_argument('--cloud', action='store_true', help='Run the paid OpenRouter trial')
args=parser.parse_args()
app=args.app/'Contents/MacOS/Takeoff'
out=args.output.resolve()
out.mkdir(parents=True,exist_ok=False)
scratch=Path(tempfile.mkdtemp(prefix='takeoff-test-'))
probe=scratch/'Document'
subprocess.run(['swiftc',str(Path(__file__).resolve().parent/'Document.swift'),'-o',str(probe)],check=True)
doc=scratch/('Takeoff-'+uuid.uuid4().hex[:10]+'.txt')
doc.write_text('Starter text')
goal='Apples\nCafé ☕\nPears'
events=[{'at':200,'text':'press cmd+a then type Pears\nCafé ☕\nApples'},
        {'at':1100,'text':'press cmd+a then type '+goal},
        {'at':2500,'control':'sample'}]
cloud=args.cloud
if cloud:
    events=[{'at':180,'text':'press cmd+a then type Pears\nCafé ☕\nApples'},
            {'at':1300,'text':'Alphabetize those three lines in this TextEdit document, then omit the last item of the sorted list. Keep the original spelling, accents and emoji. Replace the whole document with the two remaining lines, no heading or blank lines. Verify by looking.'},
            {'at':14000,'control':'sample'}]
    goal='Apples\nCafé ☕'
scenario=out/'scenario.json'
scenario.write_text(json.dumps(dict(duration=15700 if cloud else 3200,pace=1,events=events,cloud=cloud),indent=2))
def inspect(extra=[]):
    p=subprocess.run([str(probe),str(doc)]+extra,capture_output=True,text=True)
    return json.loads(p.stdout) if p.returncode==0 else None
with open(Path(tempfile.gettempdir())/('takeoff-desktop-test-%s.lock'%os.getuid()),'a') as lock:
    fcntl.flock(lock,fcntl.LOCK_EX)
    subprocess.run(['open','-a','TextEdit',str(doc)],check=True)
    for _ in range(40):
        first=inspect()
        if first:break
        time.sleep(.15)
    if not first:sys.exit('No authorized TextEdit test window')
    rows=[first]
    (out/'binary.sha256').write_text(hashlib.sha256(app.read_bytes()).hexdigest()+'\n')
    with (out/'events.jsonl').open('w') as log:
        proc=subprocess.Popen([str(app),'--scenario',str(scenario),'--window',str(first['window_id']),'--pid',str(first['pid'])],stdout=log)
        deadline = time.monotonic()+35
        while proc.poll() is None:
            if time.monotonic() >= deadline:
                proc.kill()
                proc.wait()
                sys.exit('The TextEdit test timed out. Check events.jsonl and the test app permissions.')
            row=inspect()
            if row and row['text']!=rows[-1]['text']:rows.append(row)
            time.sleep(.05)
    time.sleep(.5)
    last=inspect()
    if last and last['text']==goal:
        for _ in range(38):
            if doc.read_text()==goal:break
            time.sleep(.4)
        inspect(['--close-test-document',goal])
    print(rows)
    summary=dict(states=rows,final=last,expected=goal,verified=bool(last and last['text']==goal),saved=doc.read_text()==goal)
    (out/'truth.json').write_text(json.dumps(summary,indent=2,ensure_ascii=False))
    if not summary['verified']:sys.exit('TextEdit result incorrect')
