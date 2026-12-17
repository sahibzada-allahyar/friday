"""Entirely synthetic receipts. No game, desktop, account, model or network."""
from copy import deepcopy
from itertools import groupby, product
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Benchmarks"))
from board_score import score, slide, transition, unique


def board(*rows):
    return [list(row) for row in rows] + [[0] * 4 for _ in range(4 - len(rows))]


def oriented(line, key):
    row = list(reversed(line)) if key in ("right", "down") else list(line)
    if key in ("up", "down"):
        return board(*([item, 0, 0, 0] for item in row))
    return board(row)


# Independent run-length oracle. A merged tile cannot merge again on the same move.
for sequence in product([0, 2, 4, 8, 16], repeat=4):
    expected = []
    points = 0
    for value, items in groupby(tile for tile in sequence if tile):
        pairs, leftover = divmod(len(list(items)), 2)
        expected.extend([2 * value] * pairs + [value] * leftover)
        points += 2 * value * pairs
    expected.extend([0] * (4 - len(expected)))
    for key in ("up", "right", "down", "left"):
        assert slide(oriented(sequence, key), key) == (oriented(expected, key), points)


def snapshot(ms, tiles, points=None):
    return dict(ms=ms, board=deepcopy(tiles), stable=True, playing=True, score=points)


def move(key, ms, before, after):
    return dict(event="move", key=key, ms=ms, before=before, after=after)


def run(*moves, stop=14850, end=19850):
    rows = [dict(event="start", ms=100, source="synthetic"), *deepcopy(moves)]
    if stop is not None:
        rows.append(dict(event="stop", ms=stop))
        rows[1:] = sorted(rows[1:], key=lambda row: row["ms"])
    return rows + [dict(event="end", ms=end, keydown_count=len(moves))]


a = board([2, 2, 2, 2])
b = board([4, 4, 0, 0], [2, 0, 0, 0])
c = board([0, 0, 0, 8], [0, 0, 0, 2], [4, 0, 0, 0])
first = move("left", 200, snapshot(110, a, 0), snapshot(6900, b, 8))
still = move("up", 7000, snapshot(6900, b, 8), snapshot(7250, b, 8))
last = move("right", 7400, snapshot(7250, b, 8), snapshot(14850, c, 16))
trace = run(first, still, last)
result = score(trace)
assert result["counts"] == {"valid": 2, "eligible_noop": 1}
assert result["source"] == "synthetic" and result["complete"] and result["stop_quiet"]
assert result["keys_at_or_after_stop"] == 0 and result["post_stop_hold_ms"] == 5000
assert result["first_6800_ms"] == round(1 / 6.8, 4)
assert result["next_7950_ms"] == round(1 / 7.95, 4)
assert result["combined_14750_ms"] == result["moves_per_s"] == round(2 / 14.75, 4)
assert score(run(first, stop=None, end=6900))["next_7950_ms"] is None
assert score(run(first, stop=None))["stop_quiet"] is None
assert not score(run(first, end=19849))["stop_quiet"]
assert not score(run())["stop_quiet"]
for stop in (199, 200):
    late = score(run(first, stop=stop))
    assert late["keys_at_or_after_stop"] == 1 and not late["stop_quiet"]
    assert not late["complete"] and late["moves_per_s"] is None
# An already delivered key may settle after Stop. It cannot earn pre-Stop throughput.
delayed = score(run(first, stop=201))
assert delayed["stop_quiet"] and delayed["valid_before_limit"] == 0
lost = run(first)
lost[-1]["keydown_count"] += 1
assert not score(lost)["stop_quiet"] and not score(lost)["complete"]

# A non-merging slide earns zero points and still requires exactly one spawn.
start = board([0, 2, 0, 4])
for value in [2, 4]:
    after = board([2, 4, 0, value])
    assert transition(start, "left", after) == ("valid", 0)
for bad in [board([2, 4, 0, 0]), board([2, 4, 2, 4]), board([2, 4, 0, 8]),
            board([4, 4, 0, 0]), board([2, 0, 4, 2]), start]:
    assert transition(start, "left", bad)[0] == "illegal"
assert transition(b, "up", c)[0] == "illegal"
stuck = board([2, 4, 2, 4], [4, 2, 4, 2], [2, 4, 2, 4], [4, 2, 4, 2])
assert score(run(move("left", 200, snapshot(150, stuck), snapshot(500, stuck))))["outcomes"] == ["terminal"]

# Unknown score samples do not exempt later readings from cumulative score consistency.
partial = run(first, still, last)
for row in partial[1:4]:
    for name in ["before", "after"]:
        del row[name]["score"]
assert score(partial)["complete"]
partial[3]["after"]["score"] = 12
assert score(partial)["outcomes"][-1] == "illegal"


def reject(change, kind, item=first):
    case = deepcopy(item)
    change(case)
    r = score(run(case))
    assert r["outcomes"] == [kind], r
    assert not r["complete"] and r["combined_14750_ms"] is None


for bad in [True, -2, 1, 2.0, 3, 6, "4", 2**64]:
    reject(lambda row: row["before"]["board"][0].__setitem__(0, bad), "invalid")
for bad in [[], [[2, 2], [0, 0]], board(), board([0, 0, 0, 2]), [0] * 16,
            board([8, 16, 32, 0]), board([2, 2**18, 0, 0]), board([2, 2**17, 2**17, 0])]:
    reject(lambda row: row["before"].update(board=bad), "invalid")
for bad in [True, -4, 3, 4.0, 12]:
    reject(lambda row: row["after"].update(score=bad), "invalid")
reject(lambda row: row["after"].update(score=4), "illegal")
reject(lambda row: row["after"].update(score=4), "illegal", still)
reject(lambda row: row.update(key="left right"), "invalid")
reject(lambda row: row["before"].update(ms=200), "not_observed")
reject(lambda row: row["after"].update(ms=200), "not_observed")
reject(lambda row: row["after"].update(ms=7249), "not_observed", still)
reject(lambda row: row["after"].pop("playing"), "not_observed", still)
reject(lambda row: row["before"].pop("playing"), "not_observed")
reject(lambda row: row["after"].update(stable=False), "not_observed")
reject(lambda row: row["before"]["board"][0].__setitem__(2, None), "not_observed")
reject(lambda row: row.pop("after"), "not_observed")
assert "discontinuity" in score(run(first, move("left", 7100, snapshot(6950, a), snapshot(7450, b))))["outcomes"]
overlap = run(first, still)
overlap[1]["after"]["ms"] = 7000
assert score(overlap)["outcomes"][0] == "not_observed"
for bad in [[], trace[::-1], [*trace[:-1], trace[-2], trace[-1]], [{**trace[0], "source": "unknown"}, *trace[1:]],
            [trace[0], {**first, "ms": float("nan")}, trace[-1]], [trace[0], {"event": "gap", "ms": 400}, trace[-1]]]:
    try:
        score(bad)
        raise AssertionError("Malformed evidence accepted")
    except ValueError:
        pass
try:
    json.loads('{"ms": 1, "ms": 2}', object_pairs_hook=unique)
    raise AssertionError("Repeated field accepted")
except ValueError:
    pass
print("Synthetic board scoring passed 2,500 directional merge checks and adversarial receipt tests.")
