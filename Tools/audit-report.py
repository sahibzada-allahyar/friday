"""Render a private, local Markdown report for one FRIDAY QA log."""
import argparse
from collections import Counter, defaultdict
from pathlib import Path
from _audit import EVENT, FOLDER, open_log, read_session
import json
import os
import html
import tempfile
import math
import sys
from decimal import Decimal

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("file", type=Path)
parser.add_argument("--text", action="store_true", help="Include private commands, replies, notes and errors")
parser.add_argument("--through", type=int, help="Stop at this audit sequence number")
parser.add_argument("--include-debug", action="store_true", help="Also correlate sibling local debug files for legacy usage")
args = parser.parse_args()
try:
    path = args.file.parent.resolve(strict=True) / args.file.name
    if path.parent.stat().st_uid != os.getuid() or path.parent.stat().st_mode & 0o022:
        parser.error("Choose a private log directory owned by this user")
except (OSError, RuntimeError):
    parser.error("Cannot locate the selected log directory")
if args.include_debug and (path.parent != FOLDER or FOLDER.is_symlink() or FOLDER.parent.is_symlink()):
    parser.error("--include-debug requires a log in the local FRIDAY Tests directory")
events = read_session(path, parser, args)
start, end = events[0], events[-1]
debug = []
if args.include_debug and type(start.get("pid")) is int and start["pid"] > 0:
    for name in ("debug.jsonl.1", "debug.jsonl"):
        source = path.parent.parent / name
        if source.is_symlink() or not source.is_file():
            continue
        try:
            with open_log(source) as stream:
                for line in stream:
                    if not line.endswith(b"\n"):
                        break
                    try:
                        row = json.loads(line)
                    except (ValueError, RecursionError):
                        continue
                    if (not isinstance(row, dict) or row.get("pid") != start["pid"]
                            or not isinstance(row.get("time"), str)
                            or not start["time"] <= row["time"] <= end["time"]):
                        continue
                    kind = row.get("event")
                    if isinstance(kind, str) and EVENT.fullmatch(kind):
                        meta = {"event": kind}
                        cost = row.get("usd")
                        if type(cost) in (int, float) and 0 <= cost < 1e9 and math.isfinite(cost):
                            meta["usd"] = cost
                        debug.append(meta)
        except OSError:
            print("A local debug file could not be read", file=sys.stderr)
groups = defaultdict(list)
for e in events:
    groups[e.get("command", 0)].append(e)

def counts(rows):
    return Counter(e["event"] for e in rows)

def outcome(rows):
    names = counts(rows)
    for k in ["error", "interrupted"]:
        if names[k]:
            return k
    if not names["finished"]:
        return "pending"
    ops = {x["op"] for x in rows if x["event"] == "applied" and "op" in x}
    if ops == {"say"} or any(e.get("reply_only") for e in rows):
        return "reply only"
    if ops & {"open", "switch"}:
        return "app activated"
    if "verified" in names:
        return "verified step"
    return "dispatched"

def literal(value):
    return html.escape(str(value)).replace("|", "&#124;").replace("[", "&#91;").replace("]", "&#93;").replace("\n", " ")

def quote(value):
    return json.dumps(value, ensure_ascii=False)

summary = counts(events)
d = counts(debug)
lines = ["# FRIDAY QA · " + start["time"][:10], "", literal(start["build"]), "",
         f'From {start["time"]} through {end["time"]} · {end["event"]} · {len(events)} events',
         "", "Private local snapshot. A dispatched event does not prove the receiving app acted.", "",
         "## Outcomes", ""]
for result, n in Counter(outcome(rows) for i, rows in groups.items() if i).items():
    lines.append(f"- {n} {result}")
costs = [e["usd"] for e in events if e["event"] == "cost" and "usd" in e]
# Earlier builds recorded the amounts only in the local diagnostic stream.
if not costs and summary["cost"] and d["cost"] == summary["cost"]:
    costs = [e["usd"] for e in debug if e["event"] == "cost" and "usd" in e]
lines += ["", "## Model usage", "", f'{summary["model_request"]} requests']
if costs:
    amount = sum(Decimal(str(c)) for c in costs)
    lines.append("$" + f'{amount:.8f} reported across {len(costs)} cost events. Requests without a cost are excluded.')
elif summary["model_request"]:
    lines.append("No amounts available for this snapshot.")
lines += ["", "## Failures", ""]
for reason, n in Counter(e.get("reason", "Unknown") if args.text else e.get("code", "Unknown")
                         for e in events if e["event"] == "error").most_common():
    lines.append(f"- {n} × {literal(reason)}")
lines += ["", "## Command index", "", "Command | Foreground | Result | Attempts | Notes" + (" | Request" if args.text else ""),
          "---|---|---|---|---" + ("|---" if args.text else "")]
for cmd, rows in groups.items():
    if cmd == 0:
        continue
    request = next((e for e in rows if e["event"] == "accepted"), rows[0])
    ops = [e["op"] for e in rows if e["event"] in ("action", "proposed") and "op" in e and e["op"] not in ("say","wait","look","done")]
    label = ", ".join(dict.fromkeys(ops)) or "—"
    result = outcome(rows)
    if any(e["event"] == "click_observed" and e.get("screen_changed") is False for e in rows):
        result += " · no visible change"
    elif any(e["event"] == "review_screen_changed" for e in rows):
        result += " · screen changed after review"
    line = f'[{cmd}](#command-{cmd}) | {request.get("front_app","")} | {result} | {label} | {counts(rows)["test_note"]}'
    if args.text:
        line += " | <code>" + literal(request.get("text", "")) + "</code>"
    lines.append(line)
lines += ["", "## Event counts", "", "Event | Audit | Debug", "---|---:|---:"]
for k in sorted(summary.keys() | d.keys()):
    lines.append(f"{k} | {summary[k]} | {d[k]}")
lines += ["", "## Timeline", "", "Each note follows its associated command. Times are seconds since session start.",
          "Speech fragments have timing only in the raw log.", ""]
for row in events:
    event = row["event"]
    if event == "transcript" and not row.get("final"):
        continue
    if event == "accepted":
        cmd = row.get("command", 0)
        lines += ["", f'### Command {cmd}', "", f'{row.get("front_app","")} · {outcome(groups[cmd])}', ""]
    details = {k:v for k,v in row.items() if k not in
               ("command", "event", "ms", "seq", "text", "reason", "requested_app", "time", "build", "revision", "front_pid", "target_pid", "front_app","target_app","display")}
    if event in ("front_app_changed", "display_selected", "capture_started"):
        for k in ("front_app", "display"):
            details[k] = row.get(k)
    if args.text:
        details.update({k: row[k] for k in ("text", "reason", "requested_app") if k in row})
    suffix = " ".join(f"{k}={quote(v)}" for k,v in details.items())
    lines.append(f'    {row["ms"]/1000:7.2f}  {row["seq"]:4}  {event:20} {suffix}'.rstrip())
try:
    fd, dest = tempfile.mkstemp(dir=path.parent, prefix="FRIDAY-QA-", suffix=".private.md" if args.text else ".md")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
except OSError:
    parser.error("Could not create a private report beside the selected log")
print(dest)
