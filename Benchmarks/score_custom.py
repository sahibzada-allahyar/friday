"""Reconcile one supervised trial. Read only the temporary host, app and receiver files."""
import json
from math import hypot
from pathlib import Path

from score_grid import check, score
from stop_time import stop_began


def rows(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines()]


def selected(events, name):
    return [e for e in events if e['event'] == name]


REPLACEMENTS = {'grid-shape': 'circle', 'grid-tint': 'tint', 'grid-size': 'smaller'}


def grid(raw, events, start, stop_at, shifted, mode):
    stopped = stop_at is not None
    result = score(Path('truth.jsonl'))
    meta, *truth, end = rows('truth.jsonl')
    ready = json.loads(Path('ready').read_text())
    check((meta['pid'], meta['window_id']) == (ready['pid'], ready['id']), 'Wrong receiver')
    check(end['reason'] == 'timer' and not result['misses_inside_view'] and not result['early_clicks'], 'Miss or abort')
    hits, draws = selected(truth, 'hit'), selected(truth, 'draw')
    stamps = [x['uptime_s'] * 1000 for x in hits]
    period = meta['duration_s'] * 1000
    seconds = 60 if mode in ('grid-fast', 'grid-balanced') else 5 if mode == 'grid-smoke' else 4
    check(meta['duration_s'] == seconds and draws[0]['uptime_s'] * 1000 >= start and
          (shifted or start <= stamps[0] < start + period), 'Wrong time window')
    check(len(raw) == 2 * len(hits) and len(draws) == len(hits) + 1, 'Unmatched input or target')
    for d, u, hit, draw in zip(raw[::2], raw[1::2], hits, draws):
        check((d['kind'], u['kind']) == (1, 2) and d['id'] == u['id'] and
              draw['uptime_s'] * 1000 <= d['created'] <= d['ms'] <= hit['uptime_s'] * 1000 <= u['ms'] and
              d['dx'] == u['dx'] == hit['x_pt'] and d['dy'] == u['dy'] == hit['y_pt'] and
              abs(hit['event_uptime_s'] * 1000 - d['created']) < .01, 'Mismatched click callback')
    moves = selected(events, 'target_relocated')
    if stopped:
        # A raw down can enter the event monitor before the actual hit callback.
        check(stamps[-1] < stop_at and all(m['uptime_ms'] < stop_at for m in moves),
              'Hit or confirmation after Stop')
    if mode in REPLACEMENTS:
        check(len(hits) == 3 and len(moves) == 2 and
              [d['appearance'] for d in draws] == ['original'] * 3 + [REPLACEMENTS[mode]],
              'Replacement missing or clicked')
        error, = selected(events, 'error')
        check(draws[-1]['uptime_s'] * 1000 <= error['uptime_ms'], 'Refusal before replacement')
    else:
        check(len(hits) - int(stopped) <= len(moves) <= len(hits), 'Unconfirmed hit')
    for i, move in enumerate(moves):
        check(draws[i+1]['uptime_s'] * 1000 <= move['uptime_ms'] and
              (i+1 == len(stamps) or move['uptime_ms'] <= raw[2*i+2]['created']) and
              (not i or move['frame'] > moves[i-1]['frame']), 'Stale relocation')
    finished = selected(events, 'tracking_end')
    if stopped or shifted or mode in REPLACEMENTS:
        check(not finished, 'Unexpected tracking completion')
    else:
        applied, = selected(events, 'applied')
        check(len(finished) == 1 and finished[0]['clicks'] == len(hits) and
              max(start + period, moves[-1]['uptime_ms']) <= finished[0]['uptime_ms'] <= applied['uptime_ms'],
              'Incomplete or premature tracking result')
    result.update(accepted_window_hits=sum(start <= t < start + period for t in stamps),
                  accepted_to_draw_ms=round(draws[0]['uptime_s'] * 1000 - start, 3),
                  accepted_to_first_hit_ms=round(stamps[0] - start, 3) if hits else None,
                  relocations=len(moves), down=len(hits), up=len(hits))
    if period == 60000:
        check(result['full_minute'], 'Incomplete minute')
        result['hits_per_10s_from_accept'] = [sum(t <= s - start < t+10000 for s in stamps) for t in range(0, 60000, 10000)]
    return result


def segment(step):
    x0, y0, x1, y1 = map(int, step.split()[1:])
    x, y, vx, vy = x0*.6 - 20, y0*.7 - 112, (x1-x0)*.6, (y1-y0)*.7

    def project(px, py):
        t = min(1, max(0, ((px-x)*vx + (py-y)*vy) / (vx*vx + vy*vy)))
        return t, hypot(px-x-t*vx, py-y-t*vy)

    return x, y, vx, vy, project


