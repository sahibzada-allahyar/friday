#!/usr/bin/env python3
"""Score an AppKit arrow trial. Supply --app to launch the isolated test build."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
CASES = {"forward", "reverse", "shift", "focus", "drift", "cancel", "status", "offline"}
REVERSE = {"reverse", "status"}


def scenario(name):
    goal = "Select Bronze" if name in REVERSE else "Select Violet"
    events = [dict(at=680, text="/arrows " + goal)]
    if name == "status":
        events.append(dict(at=1175, text="What are you doing?"))
    if name != "offline":
        events.append(dict(at=5500, control="stop" if name == "cancel" else "approve"))
    return dict(duration=7200, cloud=name != "offline", pace=1, events=events)


def run(folder, app):
    from _trial import check_editor, test_bundle
    app = test_bundle(app)
    os.umask(0o077)
    folder.mkdir(mode=0o700, parents=True, exist_ok=False)
    with tempfile.TemporaryDirectory() as temp:
        work = Path(temp)
        target, guard = work / "Takeoff Notebook", work / "EditorGuard"
        for src, exe in (("Selection.swift", target), ("EditorGuard.swift", guard)):
            subprocess.run(["swiftc", "-swift-version", "5", "-parse-as-library", "-O",
                            "-module-cache-path", str(work / "modules"), str(HERE / src), "-o", str(exe)],
                           check=True)
        binaries = {"fixture": target, "binary": app / "Contents/MacOS/Takeoff", "guard": guard}
        hashes = {k: hashlib.sha256(exe.read_bytes()).hexdigest() for k, exe in binaries.items()}
        check_editor(app, guard)
        config = work / "selection.json"
        config.write_text(json.dumps(scenario(folder.name)))
        subprocess.run([sys.executable, "-B", str(HERE / "run.py"), str(config), str(folder),
                        "--app", str(app), "--operator", str(guard), "--fixture", str(target),
                        "--text", folder.name], check=True, stdout=subprocess.DEVNULL, timeout=45)
        for key, exe in binaries.items():
            check(hashes[key] == hashlib.sha256(exe.read_bytes()).hexdigest(), "Executable changed during trial")
            if key != "guard":
                check(hashes[key] == (folder / (key + ".sha256")).read_text().strip(), "Wrong trial executable")


def check(condition, message):
    if not condition:
        raise ValueError(message)


def score(folder):
    name = folder.name
    check(json.loads((folder / "scenario.json").read_text()) == scenario(name), "Wrong test scenario")
    check(not (folder / "operator.jsonl").read_text().strip(), "Operator intervention")
    app, pad = [[json.loads(line) for line in (folder / file).read_text().splitlines()]
                for file in ("events.jsonl", "truth.jsonl")]

    def events(tag):
        return [row for row in app if row["event"] == tag]

    def one(tag):
        matches = events(tag)
        check(len(matches) == 1, "Expected exactly one " + tag)
        return matches[0]

    check(not any(x["event"] in {"scenario_failed", "takeover", "transcript", "text_chunk", "request"} or
                  x.get("listening") for x in app), "Unexpected action or interruption")
    check(all(a["uptime_ms"] <= b["uptime_ms"] for a, b in zip(app, app[1:])), "Nonmonotonic app times")
    check(all(one("permissions")[key] for key in ("accessibility", "capture", "post")) and
          one("scenario_ready")["front"], "Missing access or focus")
    end = one("scenario_end")
    check(not end["active"] and end["frames"] > 0, "Incomplete trial")
    instruction = one("accepted")
    check(instruction["source"] == "typed" and not instruction["steering"], "Wrong instruction source")
    begin = instruction["uptime_ms"]
    check(all(a["ms"] <= b["ms"] for a, b in zip(pad, pad[1:])), "Receiver clock went backwards")
    start = 5 if name in REVERSE else 1
    count = 3 if name in REVERSE else 4 if name in {"forward", "shift"} else 0
    step = -1 if name in REVERSE else 1
    expected = 4 if name == "drift" else start + count * step
    check(pad[0]["event"] == "ready" and pad[0]["selected"] == start and pad[0]["first"], "Wrong start")
    last = pad[-1]
    check(last["event"] == "summary" and last["down"] == last["up"] == count and
          last["selected"] == expected and last["first"] == (name != "focus"), "Wrong final row, focus or key count")
    check([x["event"] for x in pad[1:-1]] == (["edge", "changed", "edge"] * count if count else
          ["changed", "drift"] if name == "drift" else ["drift"] if name == "focus" else []),
          "Wrong receiver event sequence")
    actions, applied, moved = events("action"), events("applied"), events("selection_moved")
    check(len(actions) == len(applied) == len(moved) == count and
          all(x["op"] == "key" for x in actions + applied) and all(x["remote"] for x in actions),
          "App and receiver disagree")
    result = dict(case=name, keys=count, selected=expected, frames=end["frames"])
    expected_stops = ["button", "hide"] if name == "cancel" else ["hide"]
    check([row["source"] for row in events("stopped")] == expected_stops, "Unexpected stop")
    check(all(x["revision"] == instruction["revision"] for kind in
          ("model_request", "review_required", "review_approved", "selection_moved", "action", "finished")
          for x in events(kind)), "An action was superseded")
    if name == "offline":
        check(not any(events(k) for k in ["model_request", "cost", "review_required", "review_approved", "finished"])
              and events("error") and not end["cost"], "Cloud-disabled request escaped")
        return result

    call = one("model_request")
    proposal = one("review_required")
    arrows = ["up"] * 3 if name in REVERSE else ["down"] * 4
    details = proposal["action"].splitlines()
    check(details and details[0] == 'Move the selection in "Takeoff Notebook"?' and
          details[-1] == " → ".join(arrows), "Wrong proposed app or keys")
    review = proposal["uptime_ms"]
    receipt = one("cost")
    check(call["images"] == 1 and call["bytes"] > 0 and
          begin <= call["uptime_ms"] <= receipt["uptime_ms"] <= review, "Expected one proposal and crop")
    check(math.isfinite(end["cost"]) and end["cost"] == receipt["usd"] >= 0, "Invalid usage")
    result.update(review_ms=round(review - begin, 2), reported_usd=end["cost"])
    if name == "cancel":
        stop, = [x for x in events("stopped") if x["source"] == "button"]
        quiet = last["ms"] - stop["began_ms"]
        check(review < stop["began_ms"] and quiet >= 1000 and not events("error") and
              not events("review_approved") and not events("finished"), "Stop did not cancel an active review")
        result.update(cancel_ms=round(stop["cancel_ms"], 2), observed_after_stop_ms=round(quiet, 2))
        return result

    permit = one("review_approved")["uptime_ms"]
    check(permit - review >= 2000, "Approval preceded the review lock")
    if not count:
        check(review < pad[-2]["ms"] < permit <= one("error")["uptime_ms"] and
              not events("finished"), "Expected refusal after a target change")
        return result
    check(not events("error") and one("finished")["uptime_ms"] >= moved[-1]["uptime_ms"], "Failed verification")
    if name == "status":
        reply = one("local_question")
        check(reply["status"] and call["uptime_ms"] < reply["uptime_ms"] < review, "Missed the planning interval")
        result["local_status_ms"] = round(reply["uptime_ms"] - begin, 2)
    for i, confirmation in enumerate(moved):
        down, change, up = pad[1 + 3*i:4 + 3*i]
        check(down["down"] and not up["down"] and down["code"] == up["code"] == (126 if step < 0 else 125)
              and all(x["first"] for x in (down, change, up)), "Wrong key, release or focus")
        check(down["selected"] == start + step*i and change["selected"] == up["selected"] == start + step*(i+1),
              "Incorrect intermediate row")
        check(permit <= down["ms"] <= change["ms"] <= up["ms"] <= confirmation["uptime_ms"] and
              permit <= actions[i]["uptime_ms"] <= applied[i]["uptime_ms"] <= confirmation["uptime_ms"],
              "Input before approval or before the previous confirmation")
        permit = confirmation["uptime_ms"]
    times = [x["ms"] for x in pad if x.get("down") is True]
    result.update(approval_to_first_ms=round(pad[2]["ms"] - one("review_approved")["uptime_ms"], 2),
                  gaps_ms=[round(b-a, 2) for a, b in zip(times, times[1:])],
                  verified_ms=round(permit - begin, 2))
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("folder", type=Path, help="Fresh trial path ending in " + ", ".join(sorted(CASES)))
    parser.add_argument("--app", type=Path, help="Launch with the standard --testing bundle")
    parser.add_argument("--cloud", action="store_true", help="Allow this paid trial with the synthetic table")
    args = parser.parse_args()
    if args.folder.name not in CASES:
        parser.error("Choose a supported case as the last path component.")
    if args.app:
        if args.cloud != (args.folder.name != "offline"):
            parser.error("Only the offline refusal check runs without --cloud.")
    elif args.cloud:
        parser.error("Omit --cloud when scoring.")
    try:
        if args.app:
            run(args.folder, args.app)
        print(json.dumps(score(args.folder)))
    except (KeyError, ValueError, IndexError, OSError, subprocess.SubprocessError) as error:
        raise SystemExit(f"Selection verification failed. {error}") from error
