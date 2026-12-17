"""Read one local QA session. Only selected fields can reach a report."""
import json
import math
import os
from pathlib import Path
import re
import stat
import sys

FOLDER = Path.home() / "Library/Logs/FRIDAY/Tests"
NUMBERS = frozenset("""
    seq ms command input_id pid display code frame turn images age_ms duration_ms ttft_ms cancel_ms
    count final rapid listening cloud remote steering screen control mic observed new input accessibility
    history_turns blocked_points prompt_bytes window reply_only x y target_changed screen_changed usd
""".split())
TEXT_EVENTS = {"input", "accepted", "reply", "test_note", "transcript"}
EVENT = re.compile(r"[a-z][a-z0-9_]{0,63}")


def open_log(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise OSError("Select a regular log owned by this user")
        return os.fdopen(fd, "rb")
    except Exception:
        os.close(fd)
        raise


def read_session(path, parser, args):
    if args.through is not None and args.through < 1:
        parser.error("--through requires a positive sequence number")
    events = []
    try:
        with open_log(path) as stream:
            for index, line in enumerate(stream, start=1):
                if not line.endswith(b"\n"):
                    print("Incomplete final event ignored", file=sys.stderr)
                    break
                record = json.loads(line)
                if not isinstance(record, dict) or type(record.get("seq")) is not int or record["seq"] != index:
                    parser.error(f"Unexpected sequence at event {index}")
                event = record.get("event")
                if not isinstance(event, str) or not EVENT.fullmatch(event):
                    parser.error(f"Invalid event type at event {index}")
                if (index == 1) != (event == "session_started"):
                    parser.error("Select a single FRIDAY test session")
                row = {k: v for k, v in record.items() if k in NUMBERS and isinstance(v, (float, int))
                       and math.isfinite(v)}
                if type(row.get("ms")) is not int or row["ms"] < 0:
                    parser.error(f"Invalid elapsed time at event {index}")
                if "usd" in row and (type(row["usd"]) is bool or row["usd"] < 0):
                    del row["usd"]
                row.update(event=event, time=record.get("time", ""))
                if not isinstance(row["time"], str) or not re.fullmatch(r"[0-9TZ:.+-]+", row["time"]):
                    parser.error(f"Invalid timestamp at event {index}")
                for k in ("op", "source", "phase"):
                    value = record.get(k)
                    if isinstance(value, str) and re.fullmatch(r"[a-z_]{1,32}", value):
                        row[k] = value
                for k in ("front_app", "target_app"):
                    value = record.get(k)
                    if isinstance(value, str) and re.fullmatch(r"[\w.-]{1,255}", value):
                        row[k] = value
                if index == 1:
                    build = record.get("build")
                    row["build"] = build if isinstance(build, str) and build.isprintable() else "Unknown build"
                if args.text:
                    k = "text" if event in TEXT_EVENTS else {"error": "reason", "action": "requested_app"}.get(event)
                    if k and isinstance(record.get(k), str):
                        row[k] = record[k]
                events.append(row)
                if index == args.through or event == "session_ended":
                    break
    except (OSError, ValueError, OverflowError, RecursionError):
        parser.error("Cannot read this test session. Check the file and its JSON records.")
    if not events:
        parser.error("Select a FRIDAY test session")
    return events