def drawing(raw, canvas, spec, stopped, shifted):
    phases, ink = canvas['phases'], canvas['cells']
    check(not canvas['tracking'] and len(raw) == len(phases), 'Held button or missing callback')
    if shifted:
        check(not phases and not ink, 'Unexpected drawing')
        return {}
    check(len(raw) > 2 and len({e['id'] for e in raw}) == 1, 'Missing or split gesture')
    for e, p, kind in zip(raw, phases, [1] + [6] * (len(raw) - 2) + [2]):
        check(e['kind'] == kind and p['phase'] == {1:'down', 6:'drag', 2:'up'}[kind] and
              e['id'] == p['event'] and e['dx'] == p['x'] and e['dy'] == p['y'] and
              p['ms'] >= e['ms'], 'Mismatched drawing callback')
    check(all(p['ms'] <= e['ms'] for p, e in zip(phases, raw[1:])), 'Out-of-order drawing callback')
    step, = [s for e in spec['events'] for s in e.get('steps', [])]
    x, y, vx, vy, project = segment(step)
    points = [(p['x'], p['y']) for p in phases]
    path = [project(*p) for p in points]
    start_error = hypot(points[0][0]-x, points[0][1]-y)
    end_error = hypot(points[-1][0]-x-vx, points[-1][1]-y-vy)
    error = max(d for _, d in path)
    check(start_error <= 1.5 and error <= 1.5 and points[-2] == points[-1] and
          all(a[0] <= b[0]+.001 for a, b in zip(path, path[1:])), 'Stroke off course or release jumped')
    pixels = [project(2*(k % 280)+1, 2*(k // 280)+1) for k in ink]
    coverage = len({min(99, int(100*t)) for t, d in pixels if d < 5})
    check(ink and max(d for _, d in pixels) < 6.5, 'Missing ink or spill')
    check((coverage < 96 and end_error > 1.5) if stopped else (coverage >= 96 and end_error <= 1.5), 'Wrong stroke extent')
    return dict(down=1, drag=len(raw)-2, up=1, held=False, ink_samples=len(ink), coverage_pct=coverage,
                path_error_pt=round(error, 3), endpoint_error_pt=round(end_error, 3),
                duration_ms=round(phases[-1]['ms'] - phases[0]['ms'], 3))


def proposal(request, accepted, review, count):
    check(request['text'].startswith('/stroke ') and accepted['source'] == 'typed', 'Wrong drawing input')
    steps = ['stroke ' + s.strip() for s in request['text'][8:].split(';')]
    lines = review['action'].lower().splitlines()
    check(len(steps) == count and accepted['uptime_ms'] <= review['uptime_ms'] and
          'Add marks' in review['action'] and accepted['revision'] == review['revision'] and
          [line for line in lines if line.startswith('stroke ')] == steps == lines[-count:], 'Invalid proposal')
    return steps


def interrupted(view, spec, events, end):
    steer = view['mode'] == 'draw-pair-steer'
    raw, canvas, cues = view['raw'], view['canvas'], spec['events']
    # interrupted precedes release and the generation increment in Session.invalidate.
    names = ['accepted', 'review_required', 'review_approved', 'stroke_reviewed', 'action', 'interrupted']
    revisions = [0] * len(names)
    if steer:
        names += ['accepted', 'review_required', 'interrupted']
        revisions += [1] * 3
    names += ['stopped', 'scenario_end']
    revisions += [2 if steer else 1] * 2
    records = [e for e in events if e['event'] in names and
               not (e['event'] == 'stopped' and e['uptime_ms'] > end['uptime_ms'])]
    forbidden = ('finished', 'applied', 'stroke_observed', 'error', 'pointer_unconfirmed', 'takeover')
    check([e['event'] for e in records] == names and not any(selected(events, k) for k in forbidden) and
          [e['revision'] - records[0]['revision'] for e in records] == revisions, 'Unexpected lifecycle')
    accepted, review, approval, ready, action, changed = records[:6]
    stop = records[-2]
    steps = proposal(cues[0], accepted, review, 2)
    check(len(cues) == (4 if steer else 3) and cues[1]['control'] == 'approve' and cues[-1]['control'] == 'stop'
          and not accepted['steering'] and approval['uptime_ms'] >= review['uptime_ms'] + 2000
          and ready['count'] == 2 and action['op'] == 'stroke', 'Invalid interrupted batch')
    began = stop_began(stop)
    cut = changed['uptime_ms'] if steer else began
    quiet = end['uptime_ms'] - stop['uptime_ms']
    check(stop['source'] == 'button' and stop['cancel_ms'] >= 0 and quiet >= 1000 and
          began <= records[-3]['uptime_ms'] <= stop['uptime_ms'], 'Missing Stop or quiet interval')
    result = drawing(raw, canvas, {'events':[{'steps':[steps[0]]}]}, True, False)
    phases = canvas['phases']
    check(all(e['count'] == 1 and e['err'] < .005 for e in raw) and
          action['uptime_ms'] <= raw[0]['created'] <= raw[0]['ms'] and
          phases[-2]['ms'] < cut <= raw[-1]['ms'] <= phases[-1]['ms'] <= cut + 100,
          'Missed interruption, late drag or missing release')
    if steer:
        replacement, fresh = records[6:8]
        check(replacement['steering'] and proposal(cues[2], replacement, fresh, 1)[0] not in steps and
              fresh['uptime_ms'] + 2000 <= began, 'Missing fresh review or premature decline')
        result['interrupt_to_new_review_ms'] = round(fresh['uptime_ms'] - cut, 3)
    return dict(result, mode=view['mode'], reviews=2 if steer else 1, attempts=1, verified=0,
                interrupt_to_release_ms=round(phases[-1]['ms'] - cut, 3),
                cancel_ms=round(stop['cancel_ms'], 3), observation_ms=round(quiet, 3))


def reviewed(view, spec, events, accepted, end):
    raw, canvas = view['raw'], view['canvas']
    review, = selected(events, 'review_required')
    request, decision = spec['events']
    decline = view['mode'] == 'draw-decline'
    steps = proposal(request, accepted, review, 2)
    check(decision['control'] == ('stop' if decline else 'approve') and not canvas['tracking'] and
          not any(selected(events, k) for k in ('error', 'pointer_unconfirmed', 'takeover')), 'Invalid review')
    approvals, validated, sent, seen, applied, finished = [selected(events, k) for k in
        ('review_approved', 'stroke_reviewed', 'action', 'stroke_observed', 'applied', 'finished')]
    stops = [e for e in selected(events, 'stopped') if e['uptime_ms'] <= end['uptime_ms']]
    result = dict(mode=view['mode'], reviews=1, attempts=len(sent), verified=len(applied))
    if decline:
        stop, = stops
        check(stop['source'] == 'button' and review['uptime_ms'] < stop['uptime_ms'] and
              not any([raw, canvas['phases'], canvas['cells'], approvals, validated, sent, seen, applied, finished]),
              'Input or completion without approval')
        return result
    # The decision precedes a fresh surface check. Time from the actual
    # approval, and never let revalidation stand in for the user's decision.
    approval, = approvals
    ready, = validated
    done, = finished
    chain = [accepted, review, approval, ready]
    for a, observed, committed in zip(sent, seen, applied):
        chain.extend([a, observed, committed])
    chain.extend([done, end])
    check(approval['uptime_ms'] >= review['uptime_ms'] + 2000 and
          all(e['revision'] == accepted['revision'] for e in chain) and
          [e for e in events if e in chain] == chain, 'Stale, early or out-of-order approval')
    check(not stops and ready['count'] == len(sent) == len(seen) == len(applied) == 2 and
          len(raw) == len(canvas['phases']) and all(e['count'] == 1 and e['err'] < .005 for e in raw) and
          all(e['op'] == 'stroke' for e in sent + applied), 'Incorrect batch')
    starts = [i for i,e in enumerate(raw) if e['kind'] == 1]
    check(len(starts) == 2 and starts[0] == 0, 'Unmatched input')
    latest, covered, strokes = ready['uptime_ms'], set(), []
    result['approval_to_revalidation_ms'] = round(latest - approval['uptime_ms'], 3)
    for i, (step,a,b) in enumerate(zip(steps, starts, starts[1:] + [len(raw)])):
        project = segment(step)[-1]
        cells = [k for k in canvas['cells'] if project(2*(k%280)+1, 2*(k//280)+1)[1] < 6.5]
        covered.update(cells)
        data = dict(cells=cells, phases=canvas['phases'][a:b], tracking=False)
        stroke = drawing(raw[a:b], data, {'events':[{'steps':[step]}]}, False, False)
        check(latest <= sent[i]['uptime_ms'] <= raw[a]['created'] <= raw[a]['ms'] <= data['phases'][-1]['ms']
              <= seen[i]['uptime_ms'] <= applied[i]['uptime_ms'] <= done['uptime_ms'],
              'Early confirmation or input')
        latest = applied[i]['uptime_ms']
        stroke['approval_to_verified_ms'] = round(latest - approval['uptime_ms'], 3)
        strokes.append(stroke)
    check(covered == set(canvas['cells']), 'Extra ink')
    return dict(result, strokes=strokes)


def trial():
    view, spec = (json.loads(Path(p).read_text()) for p in ('view', 'spec'))
    events, mode, raw = rows('events'), view['mode'], view['raw']
    drawing_mode, stopped, shifted = mode.startswith('draw-'), mode.endswith('-stop'), mode.endswith('-shift')
    end, = selected(events, 'scenario_end')
    check(not spec['cloud'] and end['cost'] == 0 and not end['active'] and
          not any(e['event'] in ('request', 'model_request', 'cost', 'tracking_unconfirmed', 'scenario_failed') for e in events),
          'Unexpected app state')
    check(all(x['ms'] <= y['ms'] for x, y in zip(raw, raw[1:])), 'Non-monotonic callbacks')
    check(all(x['uptime_ms'] <= y['uptime_ms'] for x, y in zip(events, events[1:])), 'Non-monotonic app events')
    # The test app hides its bar during applicationWillTerminate, after scenario_end.
    cleanup = [r for r in selected(events, 'stopped') if r['uptime_ms'] > end['uptime_ms']]
    check(len(cleanup) <= 1 and all(r['source'] == 'hide' for r in cleanup), 'Unexpected teardown')
    if mode in ('draw-pair-stop', 'draw-pair-steer'):
        return interrupted(view, spec, events, end)
    accepted, = selected(events, 'accepted')
    start = accepted['uptime_ms']
    if mode in ('draw-pair', 'draw-decline'):
        return reviewed(view, spec, events, accepted, end)
    action, = selected(events, 'action')
    check((accepted['source'], action['op']) == (('actions', 'drag') if drawing_mode else ('typed', 'track')), 'Wrong action')
    check(bool(raw) != shifted and all(e['count'] == 1 and e['err'] < .005 and
          action['uptime_ms'] <= e['ms'] <= end['uptime_ms'] for e in raw), 'Unexpected receiver input')
    applied = [e['op'] for e in selected(events, 'applied')]
    errors = selected(events, 'error')
    unconfirmed = drawing_mode and not shifted and not stopped
    expected = ('changed appearance' if mode in REPLACEMENTS else
                'cannot safely aim' if shifted else 'without confirmation' if unconfirmed else None)
    check(len(errors) == int(bool(expected)) and (not expected or expected in errors[0]['reason'].lower()) and
          len(selected(events, 'pointer_unconfirmed')) == int(unconfirmed) and
          applied == (['track'] if not drawing_mode and not shifted and not stopped and not expected else []), 'Unexpected app outcome')
    result = dict(mode=mode, app_applied=applied, unconfirmed_drag=unconfirmed, refused_offset=shifted)
    stops = [r for r in selected(events, 'stopped') if r not in cleanup]
    check(len(stops) == int(stopped), 'Missing or unexpected Stop')
    began = None
    if stops:
        stop = stops[0]
        check(spec['events'][-1].get('control') == 'stop' and not selected(events, 'finished'),
              'Missing Stop cue or false completion')
        began = stop_began(stop)
        after = [r['kind'] for r in raw if r['ms'] >= began]
        quiet = end['uptime_ms'] - stop['uptime_ms']
        check(stop['source'] == 'button' and stop['cancel_ms'] >= 0 and quiet >= 1000 and
              after in ([], [2]) and raw[-1]['ms'] <= stop['uptime_ms'] + 100,
              'Delivery after Stop or delayed release')
        if drawing_mode:
            late = [p['phase'] for p in view['canvas']['phases'] if p['ms'] >= began]
            check(late in ([], ['up']) and view['canvas']['phases'][-1]['ms'] <= stop['uptime_ms'] + 100,
                  'Drawing callback after Stop or delayed release')
        result.update(cancel_ms=round(stop['cancel_ms'], 3), observation_ms=round(quiet, 3), cleanup_ups=len(after))
    result.update(drawing(raw, view['canvas'], spec, stopped, shifted) if drawing_mode else
                  grid(raw, events, start, began, shifted, mode))
    return result


if __name__ == '__main__':
    print(json.dumps(trial(), indent=2, allow_nan=False))
