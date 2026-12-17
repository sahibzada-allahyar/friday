"""Use generated events only. No application, account, desktop or network access."""
from copy import deepcopy
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Benchmarks"))
from selection import scenario, score


def event(tag, time, **fields):
    return dict(event=tag, uptime_ms=time, revision=1, **fields)


def received(tag, time, number, **fields):
    return dict(event=tag, ms=time, first=True, selected=number, **fields)


def evidence():
    commands = [
        event("permissions", 10, accessibility=True, capture=True, post=True),
        event("scenario_ready", 30, front=True),
        event("accepted", 710, source="typed", steering=False, value=""),
        event("model_request", 840, images=1, bytes=512),
        event("cost", 1010, usd=0.0001),
        event("review_required", 1100, action='Move the selection in "Takeoff Notebook"?\ndown → down → down → down'),
        event("review_approved", 5530),
    ]
    table = [received("ready", 0, 1)]
    for i in range(4):
        t = 5600 + i * 120
        commands += [event("action", t, op="key", remote=True), event("applied", t+75, op="key"),
                     event("selection_moved", t+76)]
        table += [received("edge", t+2, i+1, code=125, down=True), received("changed", t+3, i+2),
                  received("edge", t+5, i+2, code=125, down=False)]
    commands += [event("finished", 6100), event("scenario_end", 7230, active=False, frames=210, cost=0.0001),
                 event("stopped", 7240, source="hide")]
    table.append(received("summary", 9300, 5, down=4, up=4))
    return dict(events=commands, truth=table, operator=[])


def evaluate(rows):
    with TemporaryDirectory() as tmp:
        folder = Path(tmp) / "forward"
        folder.mkdir()
        (folder / "scenario.json").write_text(json.dumps(scenario("forward")))
        for name, lines in rows.items():
            (folder / (name + ".jsonl")).write_text("\n".join(map(json.dumps, lines)))
        return score(folder)


data = evidence()
result = evaluate(data)
assert result["selected"] == 5 and result["keys"] == 4 and result["gaps_ms"] == [120, 120, 120]
invalid = [
    lambda r: r["operator"].append(dict(intervention=True)),
    lambda r: r["events"][0].update(post=False),
    lambda r: r["events"][1].update(front=False),
    lambda r: r["events"][3].update(images=2),
    lambda r: r["events"].insert(4, r["events"][3]),
    lambda r: r["events"][4].update(usd=2),
    lambda r: r["events"].pop(4),
    lambda r: r["events"][5].update(action="Another app"),
    lambda r: r["events"][5].update(action='Move the selection in "Takeoff Notebook"?\nup → up → up'),
    lambda r: r["events"][5].update(action='Move the selection in "Takeoff Notebook Copy"?\ndown → down → down → down'),
    lambda r: r["events"][-1].update(source="button"),
    lambda r: r["events"][6].update(uptime_ms=1200),
    lambda r: r["events"][7].update(op="click"),
    lambda r: r["events"][8].update(uptime_ms=5900),
    lambda r: r["events"][9].update(revision=2),
    lambda r: r["truth"][1].update(ms=5100),
    lambda r: r["truth"][1].update(code=126),
    lambda r: r["truth"][2].update(first=False),
    lambda r: r["truth"][2].update(selected=4),
    lambda r: r["truth"][3].update(down=True),
    lambda r: r["truth"].pop(3),
    lambda r: r["truth"][-1].update(up=3),
    lambda r: r["truth"][-1].update(selected=1),
]
for index, mutate in enumerate(invalid):
    copy = deepcopy(data)
    mutate(copy)
    try:
        evaluate(copy)
    except ValueError:
        continue
    raise AssertionError(f"Accepted altered evidence {index}")
print(f"Reviewed arrows scored one generated movement and rejected {len(invalid)} altered traces.")
