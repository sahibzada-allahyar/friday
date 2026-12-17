#!/usr/bin/env python3
"""Generate a typing trial or score existing proof. Never launch Takeoff or contact a model."""
import argparse
import json
from pathlib import Path
import re
import subprocess

from stop_time import stop_began

CASES = ('fast', 'offline', 'steer', 'stop', 'dismiss')
DRAFT = (("The garden map shows six paths and a pond near the center. "
          "Volunteers will meet at the east gate and follow the trail toward the pavilion. "
          "Please check the signs for each route. ") * 27).strip()
PROOFS = [2040, 2430, 2800, 3360, 3930, 4720, 5260]
QUESTION = '/ask What four-digit number is visible under Live code at the upper right? Answer with the four digits only.'
UPDATE = 'Route seven.'


def spec(case):
    events = [dict(text='type ' + DRAFT, at=650), dict(text=QUESTION, at=1420)]
    if case == 'steer':
        events.append(dict(at=1770, text='press cmd+a then type ' + UPDATE))
    if case in ('stop', 'dismiss'):
        events.append(dict(at=1790 if case == 'stop' else 4490, control='stop'))
    events.extend(dict(at=t, control='proof') for t in PROOFS)
    events.extend(dict(at=t, control='sample') for t in range(500, 6630, 240))
    return dict(duration=6900, pace=2, cloud=case != 'offline', shareSequence=False,
                events=sorted(events, key=lambda e: e['at']))


def check(condition, why):
    if not condition:
        raise ValueError(why)


def evidence(folder, codes):
    paths = [folder / f'desktop-{t}.png' for t in PROOFS]
    check(all(p.is_file() and not p.is_symlink() for p in paths), 'Missing scoped samples')
    args = ['swift', str(Path(__file__).with_name('PressureProof.swift')), *map(str, paths)]
    records = subprocess.check_output(args, text=True).splitlines()
    check(len(records) == len(paths), 'Missing OCR result')
    seen, answered = [], []
    for tick, record in zip(PROOFS, records):
        screen, label = json.loads(record)
        if codes[0] in screen:
            seen.append(tick)
        if 'snapshot' in label.lower() or any(c in label for c in codes):
            check(re.search(r'snapshot\s+at\b', label, re.I) and codes[0] in label and codes[1] not in label,
                  'Missing timestamp or wrong answer')
            answered.append(tick)
    check(seen, 'Source value invisible')
    return answered


