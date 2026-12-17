#!/usr/bin/env python3
"""Generate or score synthetic continuous-motion trials. Never starts Takeoff."""
import argparse
import json
import math
import re
import subprocess
from pathlib import Path

from stop_time import stop_began

TEXT = ("Riverside garden notes. Volunteers measured the north trail before breakfast. "
        "The four new plots along the path will need mulch and fresh seeds before planting. "
        "A second group mapped the irrigation line beside the walkway and marked two leaks. "
        "The garden team will review costs and choose a repair date after the next meeting.")
QUESTION = ("Watch this video for 3 seconds. Which way does the red circle travel around the blue center? "
            "Answer one word. Clockwise, counterclockwise, or still.")
DIRECTIONS = dict(right="Clockwise", left="Counterclockwise", still="Still")
CASES = (*DIRECTIONS, 'stop', 'interrupt', 'redirect', 'document', 'private', 'nosequence')


def variant(case):
    if case not in CASES:
        raise ValueError(case)
    return case if case in (*DIRECTIONS, 'document') else 'right'


def spec(case):
    variant(case)
    prefix = "Screen question, " if case == 'left' else "/ask "
    events = [dict(at=350, text='Type ' + TEXT), dict(at=1170, text=prefix + QUESTION)]
    proofs = [1640, 2490, 3710, 4540, 5330, 5940, 6900, 7860]
    if case in DIRECTIONS:
        events.extend([dict(at=1900, text="/status"), dict(at=4490, text="What are you doing?")])
    if case == 'stop':
        events.append(dict(at=2710, text="/ask stop"))
    if case == 'interrupt':
        events.append(dict(at=4670, control="stop"))
    if case == 'redirect':
        events.append(dict(at=2740, text="Type End of section."))
    if case in ('private','nosequence'):
        events.append(dict(at=3830, text="Stop"))
    duration = 15800 if case in DIRECTIONS else 8420
    events.extend(dict(at=t, control="proof") for t in proofs)
    events.extend(dict(at=t, control="sample") for t in range(490, duration-80, 210))
    return dict(duration=duration, cloud=case != 'private', shareSequence=case not in ('private','nosequence'),
                pace=0, events=sorted(events, key=lambda e: e["at"]))


def check(s, label):
    if not s:
        raise ValueError(label)


def read(file):
    return [json.loads(x) for x in file.read_text().splitlines() if x]


def read_proof(proof, folder, planned):
    # Match OCR results to scheduled proof events. Sorting file names
    # alphabetically places 10,000 ms before 2,000 ms.
    times = [e['at'] for e in planned['events'] if e.get('control') == 'proof']
    check(len(times) > 1 and all(type(t) is int and t >= 0 for t in times)
          and times == sorted(set(times)), "Invalid proof order")
    expected = [folder/f"desktop-{t}.png" for t in times]
    check(set(folder.glob("desktop-*.png")) == set(expected) and
          all(p.is_file() and not p.is_symlink() for p in expected), "Wrong proof set")
    raw = subprocess.run([str(proof.resolve()), *(str(p) for p in expected)], check=True,
                         timeout=50, stdout=subprocess.PIPE, text=True).stdout
    pairs = [json.loads(x) for x in raw.splitlines()]
    check(len(pairs) == len(expected), "No OCR result")
    return [" ".join(re.findall(r"[a-z0-9]+", p[1].lower())) for p in pairs]


def verify_motion(samples, direction, width):
    """Check one continuous cycle from independent draw reports, including direction."""
    check(len(samples) >= 45, "Not enough visible updates")
    angles = [math.atan2(p['y'] - 154, p['x'] - (width - 48) / 2) for p in samples]
    differences = [math.remainder(b - a, math.tau) for a, b in zip(angles, angles[1:])]
    if direction == 0:
        check(max(map(abs, differences)) < 0.001, "Unexpected motion")
    else:
        check(direction in (-1, 1) and min(direction * a for a in differences) >= -0.001 and
              0.90 < direction * sum(differences) / math.tau < 1.10, "Wrong path")
    return round(sum(differences) * 180 / math.pi, 1)


