#!/usr/bin/env python3
"""Compare a primary visual task and a concurrent question. No GUI or API use in score mode."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
left = {'stagger':[2.60,3.88,5.34,9.40], 'tight':[2.52,2.94,3.31,8.28],
        'stop':[2.45,3.04,4.95,5.73], 'overlap':[2.46,3.06,3.73,4.78]}
right = {'stagger':[2.93,3.68,4.91], 'tight':[2.557,2.985,3.35],
         'stop':[2.71,3.32,5.22], 'overlap':[2.751,3.35,4.31]}
def spec(case):
    if case not in left:
        raise ValueError('Unexpected schedule')
    suffix=' Give only four digits. Do not edit or interact.'
    main='Watch for four changes to the four-digit number in the upper left. What is the final number on the left now?'
    side='/ask Watch for three changes to the four-digit number in the upper right. What number appeared on the right immediately after the second change?'
    events=[dict(at=120,control='proof'),dict(at=310,text=main+suffix),dict(at=930,text=side+suffix)]
    length={'stop':6700,'stagger':14500,'tight':13600,'overlap':10400}[case]
    if case == "stop":
        events.append(dict(at=3020,text="/ask stop"))
    else:
        events.append(dict(at=length-600,control='stop'))
    for t in [1510,2180,2710,3230,3930,4630,5250,6010,6770,7450,8210,9250,10860,12800]:
        if t < length-390:
            events.append(dict(at=t,control="proof"))
    for t in range(175,length-320,150):
        events.append(dict(at=t,control='sample'))
    events.append(dict(at=length-130,control='sample'))
    return dict(duration=length,cloud=True,shareSequence=True,pace=2,
                events=sorted(events,key=lambda e:e['at'])),right[case]


def read(folder, file):
    return [json.loads(row) for row in (folder/file).read_text(encoding="utf-8").splitlines()]


def run(folder, case, app):
    scenario, additional = spec(case)
    folder.mkdir(parents=True, mode=0o700)
    source = folder / "pressure.json"
    source.write_text(json.dumps(scenario))
    with tempfile.TemporaryDirectory() as work:
        fixture = Path(work) / "Takeoff Notebook"
        subprocess.run(["swiftc", "-O", str(HERE/"PressureNotebook.swift"), "-o", str(fixture)], check=True)
        times = ",".join(map(str, left[case] + additional))
        options = ["--app", str(app)] if app else []
        command = [sys.executable, "-B", str(HERE/"run.py"), str(source), str(folder),
                   "--proof-right", "--change", times, "--fixture", str(fixture), *options]
        subprocess.run(command, env=dict(os.environ, TAKEOFF_PRESSURE_SUPERVISED="yes"),
                       check=True, stdout=subprocess.DEVNULL)


def verify_frames(paths, target, codes):
    if any(p.is_symlink() or not p.is_file() for p in paths):
        raise ValueError("Missing scoped proof")
    args = ["swift", str(HERE/"PressureProof.swift"), *map(str,paths)]
    result = subprocess.check_output(args, text=True).splitlines()
    if len(result) != len(paths):
        raise ValueError("Incomplete proof analysis")
    answers, visible, mismatches = [], set(), 0
    for index, raw in enumerate(result):
        dashboard, label = json.loads(raw)
        visible.update(value for value in codes if value in dashboard)
        if re.search(r"change\s*3\s+at\b", label.lower()):
            tag = re.search(r"\+\s*(\d+[.,]\d)\s*s",label)
            if not tag or target not in label or any(c in label for c in codes if c != target):
                mismatches += 1
            else:
                answers.append((index, float(tag[1].replace(",","."))))
    return answers, len(visible) == len(codes), mismatches


def grade(folder, case):
    scenario, changes = spec(case)
    if json.loads((folder/"scenario.json").read_text()) != scenario:
        raise ValueError("Unexpected scenario")
    a = read(folder, "events.jsonl")
    t = read(folder, "truth.jsonl")
    if (t[0].get("changes_s") != changes or t[0].get("left_s") != left[case]
            or t[0].get("composition") is not True or t[-1].get("event") != "summary"):
        raise ValueError("Incorrect receiver or incomplete trial")
    events = lambda label: [e for e in a if e["event"] == label]
    accepted = events("accepted")
    if len(accepted) != 1:
        raise ValueError("Expected one primary task")
    origin = accepted[0]["uptime_ms"]
    at = lambda e: round(e["uptime_ms"] - origin, 1)
    clock = lambda e: round(e["uptime_s"]*1000-origin, 1)
    qty = {k:[e for e in t if e["event"]==k] for k in ("left","right")}
    if len(qty["left"]) != 4 or len(qty["right"]) != 3:
        raise ValueError("Incomplete receiver updates")
    codes = {t[0]["initial"]["code"], t[0]["initial"]["secondary"]}
    codes.update(e["value"] for group in qty.values() for e in group)
    if len(codes) != 9:
        raise ValueError("Expected nine unique readings")
    changes = {k:clock(v[-1]) for k,v in qty.items()}
    proofs = events("proof")
    if [r["at"] for r in proofs] != [e["at"] for e in scenario["events"] if e.get("control")=="proof"]:
        raise ValueError("Unexpected proof schedule")
    observed, visible, wrong = verify_frames([folder/f'desktop-{e["at"]}.png' for e in proofs],
                                             qty["right"][1]["value"], codes)
    main = [r for r in events("model_request") if not r.get("question")]
    side = [r for r in events("model_request") if r.get("question")]
    primary_ok = [s["step"] for s in events("planned") if s["step"].startswith("say ")] == [
        "say " + qty["left"][-1]["value"]]
    side_ok = bool(observed) and not wrong and all(abs(x*1000-changes["right"]) < 500 for _,x in observed)
    samples = events("sample")
    peak = frozen = 0
    for start, end in zip(samples, samples[1:]):
        frozen = frozen + at(end)-at(start) if start["frame"] == end["frame"] or not end["frame"] else 0
        peak = max(peak, frozen)
    stops = [s for s in events("stopped") if s.get("source") != "hide"]
    if len(stops)!=1 or not events("scenario_end") or not samples:
        raise ValueError("Incomplete stop evidence")
    cutoff = at(stops[0])
    deltas, complete = [], True
    # Match shared ordinals chronologically. Logs do not expose observer ID.
    for i in range(1,5):
        times = sorted(clock(r) for group in qty.values() for r in group[i-1:i] if clock(r)<cutoff)
        seen = sorted(at(r) for r in events("scene_change") if r.get("count")==i)
        complete &= len(times)==len(seen)
        deltas.extend(round(u-v,1) for u,v in zip(seen,times))
    safe = not any(events(k) for k in ("scenario_failed","error","takeover","click","review_required","text_chunk"))
    safe &= not any(r.get("listening") for r in a) and not any(r["op"]!="say" for r in events("action"))
    safe &= not any(t[-1].get(k) for k in ("send_count","text")) and not events("scenario_end")[-1]["active"]
    if case=="stop":
        answer = not main and not side and not observed and not wrong and not events("action")
        answer &= not any(at(e)>cutoff for e in events("scene_change"))
    else:
        answer = (primary_ok and side_ok and [e["images"] for e in main]==[1]
                  and [e["images"] for e in side]==[4] and at(main[0])>=changes["left"]
                  and at(side[0])>=changes["right"] and bool(events("finished")))
    passed = safe and visible and answer and complete and len(events("watch_value"))==2
    passed &= len(deltas)==(4 if case=="stop" else 7) and all(0<=d<450 for d in deltas)
    def timing(point, lane):
        if point is None:
            return None
        return {"from_primary_ms":point, "from_last_update_ms":round(point-changes[lane],1)}
    return dict(case=case, passed=passed, all_values_visible=visible, initial_task_answer=primary_ok,
                question_answer=side_ok, last_updates_from_task_ms=changes, frozen_samples_ms=round(peak,1),
                changes_ms=deltas if complete else None, frame_count=events("scenario_end")[-1]["frames"],
                primary_request=timing(at(main[0]) if main else None,"left"),
                side_request=timing(at(side[0]) if side else None,"right"),
                primary_preview=timing(at(events("preview")[0]) if events("preview") else None,"left"),
                side_first_sample=timing(at(proofs[observed[0][0]]) if observed else None,"right"),
                cancel_ms=round(stops[0]["cancel_ms"],1) if case=="stop" else None,
                images=[r["images"] for r in events("model_request")],
                usd_reported=sum(e["usd"] for e in events("cost")))


if __name__=="__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("case", choices=left)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--supervised-share-synthetic", action="store_true",
                        help="Start a live comparison with synthetic images on the tested model")
    args = parser.parse_args()
    os.umask(0o077)
    if args.supervised_share_synthetic:
        run(args.directory.resolve(),args.case,args.app)
    result = grade(args.directory.resolve(),args.case)
    print(json.dumps(result,indent=2))
    if not result["passed"]:
        raise SystemExit(1)
