"""Read one local FRIDAY run without contacting a provider."""
import argparse
import json
from pathlib import Path
from _audit import FOLDER, read_session

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("file", type=Path, nargs="?", help="Default is the latest test run")
parser.add_argument("--text", action="store_true", help="Include private commands, replies, errors and notes")
parser.add_argument("--through", type=int, help="Stop at this audit sequence number")
args = parser.parse_args()
path = args.file or max((f for f in FOLDER.glob("*.jsonl") if f.is_file() and not f.is_symlink()), default=None)
if not path:
    parser.exit(message="No test logs yet. Choose Start Test Session in FRIDAY.\n")
rows = read_session(path, parser, args)
print(path.name)
counts = dict.fromkeys(["accepted", "finished", "interrupted", "error", "test_note"], 0)
front = None
last_input = None
for row in rows:
    event = row["event"]
    if event in counts:
        counts[event] += 1
    if event in {"text_chunk", "cost", "preview"} or (event == "transcript" and not row.get("final")):
        continue
    command = row.get("command") or "-"
    details = [row[k] for k in ("source", "op", "phase", "build") if row.get(k)]
    if row.get("front_app") and row["front_app"] != front:
        front = row["front_app"]
        details.append("front=" + front)
    if event in {"error", "takeover", "interrupted"} and row.get("target_app"):
        details.append("target=" + row["target_app"])
    if event == "environment":
        details.extend(f"{k}={row[k]}" for k in ("mic", "screen", "accessibility", "input", "rapid", "cloud") if k in row)
    if event in {"click", "click_blocked"} and {"x", "y", "display"} <= row.keys():
        details.append(f"point=({row['x']:.1f},{row['y']:.1f}) display={row['display']}")
    if event == "click_observed" and {"target_changed", "screen_changed"} <= row.keys():
        details.append(f"target_changed={row['target_changed']} screen_changed={row['screen_changed']}")
    if event == "model_request":
        details.extend(f"{k}={row[k]}" for k in
                       ("turn", "images", "history_turns", "blocked_points", "prompt_bytes") if k in row)
    if event == "steer_timing" and {"duration_ms", "turn"} <= row.keys():
        details.append(f"after {row['turn']} keys, {row['duration_ms']:.1f} ms")
    if event == "input":
        last_input = (row.get("input_id"), row.get("text"))
    duplicate = event == "accepted" and last_input == (row.get("input_id"), row.get("text"))
    if args.text and not duplicate:
        details.extend(json.dumps(row[k], ensure_ascii=False) for k in ("text", "reason", "requested_app") if row.get(k))
    print(f"{row['ms']/1000:7.2f}s  #{command!s:>3}  {event:20}", *details)
print("  ".join(f"{k}={v}" for k, v in counts.items()))
