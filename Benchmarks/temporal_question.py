#!/usr/bin/env python3
"""Create or evaluate one synthetic Notebook task. Does not launch the app."""
import argparse, json, pathlib, statistics

from stop_time import stop_began

SCHEDULE = (3.50, 4.69, 6.14)
PARAGRAPH = ("Riverside garden notes. Volunteers measured the north trail before breakfast. "
             "The four new plots along the path will need mulch and fresh seeds before planting. "
             "A second group mapped the irrigation line beside the walkway and marked two leaks. "
             "The garden team will review costs and choose a repair date after the next meeting.")
MODES = ("first", "second", "latest", "stop", "supersede", "replacement", "private", "nosequence")
REPLACEMENT = "North trail only."


def spec(case):
    if case not in MODES:
        raise ValueError(case)
    request = "/ask Watch for three changes to the four-digit number in the upper right. "
    if case in ("latest","stop","replacement","supersede"):
        request += "What is the final number now?"
    else:
        which = "second" if case == "second" else "first"
        request += f"What number appeared immediately after the {which} change?"
    request += " Give only four digits. Do not edit or interact."
    if case in ("second","supersede"):
        request = "Screen question, " + request.removeprefix("/ask ")
    events = [dict(at=350, text="type " + PARAGRAPH),
              dict(at=980, text="/status"), dict(at=1720, text=request)]
    duration = 15500
    if case == "stop":
        duration = 8200
        events.append(dict(at=3230, text="/ask stop"))
    if case == "supersede":
        events.append(dict(at=3210, text="/status"))
    if case == "replacement":
        duration = 8800
        events.extend((dict(at=3210, text="press cmd+a"),
                       dict(at=3820, text="type " + REPLACEMENT)))
    for t in [1330, 2320, 3030, 3660, 4230, 4750, 6110, 7090, 8190, 9450, 11070, 13710, 15000]:
        if t < duration - 360:
            events.append(dict(at=t, control="proof"))
    events.append(dict(at=duration - 130, control="sample"))
    return dict(duration=duration, pace=0, cloud=case != "private", shareSequence=case in ("first","second"),
                events=sorted(events, key=lambda e: e["at"]))


def read(path):
    return [json.loads(line) for line in path.read_text().splitlines() if line]


def trace(case, folder):
    events, truth = (read(folder / file) for file in ("events.jsonl", "truth.jsonl"))
    if json.loads((folder/"scenario.json").read_text()) != spec(case):
        raise ValueError("Scenario differs from the generated test")
    updates = [e for e in truth if e["event"] == "code"]
    if len(updates) != 3 or truth[0]["event"] != "ready" or truth[-1]["event"] != "summary":
        raise ValueError("Expected a complete Notebook trial with three independent code changes")
    if truth[0]["changes_s"] != list(SCHEDULE):
        raise ValueError("Unexpected code-change schedule")
    stamps = [e["uptime_s"] * 1000 for e in updates]
    scene = [e for e in events if e["event"] == "scene_change"]
    delays = [round(e["uptime_ms"] - stamp, 1) for e,stamp in zip(scene,stamps)]
    edits = [e for e in truth if e["event"] == "text"]
    times = [e["uptime_s"] * 1000 for e in edits]
    def count(lo, hi):
        return sum(lo < t < hi for t in times)
    by = lambda kind: [e for e in events if e["event"] == kind]
    requests = by("model_request")
    responses = by("cost")
    expected = {"first": 4, "second": 4, "latest": 1}.get(case, 0)
    final = truth[-1]["text"]
    matched = final == (REPLACEMENT if case == "replacement" else PARAGRAPH)
    if case == "stop":
        matched = bool(final) and final != PARAGRAPH and PARAGRAPH.startswith(final)
    status = [e for e in by("stopped") if e.get("source") != "hide"]
    stopped = stop_began(status[0]) if status else None
    dispatch = requests[0]["uptime_ms"] if requests else None
    received = responses[0]["uptime_ms"] if responses else None
    intervals = [count(a, b) for a,b in zip(stamps,stamps[1:])]
    after_stop = sum(t >= stopped for t in times) if stopped is not None else None
    if case == "stop":
        if len(status) != 1 or status[0]["source"] != "typed":
            raise ValueError("Missing or unexpected Stop")
        if (any(e["uptime_ms"] >= stopped for e in by("text_chunk")) or
                any("repeat" in e and e["uptime_s"] * 1000 >= stopped for e in truth)):
            raise ValueError("Key dispatched or received after Stop")
    elif status:
        raise ValueError("Unexpected Stop")
    edits_inflight = count(dispatch,received) if dispatch and received else None
    no_effects = not any(e["event"] in {"blur","button","moved","drop"} for e in truth)
    no_effects &= not truth[-1]["send_count"] and not any(e.get("listening") for e in events)
    no_effects &= not any(by(k) for k in ["click","review_required","takeover","planned","scenario_failed","error"])
    no_effects &= all(x["op"] in {"key","type"} for x in by("action"))
    passed = bool(times and matched and no_effects and by("scenario_end") and not by("scenario_end")[-1]["active"])
    if expected:
        passed &= (len(requests) == len(responses) == 1 and requests[0].get("question") is True and
                   requests[0].get("images") == expected and dispatch >= stamps[-1]
                   and min(intervals) > 0 and bool(edits_inflight)
                   and [e["count"] for e in scene] == [1,2,3] and all(0<=ms<500 for ms in delays))
    else:
        passed &= not requests and (case != "stop" or after_stop == 0)
        if case in ("private", "nosequence"):
            passed &= not scene
        else:
            passed &= len(scene) == 1 and all(0<=ms<500 for ms in delays)
    gaps = [v-u for u,v in zip(times,times[1:])]
    return dict(case=case, trace_pass=passed, observed_ms=delays, edits=len(times), text_match=matched,
                median_edit_gap_ms=round(statistics.median(gaps),1) if gaps else None,
                peak_edit_gap_ms=round(max(gaps),1) if gaps else None,
                image_counts=[r["images"] for r in requests], edits_between_updates=intervals,
                send_after_final_ms=round(dispatch-stamps[-1],1) if dispatch else None,
                edits_in_flight=edits_inflight, edits_after_stop=after_stop,
                stop_ms=status[0].get("cancel_ms") if status else None,
                reported_usd=sum(r["usd"] for r in responses),
                expected_ordinal={"first":1,"second":2,"latest":3}.get(case),
                proof_samples=[r["at"] for r in by("proof")], answer_requires_proof=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("case",choices=MODES)
    p.add_argument("--score",type=pathlib.Path)
    args = p.parse_args()
    result = trace(args.case,args.score) if args.score else spec(args.case)
    print(json.dumps(result,indent=2))
    if args.score and not result["trace_pass"]:
        raise SystemExit(1)
