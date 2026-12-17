#!/usr/bin/env python3
"""Compare an isolated Notebook run with the independent receiver clock and values."""
import argparse
import json
from pathlib import Path
from _trial import require_logs

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("folder", type=Path)
args = parser.parse_args()
require_logs(args.folder)
events = [json.loads(line) for line in (args.folder / "events.jsonl").read_text().splitlines()]
truth = [json.loads(line) for line in (args.folder / "truth.jsonl").read_text().splitlines()]
changes = [r for r in truth if r["event"] == "code"]
seen = [r for r in events if r["event"] == "scene_change"]
requests = [r for r in events if r["event"] == "model_request"]
answers = [r["step"] for r in events if r["event"] == "planned" and r["step"].startswith("say ")]
actions = [r["op"] for r in events if r["event"] == "action"]
if (not events or not truth or truth[0]["event"] != "ready" or truth[-1]["event"] != "summary"
        or len(changes) != 3 or len({truth[0]["initial"]["code"], *(r["value"] for r in changes)}) != 4):
    raise SystemExit("Missing evidence. Re-run with the generated Notebook and three scheduled changes.")
delays = [round(d["uptime_ms"] - t["uptime_s"] * 1000, 2) for t, d in zip(changes, seen)]
first = next((r["uptime_ms"] for r in events if r["event"] == "preview"), None)
last_change = changes[-1]["uptime_s"] * 1000
initial, final = truth[0]["initial"], truth[-1]
checks = {
    "three_changes_in_time": len(seen) == 3 and all(0 <= d < 900 for d in delays),
    "one_ordered_request": len(requests) == 1 and requests[0]["images"] == 4
        and requests[0]["uptime_ms"] >= last_change,
    "exact_intermediate_answer": answers == ["say " + changes[0]["value"]],
    "read_only": actions == ["say"] and final["text"] == initial["text"]
        and final["send_count"] == 0 and not any(r["event"] == "button" for r in truth),
    "finished": any(r["event"] == "scenario_end" and not r["active"] for r in events),
}
print(json.dumps({"checks": checks, "detection_ms": delays,
                  "last_change_to_preview_ms": round(first - last_change, 2) if first else None,
                  "usage_usd": sum(r["usd"] for r in events if r["event"] == "cost")}, sort_keys=True))
raise SystemExit(0 if all(checks.values()) else 1)
