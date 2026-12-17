#!/usr/bin/env python3
"""Check a scoped Takeoff click or drag on generated text with sharing off."""
import argparse
from pathlib import Path
import fcntl
import hashlib
import importlib.util
import json
import os
import select
import subprocess
import tempfile
import time

MODES = {'caret','range','reverse','readonly','highlight','document','drift','stop','escape'}
REVIEW = MODES - {'caret','readonly','highlight'}
GAPS = (0, 200, 900, 1200)


def check(ok, text):
    if not ok:
        raise RuntimeError(text)


def read(p):
    return [json.loads(line) for line in p.read_text().splitlines() if line]


def plan(name, row, gap):
    check(name in MODES and gap in GAPS and (gap == 0 or name == 'escape'), 'Bad variant')
    points = row['points']
    check(len(points) == (1 if name == "caret" else 2), 'Endpoint count')
    check(all(len(p) == 2 and all(type(v) is int and 0 < v < 1000 for v in p) for p in points),
          'Bad normalized coordinates')
    coords = ' '.join(str(v) for p in points for v in p)
    step = ('Click ' if name == 'caret' else 'Drag ') + coords
    events = [dict(at=700, steps=[step])]
    if name in REVIEW:
        if name in ('stop','escape'):
            events.append(dict(at=3150, control=name))
        if gap:
            events.append(dict(at=3150 + gap, control='escape'))
        events.append(dict(at=4900 if gap else 4030, control='approve'))
    return dict(duration=6200 if gap else (5300 if name in REVIEW else 2700), cloud=False, pace=2, events=events)


