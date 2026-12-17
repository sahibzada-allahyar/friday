#!/usr/bin/env python3
"""Cross-check process output against receiver state and independently posted events."""
import argparse
import hashlib
import json
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument("evidence", type=Path, help="Parent directory of runner output folders")
parser.add_argument("--suffix", default="05", help="Run suffix, such as 05")
parser.add_argument("--operator-suffix", help="Separate suffix when operator needed a retry")
parser.add_argument("--cases", nargs="+", default=["operator", "control", "focus", "approval"],
                    choices=["operator", "control", "focus", "approval"])
args = parser.parse_args()


def load(path):
    return [json.loads(row) for row in path.read_text().splitlines() if row]


def select(rows, name, **kwargs):
    return [row for row in rows if row["event"] == name and all(row.get(k) == v for k, v in kwargs.items())]


def ms(num):
    return round(num, 2)


def score(path, case):
    app, truth = load(path / "events.jsonl"), load(path / "truth.jsonl")
    zero = select(app, "scenario_ready")[0]["uptime_ms"]
    for row in truth:
        row["ms"] = row["uptime_s"] * 1000 - zero
    checks, metrics = {}, {}
    final = select(truth, "summary")[0]
    editor = select(truth, "text")
    texts = [r["text"] for r in editor]
    errors = [r["reason"] for r in select(app, "error")]
    checks["fixture active through scenario"] = final["ms"] >= select(app, "scenario_end")[0]["ms"]
    checks["fixture foreground at start"] = select(app, "scenario_ready")[0]["front"]
    metrics["fixture_start_before_session_ms"] = ms(-truth[0]["ms"])
    metrics["fixture_end_ms"] = ms(final["ms"])
    metrics["stop_handler_ms"] = {row["source"]: ms(row["cancel_ms"]) for row in select(app, "stopped")}
    metrics["errors_observed"] = errors

    if case == "operator":
        op = load(path / "operator.jsonl")
        keys = [k for k in op if k["action"] == "panel_key" and k["ms"] < 4000]
        returns = [k for k in keys if k["text"] == "Return"]
        accepted = select(app, "accepted", source="typed")[1:]
        checks["operator typed two prompts through the panel"] = (
            "".join(k["text"] for k in keys) == "type revisedReturntype nextReturn" and
            [k["value"] for k in accepted] == ["type revised", "type next"])
        if checks["operator typed two prompts through the panel"]:
            metrics["return_to_app_accept_ms"] = [
                ms(a["uptime_ms"] - k["uptime_ms"]) for a, k in zip(accepted, returns)]
            metrics["overlapping_receiver_edits"] = len([
                r for r in editor if keys[0]["ms"] < r["ms"] < returns[0]["ms"]])
            checks["editor kept changing while user typed"] = (
                metrics["overlapping_receiver_edits"] >= 2 and accepted[0]["steering"])
            old = select(app, "text_chunk", revision=accepted[0]["revision"]-1)
            checks["no old posts after new command accepted"] = (
                bool(old) and max(r["uptime_ms"] for r in old) < accepted[0]["uptime_ms"])
            for item, word in zip(accepted, ("re", "ne")):
                match = next((e for e in editor if e["ms"] > item["ms"] and e["text"].endswith(word)), None)
                if match:
                    metrics.setdefault("accept_to_first_receiver_edit_ms", []).append(
                        ms(match["uptime_s"]*1000-item["uptime_ms"]))
        checks["editor received exact replacement and next command without prompt text"] = (
            any(t.endswith("revisednext") for t in texts) and "type revised" not in final["text"]
            and "STALE" not in final["text"])
        # pid-targeted input is distinct from global events. Preserve negative results.
        for marker, start, end, expected in [("OLDKEY",4500,4800,1), ("OLDMOUSE",6000,6550,1), ("OLDESC",7900,8500,2)]:
            attempted = sum(1 for k in op if k["action"].startswith("notebook_") and start < k["ms"] < end)
            checks["PID-targeted interruption suppressed " + marker] = marker not in final["text"] and attempted == expected
        if json.loads((path / "scenario.json").read_text()).get("panelStops"):
            for route, source, action, event, count, marker in [
                ("Escape", "escape", "panel_key", "Escape", 2, "LATEESC"),
                ("button", "button", "panel_button", "up", 1, "LATEBUTTON")
            ]:
                sent = [k for k in op if k["action"] == action and k["text"] == event]
                received = [row for row in select(app, "stopped", source=source) if row["ms"] > 11000]
                checks["panel " + route + " cancelled delayed typing"] = (
                    len(sent) == count and len(received) == 1 and marker not in final["text"])
                if sent and received:
                    metrics[route + "_post_to_stopped_ms"] = ms(received[0]["uptime_ms"] - sent[-1]["uptime_ms"])
        metrics["receiver_final_text"] = final["text"]

    if case == "control":
        replacement = select(app, "accepted", revision=2)[0]
        checks["typing steered without stale tail"] = (
            replacement["steering"] and any(t.endswith("•revised 🗒️") for t in texts)
            and not any("LAST-OLD" in t for t in texts)
            and max(x["ms"] for x in select(app, "text_chunk", revision=1)) < replacement["ms"])
        checks["literal stop in typed content was preserved"] = any(t.endswith("a bus stop sign") for t in texts)
        checks["typed stop suppressed delayed output"] = (
            bool(select(app, "stopped", source="typed")) and not any("LATE" in t for t in texts))
        downs = select(truth, "NSEventType(rawValue: 10)", key_code=123)
        ups = select(truth, "NSEventType(rawValue: 11)", key_code=123)
        checks["takeover released the held left arrow early"] = (
            len(downs) == len(ups) == 1 and 0 < ups[0]["ms"]-downs[0]["ms"] < 700)
        if downs and ups:
            metrics["left_held_ms"] = ms(ups[0]["ms"]-downs[0]["ms"])
        drops = select(truth, "drop")
        checks["button released interrupted drag then second drag succeeded"] = (
            [x["success"] for x in drops] == [False, True] and drops[-1]["distance_pt"] < 2
            and final["placed"] and len(select(truth, "grab", inside=True)) == 2)
        if drops:
            metrics["drag_distances_from_goal_pt"] = [ms(x["distance_pt"]) for x in drops]
        checks["scroll applied to the queue"] = final["queue_y"] == 420 and bool(select(truth, "scroll"))
        metrics["scroll_points"] = final["queue_y"]
        checks["annotation and clear were recorded"] = (
            bool(select(app, "applied", op="show", marks=1)) and bool(select(app, "clear", marks=0)))
        checks["duplicate was refused"] = any("More than one" in s for s in errors) and not final["choice"]
        checks["review blocked send while another command took over"] = (
            bool(select(app, "review_required")) and final["send_count"] == 0)
        checks["select all replaced the full editor"] = final["text"] == "REPLACED"
        stops = select(app, "stopped", source="escape")
        checks["double Escape cancelled a 4200 ms delay"] = (
            len(stops) == 1 and not any("LATE" in t for t in texts)
            and final["ms"]-stops[0]["ms"] >= 5000)
        if stops:
            metrics["observation_after_escape_ms"] = ms(final["ms"]-stops[0]["ms"])

    if case == "focus":
        tail = " one: résumé 👩🏽‍💻 — 東京"
        checks["Unicode and ZWJ typed after panel gained focus"] = ("Day"+tail in texts)
        checks["double click replaced one word"] = ("Plan"+tail in texts)
        checks["new note received multiline text"] = (
            final["draft"] == 2 and "Header\nLine two\nLine three" in texts)
        checks["raw coordinate Send was blocked"] = bool(select(app, "review_required")) and final["send_count"] == 0
        checks["spaced Escape strokes did not cancel"] = (
            len(select(app, "escape_once")) == 2 and not select(app, "stopped", source="escape")
            and any(t.endswith("ONCE") for t in texts))
        checks["hide cancelled work and next show accepted input"] = (
            final["text"] == "Header\nLine two\nLine threeONCEFinished" and not any("HIDDEN" in t for t in texts))
        checks["out-of-window click refused"] = any("outside" in s for s in errors)

    if case == "approval":
        gates = select(app, "review_required")
        send = select(truth, "button", id="send")
        changes = select(truth, "code")
        checks["review before named and coordinate Send and Return"] = (
            len(gates) >= 4 and "click" in gates[2]["action"] and "return" in gates[3]["action"])
        checks["changed screen invalidated first review"] = (
            len(changes) == 1 and gates[0]["ms"] < changes[0]["ms"] < 2510
            and any("changed" in s for s in errors))
        checks["early stale repeated and cancelled approvals left one local send"] = (
            len(send) == final["send_count"] == 1 and 5850 <= send[0]["ms"] < 6540)
        checks["duplicate refused and pin clicked"] = (
            any("More than one" in s for s in errors) and not final["choice"] and final["pin"])
        if send:
            metrics["only_local_send_ms"] = ms(send[0]["ms"])
    return {"run": path.name, "binary_sha256": (path / "binary.sha256").read_text().strip(),
            "scenario_sha256": hashlib.sha256((path / "scenario.json").read_bytes()).hexdigest(),
            "checks": checks, "metrics": metrics}


def run(case):
    suffix = (args.operator_suffix or args.suffix) if case == "operator" else args.suffix
    return score(args.evidence / ("review-" + case + suffix), case)


output = [run(case) for case in args.cases]
print(json.dumps({"trials": output, "failed": [
    {"run": item["run"], "check": check}
    for item in output for check, passed in item["checks"].items() if not passed
]}, indent=2, ensure_ascii=False, allow_nan=False))