def score(folder, case, ocr):
    """Require evidence from the receiver, app, preflight guard and readable overlay."""
    plan = spec(case)
    check(json.loads((folder / 'scenario.json').read_text()) == plan, 'Wrong schedule')
    app = read(folder / 'events.jsonl')
    truth = read(folder / 'truth.jsonl')
    check(not (folder / 'errors.log').read_bytes() and not (folder / 'operator.jsonl').read_bytes(),
          'Operator or process issue')

    def rows(kind):
        return [r for r in app if r['event'] == kind]

    def one(kind):
        found = rows(kind)
        check(len(found) == 1, 'Expected one ' + kind)
        return found[0]

    first, last = one('scenario_ready'), one('scenario_end')
    check(all(one('permissions')[k] is True for k in ('post', 'accessibility', 'capture')), 'Permissions')
    check(first['front'] and not last['active'] and last['frames'] > 0, 'Focus or incomplete task')
    for kind in ('transcript', 'takeover', 'scenario_failed', 'review_required', 'planned', 'click'):
        check(not rows(kind), 'Unexpected ' + kind)
    check(not any(e.get('listening') for e in app), 'Mic on')
    check(len(rows('error')) == int(case == 'document'), 'Unexpected error')
    check([e['op'] for e in rows('action')] == ['type'] * (2 if case == 'redirect' else 1), 'Wrong action')
    accepted = rows('accepted')
    check(len(accepted) == (2 if case == 'redirect' else 1) and accepted[0]['value'] == 'Type ' + TEXT
          and accepted[0]['source'] == 'typed', 'Changed task')
    start, end = truth[0], truth[-1]
    check((first['width'], first['height']) == (start['width'], start['height']), 'Capture bounds')
    check(start['event'] == 'ready' and end['event'] == 'summary' and end['key'] and end['editor_focus'],
          'Incomplete receiver')
    check(start['direction'] == {'right': 1, 'left': -1, 'still': 0, 'document': 1}[variant(case)],
          'Wrong motion')
    edits = [t for t in truth if t['event'] == 'edit']
    times = [t['uptime_s'] * 1000 for t in edits]
    check(len(edits) > 2 and len(edits) == end['edits'] == len(rows('text_chunk')), 'Edit count')
    total = 0
    for e, chunk in zip(edits, rows('text_chunk')):
        total += chunk['utf16']
        check(e['length'] == total and e['key'] and e['editor_focus'], 'Edit accounting or focus')
    check(total == end['length'] and all(b >= a for a, b in zip(times, times[1:])), 'Final length or time')
    samples = rows('sample')
    scheduled = [e['at'] for e in plan['events'] if e.get('control') == 'sample']
    check(len(samples) == len(scheduled) and all(-2 <= s['ms'] - at < 420 and s['frame'] > 0
          for s, at in zip(samples, scheduled)), 'Missing or delayed observation')
    draws = [d for d in truth if d['event'] == 'draw']
    check(len(draws) > 180 and [e['index'] for e in truth] == list(range(len(truth))), 'Draw trace')
    out = dict(case=case, edits=len(times), peak_edit_gap_ms=round(max(b-a for a, b in zip(times, times[1:])), 1),
               draw_callbacks=len(draws))
    observed = [x['uptime_ms'] for x in rows('timed_view')]
    if case in DIRECTIONS or case == 'interrupt':
        expected = 4
    elif case == 'document':
        check(len(observed) in (2, 3), 'No partial watch before document changed')
        expected = len(observed)
    else:
        expected = 0 if case in ('nosequence', 'private') else 2
    check([e['index'] for e in rows('timed_view')] == list(range(1, expected + 1)), 'Wrong view count')
    out['views'] = len(observed)
    check(all(times[0] < t < times[-1] for t in observed), 'No typing over capture')
    if observed:
        out['edits_per_interval'] = [sum(a < t < b for t in times) for a, b in zip(observed, observed[1:])]
        check(min(out['edits_per_interval']) >= 3, 'Typing stalled')
        check(all(800 < b - a < 1200 for a, b in zip(observed, observed[1:])), 'Uneven samples')
    proofs = rows('proof')
    check([e['at'] for e in proofs] == [e['at'] for e in plan['events'] if e.get('control') == 'proof']
          and len(ocr) == len(proofs), 'Proof count')
    labels = [(t['uptime_ms'], s) for t, s in zip(proofs, ocr)
              if re.search(r'\b(?:observed|clockwise|counterclockwise|still)\b', s)]
    out['ocr_count'] = len(labels)
    out['image_counts'] = [e['images'] for e in rows('model_request')]
    if expected == 4:
        req = one('model_request')
        sent = req['uptime_ms']
        check(req['images'] == 4 and req.get('question') and req['bytes'] > 0 and sent >= observed[-1],
              'Image dispatch')
        out['scheduled_question_to_request_ms'] = round(sent - first['uptime_ms'] - 1170)
        check(3000 <= out['scheduled_question_to_request_ms'] < 3680, 'Missed request window')
        segment = [d for d in draws if observed[0] <= d['uptime_s'] * 1000 <= observed[-1]]
        out['degrees'] = verify_motion(segment, start['direction'], start['width'])
    else:
        check(not rows('model_request'), 'Unwanted request')

    stops = [e for e in rows('stopped') if e['source'] != 'hide']
    if case in DIRECTIONS:
        check(not stops and end['complete'] and end['length'] == len(TEXT), 'Incomplete edit')
        check(len(rows('edit_verified')) == len(rows('finished')) == 1, 'Unverified edit')
        receipt = one('cost')
        paid = receipt['uptime_ms']
        check(paid > sent and 0 <= receipt['usd'] == last['cost'], 'Invalid receipt')
        out['while_waiting'] = sum(sent < t < paid for t in times)
        out['waiting_ms'] = round(paid - sent)
        out['reported_usd'] = receipt['usd']
        check(out['while_waiting'] > 0, 'Typing blocked by inference')
        progress = rows('local_question')
        check(len(progress) == 2 and all(e['status'] for e in progress) and
              observed[0] < progress[0]['uptime_ms'] < observed[1] and
              sent < progress[1]['uptime_ms'] < paid, 'Missed progress window')
        check(any('typing' in s and sent <= t['uptime_ms'] <= paid for t, s in zip(proofs, ocr)), 'Invisible progress')
        answer = DIRECTIONS[case].lower()
        check(len(labels) >= 2 and all(re.fullmatch(r'observed 3s at [0-9 ]+s ' + answer, s)
              and t >= paid for t, s in labels), 'Missing or incorrect answer')
        out['request_to_ocr_ms'] = round(labels[0][0] - sent)
        out['edits_after_ocr'] = sum(t > labels[0][0] for t in times)
        check(out['edits_after_ocr'] > 0, 'No progress after answer')
        return out

    check(not labels and not rows('cost'), 'Stale answer or unexpected receipt')
    if case in ('stop', 'interrupt', 'private', 'nosequence'):
        check(len(stops) == 1 and stops[0]['source'] == ('button' if case == 'interrupt' else 'typed'), 'Wrong stop')
        cutoff = stop_began(stops[0])
        check(end['prefix'] and not end['complete'], 'Unexpected partial edit')
        out['stop_ms'] = round(stops[0]['cancel_ms'], 1)
        out['post_stop_edits'] = sum(t >= cutoff for t in times)
        out['post_stop_posts'] = sum(e['uptime_ms'] >= cutoff for e in rows('text_chunk'))
        check(out['post_stop_edits'] == out['post_stop_posts'] == 0, 'Late input')
        if case == 'interrupt':
            check(any(sent < t < cutoff for t in times), 'Missed in-flight Stop')
        if case in ('private', 'nosequence'):
            notice = 'screen sharing' if case == 'private' else 'sequence sharing'
            check(any(notice in s for s in ocr), 'Missing notice')
    elif case == 'document':
        mutation, = [x for x in truth if x['event'] == 'document']
        cutoff = mutation['uptime_s'] * 1000
        check(not stops and end['prefix'] and not end['complete'] and times[-1] < cutoff
              and all(e['uptime_ms'] < cutoff for e in rows('text_chunk')) and one('error')['uptime_ms'] >= cutoff,
              'Document drift')
    else:
        check(not stops and end['redirect'] and accepted[-1]['steering'], 'Wrong redirect')
        cutoff = accepted[-1]['uptime_ms']
    check(all(t < cutoff for t in observed) and not any(e['question'] for e in samples
          if e['uptime_ms'] >= cutoff + 100), 'Uncanceled question')
    check(not any('watching' in s for t, s in zip(proofs, ocr) if t['uptime_ms'] >= cutoff + 300), 'Stale label')
    out['remaining_observation_ms'] = round(last['uptime_ms'] - cutoff)
    check(out['remaining_observation_ms'] > 3000, 'Insufficient observation')
    return out



if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=CASES)
    parser.add_argument('--score', type=Path, help='Completed trial directory')
    parser.add_argument('--proof', type=Path, help='Local PressureProof executable you compiled')
    args = parser.parse_args()
    check(bool(args.score) == bool(args.proof), 'Provide both --score and --proof to evaluate a trial.')
    plan = spec(args.case)
    result = score(args.score, args.case, read_proof(args.proof, args.score, plan)) if args.score else plan
    print(json.dumps(result, indent=2))