def run(folder, bundle, tools, gap):
    spec = importlib.util.spec_from_file_location('_trial', Path(__file__).resolve().with_name('_trial.py'))
    preflight = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(preflight)
    bundle = preflight.test_bundle(bundle)
    fixture, guard, panel = (tools / f for f in ("Takeoff Notebook", "EditorGuard", "ReadPanel"))
    exe = bundle / "Contents/MacOS/Takeoff"

    def pins():
        files = [exe, fixture, guard, panel, bundle / "Contents/Info.plist"]
        check(all(f.is_file() and f == f.resolve() for f in files), "Expected resolved test files")
        return {f.name: hashlib.sha256(f.read_bytes()).hexdigest() for f in files}

    initial = pins()

    def verify():
        check(initial == pins(), "Tool or build changed")

    # Scope all process identifiers to children launched under this lock.
    with open(Path(tempfile.gettempdir()) / ('takeoff-desktop-test-%s.lock' % os.getuid()), 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        preflight.check_editor(bundle, guard)
        verify()
        folder.mkdir(parents=True,exist_ok=False,mode=0o700)
        name = folder.name
        (folder/'build.json').write_text(json.dumps(initial))
        with (folder/'errors.log').open('xb') as err, (folder/'events.jsonl').open('xb') as record, \
                (folder/'operator.jsonl').open('xb') as ops:
            children = []
            try:
                notebook = subprocess.Popen([str(fixture),'--supervised',str(os.getpid()),name,str(folder)],
                                            text=True,stdout=subprocess.PIPE,stderr=err)
                children.append(notebook)
                check(select.select([notebook.stdout], [], [], 6)[0], "Timed out waiting for editor")
                line = notebook.stdout.readline()
                check(line, "Editor declined the trial. Inspect the private error log")
                info = json.loads(line)
                check(info['event'] == 'ready' and info['pid'] == notebook.pid and
                      info['case'] == name and info['window'] > 0, "Window ownership")
                check(notebook.poll() is None, "Editor lost")
                spec = plan(name, info, gap)
                config = folder/'scenario.json'
                with config.open('x') as file:
                    json.dump(spec,file,indent=2)
                verify()
                process = subprocess.Popen([str(exe),'--scenario',str(config),
                    '--window',str(info['window']),'--pid',str(info['pid'])],stdout=record,stderr=err)
                children.append(process)
                observer = subprocess.Popen([str(guard),str(process.pid),str(notebook.pid),
                              str(info['window']),str(folder/'events.jsonl')],stdout=ops,stderr=err)
                children.append(observer)
                start, stamps, seen = time.monotonic(), [], 0
                deadline = start + spec['duration']/1000 + 6
                while process.poll() is None:
                    check(time.monotonic() < deadline and notebook.poll() is None, "Trial expired or editor lost")
                    check(observer.poll() in (None,0), "Desktop guard halted")
                    if name in REVIEW and seen < 2:
                        raw = (folder/'events.jsonl').read_bytes().split(b'\n')[:-1]
                        log = [json.loads(line) for line in raw]
                        review = next((e for e in log if e['event']=='review_required'),None)
                        if review and time.monotonic()*1000 - review['uptime_ms'] >= [680,2190][seen]:
                            out = subprocess.run([str(panel),str(process.pid),str(notebook.pid),str(exe),
                                        spec["events"][0]["steps"][0]],stdout=subprocess.PIPE,stderr=err,
                                        timeout=2,check=True)
                            stamps.append(json.loads(out.stdout))
                            seen += 1
                    time.sleep(0.025)
                check(process.wait(timeout=2)==0 and observer.wait(timeout=2)==0, "Takeoff or guard exit")
                (folder/'finished').touch(exist_ok=False,mode=0o600)
                check(notebook.wait(timeout=2)==0, "Editor exit")
                with (folder/'panels.json').open('x') as f:
                    json.dump(stamps, f)
                verify()
            finally:
                for proc in reversed(children):
                    if proc.poll() is None:
                        proc.terminate()
                        proc.wait(timeout=3)


def score(folder, gap):
    name = folder.name
    pad = read(folder/'truth.jsonl')
    rows = read(folder/'events.jsonl')
    first, last = pad[0], pad[-1]
    spec = plan(name, first, gap)
    panels = json.loads((folder/'panels.json').read_text())
    check(not (folder/'errors.log').read_text().strip() and not (folder/'operator.jsonl').read_text().strip(),
          "Intervention")
    check((folder/'finished').is_file() and spec == json.loads((folder/'scenario.json').read_text()),
          "Incomplete or changed instructions")
    check(first['event'] == 'ready' and first['case'] == name and first['readOnly'] == (name == 'readonly')
          and first['window'] > 0 and first['pid'] > 1 and last['event'] == 'summary'
          and all(p['mouseUnchanged'] for p in pad[1:]), "Receiver state")
    check(all(r['uptime_ms'] <= q['uptime_ms'] for r,q in zip(rows, rows[1:])), "Event order")
    check(all(not r.get('listening', False) and r['event'] not in ('takeover','scenario_failed','model_request',
              'transcript','cost','text_chunk','click','key_pause') for r in rows), "Scope change")

    def events(tag):
        return [r for r in rows if r['event'] == tag]

    grants, = events('permissions')
    ready, = events('scenario_ready')
    end, = events('scenario_end')
    accepted, = events('accepted')
    check(all(grants[k] for k in ('accessibility','post','capture')) and ready['front']
          and all(ready[k] == first[k] for k in ('height','width')) and accepted['source'] == 'actions'
          and not end['active'] and end['cost'] == 0 and end['frames'] > 0, "Scenario state")
    check(first['ms'] < ready['uptime_ms'] < accepted['uptime_ms'] < end['uptime_ms'] < last['ms'],
          "Trial chronology")
    cancel = name == 'stop' or gap in (200,900)
    changed = name in ('drift','document')
    success = name in ('caret','range','reverse','escape') and not cancel
    op = 'click' if name == 'caret' else 'drag'
    expected = dict(review_required=name in REVIEW, review_approved=name in REVIEW and not cancel,
                    selection_verified=success, applied=success, finished=success,
                    error=not success and not cancel, interrupted=cancel,
                    escape_once=int(name=='escape') + int(gap==1200))
    check(all(len(events(k)) == n for k,n in expected.items()), "Wrong outcome or duplicate")
    check(len(events('action')) <= 1 and all(e['op'] == op and not e['remote'] for e in events('action')),
          "Unexpected action")
    result = dict(case=name, gap_ms=gap)
    if name in REVIEW:
        review, = events('review_required')
        lo, hi = panels
        start = review['uptime_ms']
        check(spec["events"][0]["steps"][0] in review['action']
              and all(p['body'] and p['coordinates'] and p['title'] for p in panels)
              and not lo['approval'] and hi['approval']
              and start <= lo['uptime'] < start+2000 <= hi['uptime'], "Review panel or delay")
        if not cancel:
            approved, = events('review_approved')
            check(hi['uptime'] < approved['uptime_ms'], "Premature approval")
    else:
        check(not panels, "Unexpected panel")
    if cancel:
        stopped, = [r for r in events('stopped') if r['source'] != 'hide']
        check(stopped['source'] == ('button' if name == 'stop' else 'escape')
              and start < stopped['began_ms'] < ready['uptime_ms'] + spec['events'][-1]['at']
              and stopped['uptime_ms'] < end['uptime_ms'], "Stop timing")
        check(0 <= stopped['cancel_ms'] <= 100
              and abs(stopped['uptime_ms']-stopped['began_ms']-stopped['cancel_ms']) < 2, "Stop latency")
        result.update(cancel_ms=round(stopped['cancel_ms'], 2))
    if gap:
        once = events('escape_once')
        delta = (once[-1]['uptime_ms'] if gap==1200 else stopped['began_ms']) - once[0]['uptime_ms']
        check(abs(delta-gap) < 100, "Escape gap outside tolerance")
        result.update(observed_gap_ms=round(delta,2))
    if success:
        action, = events('action')
        verified, = events('selection_verified')
        obs, = pad[1:-1]
        base = accepted if name=='caret' else approved
        check(obs['event'] in ('selection','poll') and all(
            r['matches'] and r['intact'] and r['changes']==1 and not r['drifted']
            and (r['offset'],r['length']) == (first['offset'],first['length']) for r in (obs,last)), "Selection")
        check(verified['range'] == (name!='caret') and events('applied')[0]['op']==op
              and base['uptime_ms'] <= action['uptime_ms'] <= obs['ms'] <= verified['uptime_ms']
              <= events('applied')[0]['uptime_ms'] <= events('finished')[0]['uptime_ms'] <= end['uptime_ms'],
              "Out-of-order postcondition")
        result.update(receiver_ms=round(obs['ms']-base['uptime_ms'],2),
                      verified_ms=round(verified['uptime_ms']-base['uptime_ms'],2))
    else:
        check(all(p['changes']==0 and not p['matches'] and p['event'] in ('summary','injected','fixture')
                  for p in pad[1:]) and (changed or not events('action')), "Unwanted selection")
        check(last['drifted']==changed and last['intact']==(name!='document')
              and last['offset']==(2 if name=='drift' else 0)
              and last['length']==(4 if name=='highlight' else 0), "Editor state")
        if name in ('readonly', 'highlight'):
            check("text position" in events('error')[0]['reason'], "Unrelated refusal")
        if changed:
            check(any(term in events('error')[0]['reason'] for term in ('selection', 'screen changed')),
                  "Unrelated change failure")
            injected, = [p for p in pad if p['event']=='injected']
            check(start < injected['ms'] < approved['uptime_ms'] <= events('error')[0]['uptime_ms'],
                  "Expected a change during review")
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=sorted(MODES))
    parser.add_argument('directory', type=Path, help='Private parent folder for the case evidence')
    parser.add_argument('--gap', type=int, choices=GAPS, default=0, help='Second Escape after this many ms')
    parser.add_argument('--supervised', type=Path, metavar='TOOLS', help='Launch on an authorized idle desktop')
    parser.add_argument('--app', type=Path, help='Isolated --testing bundle for supervised trials')
    args = parser.parse_args()
    if args.gap and args.case != 'escape':
        parser.error('--gap requires escape')
    folder = args.directory.resolve()/args.case
    if args.supervised:
        if not args.app or folder.exists():
            parser.error('Provide --app and choose a new case directory')
        os.umask(0o077)
        run(folder, args.app, args.supervised.resolve(), args.gap)
    elif args.app:
        parser.error('--app requires --supervised')
    print(json.dumps(score(folder, args.gap)))