def score(case, folder):
    check(json.loads((folder / 'scenario.json').read_text()) == spec(case), 'Changed scenario')
    check(not (folder / 'operator.jsonl').read_text().strip(), 'Operator intervened')
    def rows(name):
        return [json.loads(line) for line in (folder / name).read_text().splitlines()]
    app, truth = rows('events.jsonl'), rows('truth.jsonl')
    def events(key):
        return [e for e in app if e['event'] == key]
    grants, = events('permissions')
    ready, = events('scenario_ready')
    end, = events('scenario_end')
    check(all(grants.get(k) for k in ('post', 'capture', 'accessibility')) and ready['front']
          and not end['active'] and not any(e.get('listening') for e in app), 'Trial incomplete')
    check(not any(events(k) for k in ('scenario_failed', 'review_required', 'transcript', 'takeover', 'error'))
          and all(e['op'] in ('type', 'key') for e in events('action')), 'Unexpected interaction')
    check(truth[0]['event'] == 'ready' and truth[0]['changes_s'] == [0.48, 5.49]
          and truth[-1]['event'] == 'summary' and all(e['event'] not in ('blur', 'button', 'drop')
          and e.get('editor_focus', True) and not e.get('send_count') for e in truth), 'Receiver changed')
    changes = [e for e in truth if e['event'] == 'code']
    codes = [str(e['value']) for e in changes]
    check(len(set(codes)) == len(codes) == 2, 'Expected different readings')
    check([p['at'] for p in events('proof')] == PROOFS, 'Incomplete samples')
    requests = events('model_request')
    check(len(requests) == int(case != 'offline') and all(e.get('question') and e['images'] == 1 for e in requests),
          'Wrong image count or sharing')
    edits = [e for e in truth if e['event'] == 'text']
    input_times = [e['uptime_s'] * 1000 for e in truth if e['event'] == 'text' or 'key_code' in e]
    check(edits and len(edits) == len(events('text_chunk')) and edits[-1]['text'] == truth[-1]['text'],
          'Missing edit or receipt')
    commands = events('accepted')
    check(len(commands) == 1 + int(case == 'steer') and all(c['source'] == 'typed' for c in commands),
          'Unexpected primary task')
    start = ready['uptime_ms']
    result = dict(edits=len(edits), characters=len(edits[-1]['text']), requests=len(requests),
                  receipts=len(events('cost')), reported_usd=sum(e['usd'] for e in events('cost')))
    sent = requests[0]['uptime_ms'] if requests else None
    if sent is not None:
        check(changes[0]['uptime_s'] * 1000 < sent < changes[1]['uptime_s'] * 1000 and
              edits[0]['uptime_s'] * 1000 < sent < edits[-1]['uptime_s'] * 1000, 'Dispatch outside live typing')
        result['scheduled_to_request_ms'] = round(sent - start - 1420, 2)
    stops = [e for e in events('stopped') if e['source'] != 'hide']
    check(len(stops) == int(case in ('stop', 'dismiss')), 'Missing or unexpected Stop')
    check(len(events('finished')) == int(case != 'stop'), 'Incorrect task outcome')
    final = edits[-1]['text']
    check((case == 'steer' and final == UPDATE) or (case == 'stop' and 0 < len(final) < len(DRAFT)
          and DRAFT.startswith(final)) or (case not in ('steer', 'stop') and final == DRAFT), 'Wrong final draft')
    if case != 'steer':
        check(all(DRAFT.startswith(e['text']) for e in edits), 'Intermediate draft mismatch')
    else:
        cut = commands[-1]['uptime_ms']
        before = [e for e in edits if e['uptime_s'] * 1000 < cut]
        after = edits[len(before):]
        check(before and after and all(DRAFT.startswith(e['text']) for e in before)
              and all(UPDATE.startswith(e['text']) or DRAFT.startswith(e['text']) for e in after),
              'Unexpected text during replacement')
        result.update(late_edits=sum(not UPDATE.startswith(e['text']) for e in after),
                      late_posts=sum(e['revision'] != commands[-1]['revision'] for e in events('text_chunk')
                                     if e['uptime_ms'] >= cut))
    answers = evidence(folder, codes)
    visible = [s['uptime_ms'] for s in events('sample') if s['question']]
    check(len(events('sample')) == len(range(500, 6630, 240)), 'Missing visibility samples')
    if case in ('fast', 'dismiss'):
        finished, = events('finished')
        receipt, = events('cost')
        check(any(t + start > finished['uptime_ms'] for t in answers)
              and any(t > finished['uptime_ms'] for t in visible), 'No readable answer after typing')
        result['edits_until_receipt'] = sum(sent < e['uptime_s'] * 1000 < receipt['uptime_ms'] for e in edits)
        check(result['edits_until_receipt'] > 1, 'No continued typing during inference')
        result['answer_samples'] = answers
    elif case != 'offline':
        check(not answers and not visible, 'Stale answer after interruption')
    else:
        check(visible and not answers, 'Missing sharing notice or unexpected reply')
    if stops:
        stop, = stops
        check('began_ms' in stop, 'Missing Stop entry time')
        began = stop_began(stop)
        check(stop['source'] == 'button' and 0 <= stop['cancel_ms'] < 100 and
              end['uptime_ms'] - began > 1400,
              'Invalid Stop timing')
        result.update(cancel_ms=round(stop['cancel_ms'], 2), late_receiver_events=sum(t >= began for t in input_times),
                      late_edits=sum(e['uptime_s'] * 1000 >= began for e in edits),
                      late_posts=sum(e['uptime_ms'] >= began for e in events('text_chunk')))
        check(all(t < began for t in visible) and all(t + start < began for t in answers), 'Stale answer after Stop')
    result['passed'] = not any(result.get(k) for k in ('late_receiver_events', 'late_edits', 'late_posts'))
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=CASES)
    parser.add_argument('--score', type=Path)
    args = parser.parse_args()
    if not args.score:
        print(json.dumps(spec(args.case)))
    else:
        result = score(args.case, args.score)
        print(json.dumps(result))
        raise SystemExit(int(not result['passed']))
