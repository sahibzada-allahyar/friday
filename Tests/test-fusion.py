#!/usr/bin/env python3
"""Offline invariants for the paid replay scorer. No GUI, audio, capture, network or OCR."""
from copy import deepcopy
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'Benchmarks'))
from fusion import DRAFT, check_progress, check_editor_input, check_images, check_turns, plan, prompts


def rejected(action, *args):
    try:
        action(*args)
    except ValueError:
        return
    raise AssertionError('Unexpectedly accepted invalid evidence')


for spoken, first, stop in [(True, 8250, 13150), (False, 3600, 7900)]:
    words = prompts(spoken)
    cues = [dict(first_ms=words[0][0]+20, end_ms=first), dict(first_ms=stop+20, end_ms=stop+410)]
    spec, changes, ticks = plan(Path('private'), spoken, cues, 'synthetic')
    assert spec['singleSnapshotReplay'] and spec['spokenQuestion'] == spoken
    assert not spec['shareSequence'] and not spec['rapid'] and not spec.get('acoustic')
    assert len(changes) == 2 and len(ticks) == 11
    assert len([x for x in spec['events'] if 'text' in x]) == 2
    rejected(plan, Path('private'), spoken, [cues[0], cues[0]], 'synthetic')
    events = [dict(event='transcript', final=True, revision=1, value=text, uptime_ms=i*20)
              for i, (_, text) in enumerate(words)]
    hold = dict(event='key_pause', revision=1, uptime_ms=10)
    resume = dict(event='key_resume', revision=1, uptime_ms=12)
    posted = dict(event='text_chunk', revision=1, uptime_ms=15)
    head, tail = events
    assert check_turns(spoken, [head, hold, tail], 1, 22) == events
    parallel, _, _ = plan(Path('private'), spoken, cues, 'synthetic', concurrent=True)
    status, _, _ = plan(Path('private'), spoken, cues, 'synthetic', concurrent=True, progress=True)
    assert [e['text'] for e in status['events'] if 'text' in e][-1] == 'What are you doing?'
    assert parallel['expectedQuestion'] == spec['expectedQuestion'] and parallel['singleSnapshotReplay']
    if spoken:
        natural = dict(head, value=prompts(True, concurrent=True)[0][1])
        assert check_turns(True, [natural, tail], 1, 22, concurrent=True) == [natural, tail]
        rejected(check_turns, True, events, 1, 22, True)
    else:
        assert any(e.get('text') == 'Keep going. ' + spec['expectedQuestion'] for e in parallel['events'])
    assert check_turns(spoken, [head, hold, resume, posted, tail], 1, 22) == events
    for changed in ([head], [head, head, tail], [dict(head, value='unrelated'), tail],
                    [head, dict(tail, value='still going')], [head, hold, posted, tail], [head, resume, tail],
                    [head, dict(hold, event='cost', revision=2), tail]):
        rejected(check_turns, spoken, changed, 1, 22)

local = dict(event='local_question', status=True, revision=7, uptime_ms=45)
proof = dict(event='proof', uptime_ms=62)
summary = [('4089', 'At 4.2s • Typing • 0 steps complete')]
assert check_progress([local, proof], summary, True, 7, 40, 69) == 45
for items in ([local, local, proof], [proof], [dict(local, status=False), proof], [dict(local, revision=6), proof],
              [dict(local, uptime_ms=23), proof], [local, dict(proof, uptime_ms=42)]):
    rejected(check_progress, items, summary, True, 7, 40, 69)
rejected(check_progress, [local, proof], summary, False, 7, 40, 69)
rejected(check_progress, [local, proof], [('4089', '')], True, 7, 40, 69)

# Only evidence from the middle reading can be the answer. The displayed snapshot
# should still be that earlier reading after a new code appears. Stop must hide it.
codes = ['1205', '3481', '3054']
rows = [dict(uptime_ms=t) for t in (10, 100, 195, 250, 390)]
pairs = [('1205', ''), ('3481', ''), ('3481', 'Snapshot at +0.2s 3481'),
         ('3054', 'Snapshot at +0.2s 3481'), ('3054', '')]
args = (codes, [50, 210], 180, 300, 210)
assert check_images(rows, pairs, *args) == [195, 250]
rejected(check_images, rows, pairs[:-1] + [pairs[-2]], *args)
rejected(check_images, rows, pairs[:3] + [('3054', 'Snapshot at +0.2s 3054'), pairs[-1]], *args)
rejected(check_images, rows, pairs[:2] + [('3481', '3481')] + pairs[3:], *args)
for stamp in ('', '+0.1s', '+99.0s'):
    rejected(check_images, rows, pairs[:2] + [('3481', f'Snapshot at {stamp} 3481')] + pairs[3:], *args)

# Dispatch width, timing, key edges and caret progress are independent evidence.
pad, chunks = [], []
cursor = 0
for ms in (78, 100, 122, 144, 166, 201, 276, 351, 426):
    size = 8 if ms < 200 else 2
    cursor += size
    chunks.append(dict(utf16=size, revision=1, uptime_ms=ms))
    event = dict(key=True, key_code=0, flags=0, event_uptime_s=ms/1000)
    pad += [dict(event='NSEventType(rawValue: 10)', uptime_s=(ms+1)/1000, **event),
            dict(event='text', key=True, text=DRAFT[:cursor], selection_start=cursor, selection_length=0,
                 uptime_s=(ms+2)/1000),
            dict(event='NSEventType(rawValue: 11)', uptime_s=(ms+3)/1000, **event)]
pad.append(dict(event='summary', key=True, text=DRAFT[:cursor], selection_start=cursor, selection_length=0))
args = (chunks, dict(revision=1, uptime_ms=50), 200)
pad.insert(2, dict(event='scroll', uptime_s=.0805, view='notes', y=20))
_, result = check_editor_input(pad, *args, 440)
assert not result['burst_mismatches'] and not result['late_receiver']
for index, change in [(0, dict(event_uptime_s=4)), (1, dict(key=False)), (-1, dict(selection_start=0))]:
    wrong = deepcopy(pad)
    wrong[index].update(change)
    rejected(check_editor_input, wrong, *args, 440)
selection = dict(event='selection', start=8, length=0, uptime_s=.0795)
check_editor_input(pad[:1]+[selection]+pad[1:], *args, 440)
rejected(check_editor_input, pad[:-1]+[dict(selection, uptime_s=.9), pad[-1]], *args, 440)
for changed in (dict(view='queue'), dict(y=-2), dict(uptime_s=.082), dict(event='NSEventType(rawValue: 22)')):
    invalid = deepcopy(pad)
    invalid[2].update(**changed)
    rejected(check_editor_input, invalid, *args, 440)
_, result = check_editor_input(pad, *args, 427.5)
assert result['late_receiver'] == 2 and result['late_edits'] == 1 and not result['late_posts']
_, result = check_editor_input(pad, *args, 425)
assert result['late_receiver'] == 3 and result['late_posts'] == 1
_, result = check_editor_input(pad, chunks, args[1], 164, 440)
assert result['burst_mismatches'] == 1
print('Concurrent speech and snapshot scorer checks passed.')
