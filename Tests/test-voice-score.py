"""Check the replay scorer against generated records. No app, audio, or network."""
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Benchmarks"))
from score_voice import score

with TemporaryDirectory() as temp:
    folder = Path(temp)
    (folder / "binary.sha256").write_text("0" * 64)
    cues = [
        dict(prompt="left", first_ms=0, end_ms=100, reference_motion=True),
        dict(prompt="up", first_ms=400, end_ms=600, reference_motion=False),
        dict(prompt="left", first_ms=900, end_ms=1000, reference_motion=True),
    ]
    scenario = dict(events=[dict(audio="directions.wav")], audio_intervals=cues, cloud=False)
    (folder / "scenario.json").write_text(json.dumps(scenario))
    start = dict(event="voice_status", uptime_ms=1000, status="Listening to replay")
    end = dict(event="scenario_end", active=False, cost=0)
    events = [start, end]
    truth = []
    for time, key in [(1.2, 123), (1.85, 126), (2.14, 123)]:
        truth += [dict(event="key", uptime_s=time, key_code=key, repeat=False),
                  dict(event="arrow_draw", uptime_s=time + .02, key_code=key)]
    truth.append(dict(event="summary", send_count=0, uptime_s=3))

    def trial(rows=truth, report=events):
        for name, records in [("truth", rows), ("events", report)]:
            (folder / (name + ".jsonl")).write_text("".join(json.dumps(r) + "\n" for r in records))
        return score(folder)

    valid = trial()
    assert valid["passed"] and valid["matched_reference_n"] == 2
    assert valid["median_matched_end_to_draw_ms"] == 140
    for report in [[start], [*events, end], [start, dict(end, active=True)],
                   [start, dict(event="scenario_end", active=False)], [start, dict(end, cost=.01)],
                   [start, dict(event="model_request"), end]]:
        assert not trial(report=report)["passed"]
    for index, change in [(0, dict(repeat=True)), (1, dict(uptime_s=1.1)), (1, dict(uptime_s=1.9)),
                          (2, dict(uptime_s=1.325)), (3, dict(key_code=125)), (-1, dict(send_count=1))]:
        rows = truth.copy()
        rows[index] = dict(rows[index], **change)
        assert not trial(rows)["passed"]
    assert not trial([*truth[:2], *truth[4:]])["passed"]
    assert not trial([dict(truth[0], key_code=41), *truth])["passed"]

    scenario["voice_case"] = "halt"
    (folder / "scenario.json").write_text(json.dumps(scenario))
    stop = dict(event="stopped", source="voice", uptime_ms=1810, cancel_ms=8, began_ms=1800, listening=False)
    report = [start, stop, end]
    edits = [dict(event="text", uptime_s=1.4), dict(event="text", uptime_s=1.69),
             dict(event="summary", send_count=0, uptime_s=7)]
    assert trial(edits, report)["passed"]
    for t in (1.800, 1.801, 1.807, 1.811):
        assert not trial([*edits[:-1], dict(event="text", uptime_s=t), edits[-1]], report)["passed"]
    assert not trial(edits, [start, dict(event="text_chunk", uptime_ms=1801), stop, end])["passed"]
    del stop["began_ms"]
    assert trial(edits, report)["passed"]
    assert not trial([*edits[:-1], dict(event="text", uptime_s=1.803), edits[-1]], report)["passed"]
print("Voice scorer checked direction replay and Stop boundaries including legacy traces.")
