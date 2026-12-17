"""Offline integrity checks for reference-free, synthetic drawing traces."""
import json
import os
import sys
import tempfile
from copy import deepcopy
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Benchmarks'))
from score_custom import trial


def event(name, ms, **fields):
    return dict(event=name, uptime_ms=ms, revision=2, **fields)


def fixture(decline=False):
    lines = ['200 320 800 320', '200 540 800 540']
    spec = dict(cloud=False, events=[dict(text='/stroke ' + '; '.join(lines), at=900),
                                     dict(control='stop' if decline else 'approve', at=4100)])
    proposal = 'Add marks to this pad?\n' + '\n'.join('stroke ' + line for line in lines)
    events = [event('accepted', 900, source='typed'), event('review_required', 1000, action=proposal)]
    raw, phases, cells = [], [], []
    if decline:
        events.append(event('stopped', 4104, source='button', cancel_ms=4))
    else:
        events += [event('review_approved', 4102), event('stroke_reviewed', 4140, count=2)]
        for i, y in enumerate([112, 266]):
            t = 4160 + 800*i
            events += [event('action', t, op='stroke'), event('stroke_observed', t+350),
                       event('applied', t+390, op='stroke')]
            for kind, phase, x, ms in [(1, 'down', 100, t+80), (6, 'drag', 460, t+120), (2, 'up', 460, t+160)]:
                raw.append(dict(kind=kind, id=i, count=1, err=0, dx=x, dy=y, ms=ms, created=ms-1))
                phases.append(dict(phase=phase, event=i, x=x, y=y, ms=ms+.1))
            cells.extend(280 * (y//2) + j for j in range(50, 230))
        events.append(event('finished', 5530))
    events += [event('scenario_end', 7600, active=False, cost=0), event('stopped', 7612, source='hide')]
    view = dict(mode='draw-decline' if decline else 'draw-pair', raw=raw,
                canvas=dict(phases=phases, cells=cells, tracking=False))
    return events, view, spec


def interruption(steer=False):
    events, view, spec = fixture()
    events = events[:5]
    events[0]['steering'] = False
    events.append(event('interrupted', 4600))
    view['mode'] = 'draw-pair-steer' if steer else 'draw-pair-stop'
    # Retain only the start of line one. Its sole up balances the interrupted drag.
    view['raw'] = view['raw'][:3]
    view['canvas']['phases'] = view['canvas']['phases'][:3]
    view['canvas']['cells'] = view['canvas']['cells'][:60]
    for i, t in [(1, 4590), (2, 4604)]:
        view['raw'][i].update(dx=220, ms=t, created=t-1)
        view['canvas']['phases'][i].update(x=220, ms=t+.1)
    if steer:
        spec['events'].append(dict(text='/stroke 250 750 750 750', at=4600))
        events += [event('accepted', 4603, source='typed', steering=True),
                   event('review_required', 4720, action='Add marks to this pad?\nstroke 250 750 750 750'),
                   event('interrupted', 7500)]
        for e in events[-3:]:
            e['revision'] += 1
    t = 7500 if steer else 4600
    spec['events'].append(dict(control='stop', at=t))
    events += [event('stopped', t+9, source='button', cancel_ms=10),
               event('scenario_end', t+1700, active=False, cost=0)]
    for e in events[-2:]:
        e['revision'] += 2 if steer else 1
    return events, view, spec


def board(stopped=False):
    seconds = 4 if stopped else 5
    mode = 'grid-stop' if stopped else 'grid-smoke'
    identity = dict(pid=42, window_id=47)
    Path('ready').write_text(json.dumps(dict(pid=42, id=47)))
    rows = [dict(event='ready', duration_s=seconds, side_pt=560, **identity),
            dict(event='draw', index=0, col=1, row=2, uptime_s=1, t_ms=0),
            dict(event='hit', index=0, col=1, row=2, uptime_s=1.1, t_ms=100,
                 event_uptime_s=1.08, reaction_ms=100, x_pt=50, y_pt=85),
            dict(event='draw', index=1, col=5, row=4, uptime_s=1.12, t_ms=120),
            dict(event='summary', reason='timer', hits=1, misses=0, early_clicks=0,
                 elapsed_s=seconds, clicks_per_minute=60 / seconds, mean_reaction_ms=100)]
    Path('truth.jsonl').write_text(''.join(json.dumps(e) + '\n' for e in rows))
    pos = dict(dx=50, dy=85, id=1, err=0, count=1)
    raw = [dict(kind=1, created=1080, ms=1090, **pos), dict(kind=2, created=1090, ms=1110, **pos)]
    cues = [dict(at=900, text='Track the square')]
    events = [event('accepted', 900, source='typed'), event('action', 930, op='track')]
    if stopped:
        cues.append(dict(at=1105, control='stop'))
        events.append(event('stopped', 1110, source='button', cancel_ms=5))
    else:
        events += [event('target_relocated', 1200, frame=5), event('tracking_end', 5900, clicks=1),
                   event('applied', 5901, op='track')]
    events.append(event('scenario_end', 6400, active=False, cost=0))
    return events, dict(mode=mode, raw=raw), dict(cloud=False, events=cues)


def replay(events, view, spec):
    Path('events').write_text(''.join(json.dumps(e) + '\n' for e in events))
    Path('view').write_text(json.dumps(view))
    Path('spec').write_text(json.dumps(spec))
    return trial()


def early_application(events, view, spec):
    applied = events.pop(4)
    applied['uptime_ms'] = 950
    events.insert(2, applied)


def reject(change, variant=False, make=fixture):
    data = make(variant)
    change(*data)
    try:
        replay(*data)
    except ValueError:
        return
    raise AssertionError('Accepted corrupted trace at line %d' % change.__code__.co_firstlineno)


base = Path.cwd()
with tempfile.TemporaryDirectory() as folder:
    try:
        os.chdir(folder)
        result = replay(*fixture())
        assert result['approval_to_revalidation_ms'] == 38
        assert [s['approval_to_verified_ms'] for s in result['strokes']] == [448, 1248]
        assert replay(*fixture(True))['attempts'] == 0
        reject(lambda e, v, s: e.pop(2))
        reject(lambda e, v, s: e.pop(3))
        reject(lambda e, v, s: e.insert(2, deepcopy(e[2])))
        reject(lambda e, v, s: e[2].update(revision=1))
        reject(lambda e, v, s: e[2].update(uptime_ms=2800))
        reject(lambda e, v, s: e.insert(3, e.pop(2)))
        reject(lambda e, v, s: e[1].update(action=e[1]['action'] + '\nstroke 1 2 3 4'))
        reject(lambda e, v, s: s['events'][1].update(control='stop'))
        reject(lambda e, v, s: v['raw'][0].update(created=4100))
        reject(lambda e, v, s: e[5].update(uptime_ms=4319))
        reject(lambda e, v, s: e.insert(7, e.pop(10)))
        reject(lambda e, v, s: v['canvas']['phases'][1].update(ms=4340))
        reject(lambda e, v, s: e.insert(2, event('review_approved', 4102)), True)
        reject(lambda e, v, s: e.insert(3, event('finished', 4150)), True)
        assert replay(*interruption())['interrupt_to_release_ms'] == 5.1
        assert replay(*interruption(True))['interrupt_to_new_review_ms'] == 120
        for steer in (False, True):
            for change in [
                lambda e, v, s: e.pop(2),
                lambda e, v, s: e.insert(5, event('applied', 4500, op='stroke')),
                lambda e, v, s: v['canvas']['phases'][1].update(ms=4601),
                lambda e, v, s: v['canvas']['phases'][2].update(ms=4720),
                lambda e, v, s: v['raw'][2].update(ms=4598),
                lambda e, v, s: e[-1].update(uptime_ms=e[-2]['uptime_ms'] + 999),
            ]:
                reject(change, steer, interruption)
        reject(lambda e, v, s: e[6].update(steering=False), True, interruption)
        reject(lambda e, v, s: e[7].update(revision=2), True, interruption)
        reject(lambda e, v, s: e.insert(8, event('review_approved', 7100)), True, interruption)
        reject(lambda e, v, s: e[7].update(uptime_ms=6000), True, interruption)
        assert replay(*board())['relocations'] == 1
        assert replay(*board(True))['cleanup_ups'] == 1
        # The monitor saw the down at 1090, but the receiver hit occurs at 1100.
        reject(lambda e, v, s: e[2].update(uptime_ms=1100), True, board)
        reject(lambda e, v, s: e[2].update(began_ms=1099), True, board)
        reject(lambda e, v, s: e[2].update(began_ms=1108), True, board)
        reject(lambda e, v, s: e[-2].update(began_ms=4589), False, interruption)
        reject(lambda e, v, s: e.insert(2, event('finished', 1101)), True, board)
        reject(lambda e, v, s: s['events'][-1].update(control='approve'), True, board)
        reject(lambda e, v, s: v['raw'][0].update(created=1091), False, board)
        reject(early_application, False, board)
        print('Passed four drawing and two board traces plus 38 invalid-trace checks')
    finally:
        os.chdir(base)
