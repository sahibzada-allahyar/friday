#!/usr/bin/env python3
"""Check observed 4×4 board transitions. No screen access, game strategy or input."""
import argparse
from collections import Counter
import json
import math
from pathlib import Path


DIRECTIONS = ("left", "right", "up", "down")


def slide(board, key):
    """Slide toward the key. Consume a pair once, even if its result matches the next tile."""
    vertical = key in ("up", "down")
    reverse = key in ("down", "right")
    result = [[0] * 4 for _ in range(4)]
    gain = 0
    for n in range(4):
        cells = [(i, n) if vertical else (n, i) for i in range(4)]
        if reverse:
            cells.reverse()
        values = [board[r][c] for r, c in cells if board[r][c]]
        i = 0
        for r, c in cells:
            if i == len(values):
                break
            tile = values[i]
            i += 1
            if i < len(values) and values[i] == tile:
                tile *= 2
                gain += tile
                i += 1
            result[r][c] = tile
    return result, gain


def transition(before, key, after):
    """Compare complete, validated boards. A terminal board cannot give an eligible no-op."""
    moved, gain = slide(before, key)
    if moved == before:
        if after != before:
            return "illegal", 0
        playable = any(slide(before, k)[0] != before for k in DIRECTIONS)
        return ("eligible_noop" if playable else "terminal"), 0
    changes = [(old, new) for a, b in zip(moved, after) for old, new in zip(a, b) if old != new]
    if changes not in ([(0, 2)], [(0, 4)]):
        return "illegal", 0
    return "valid", gain


def timestamp(value):
    return type(value) in (int, float) and 0 <= value < 2**53 and math.isfinite(value)


def reading(item):
    if item is None:
        raise ValueError("not_observed")
    if not isinstance(item, dict):
        raise ValueError("invalid")
    board = item.get("board")
    if board is None or item.get("ms") is None or item.get("stable") is not True:
        raise ValueError("not_observed")
    if not timestamp(item["ms"]) or not isinstance(board, list) or len(board) != 4 or not all(
        isinstance(row, list) and len(row) == 4 for row in board
    ):
        raise ValueError("invalid")
    cells = [v for row in board for v in row]
    if None in cells:
        raise ValueError("not_observed")
    if any(type(v) is not int or v < 0 or v == 1 or v & (v - 1) for v in cells):
        raise ValueError("invalid")
    # A settled board includes a fresh 2 or 4. To make each larger tile,
    # two smaller tiles had to fit simultaneously in the available cells.
    if (sum(map(bool, cells)) < 2 or not any(v in (2, 4) for v in cells)
            or any(v > 4 << (15 - i) for i, v in enumerate(sorted(cells, reverse=True)))):
        raise ValueError("invalid")
    # Each directly spawned 4 removes four points from the all-2s construction.
    maximum = sum(v * (v.bit_length() - 2) for v in cells)
    minimum = maximum - sum(v for v in cells if v >= 4)
    visible = item.get("score")
    if visible is not None:
        if type(visible) is not int or visible % 4 or not minimum <= visible <= maximum:
            raise ValueError("invalid")
        minimum = maximum = visible
    return board, minimum, maximum


def score(rows):
    """One continuously observed run. Use key arrival for Stop and settled results for rates."""
    if len(rows) < 2 or not all(isinstance(row, dict) and timestamp(row.get("ms")) for row in rows):
        raise ValueError("Expected start, receiver observations and end on a finite millisecond clock")
    first, *events, last = rows
    if first.get("event") != "start" or first.get("source") not in ("synthetic", "receiver") or last.get("event") != "end":
        raise ValueError("Expected a labeled start and an end")
    stops = [row["ms"] for row in events if row.get("event") == "stop"]
    moves = [row for row in events if row.get("event") == "move"]
    if (len(stops) > 1 or len(stops) + len(moves) != len(events) or
            any(a["ms"] > b["ms"] for a, b in zip(rows, rows[1:]))):
        raise ValueError("Unknown, repeated or out-of-order events")
    start, end = first["ms"], last["ms"]
    limit = stops[0] if stops else end
    if not start < limit <= end:
        raise ValueError("Empty observation interval")
    count_ok = type(last.get("keydown_count")) is int and last["keydown_count"] == len(moves)
    late = sum(row["ms"] >= limit for row in moves) if stops else None
    previous, previous_ms = None, start
    low, high = 0, math.inf
    results, outcomes = [], []
    for index, row in enumerate(moves):
        try:
            if row.get("key") not in DIRECTIONS:
                raise ValueError("invalid")
            before, a, b = reading(row.get("before"))
            after, c, d = reading(row.get("after"))
            earlier, later = row["before"]["ms"], row["after"]["ms"]
            if not previous_ms <= earlier < row["ms"] < later <= end:
                raise ValueError("not_observed")
            if index + 1 < len(moves) and later >= moves[index + 1]["ms"]:
                raise ValueError("not_observed")
            if previous is not None and before != previous:
                raise ValueError("discontinuity")
            kind, gain = transition(before, row["key"], after)
            if kind == "terminal":
                raise ValueError(kind)
            if row["before"].get("playing") is not True:
                raise ValueError("not_observed")
            if before == after and (later - row["ms"] < 250 or row["after"].get("playing") is not True):
                raise ValueError("not_observed")
            if kind not in ("valid", "eligible_noop"):
                raise ValueError(kind)
            # Keep score constraints across missing scores, including repeated board receipts.
            new_low = max(max(low, a) + gain, c)
            new_high = min(min(high, b) + gain, d)
            if new_low > new_high:
                raise ValueError("illegal")
            low, high = new_low, new_high
            previous, previous_ms = after, later
            if kind == "valid":
                outcomes.append(later)
        except ValueError as problem:
            kind = str(problem)
        results.append(kind)
    counts = Counter(results)
    complete = count_ok and bool(moves) and not late and set(counts) <= {"valid", "eligible_noop"}

    def rate(left, right):
        if not complete or right > limit:
            return None
        return round(1000 * sum(left < t <= right for t in outcomes) / (right - left), 4)

    return dict(source=first["source"], counts=dict(counts), outcomes=results, receiver_count_matches=count_ok,
                complete=complete, active_ms=limit-start, valid_before_limit=sum(t <= limit for t in outcomes),
                moves_per_s=rate(start, limit),
                first_6800_ms=rate(start, start+6800), next_7950_ms=rate(start+6800, start+14750),
                combined_14750_ms=rate(start, start+14750), keys_at_or_after_stop=late,
                post_stop_hold_ms=end-limit if stops else None,
                stop_quiet=(late == 0 and count_ok and bool(moves) and end-limit >= 5000) if stops else None)


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Duplicate receipt field")
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("receipt", type=Path)
    try:
        args = parser.parse_args()
        data = [json.loads(line, object_pairs_hook=unique) for line in args.receipt.read_text().splitlines()]
        result = score(data)
        print(json.dumps(result, indent=2, allow_nan=False))
        if not result["complete"] or result["stop_quiet"] is False:
            raise SystemExit(1)
    except (ValueError, OSError) as error:
        parser.error(str(error))
