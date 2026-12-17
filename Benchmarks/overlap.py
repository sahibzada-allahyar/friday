"""Check recorded motion and silent-speech trials. This module never launches Takeoff."""
import argparse
from pathlib import Path
from hashlib import sha256
import json
import re

from motion_question import TEXT, QUESTION, DIRECTIONS, read, read_proof, verify_motion, check
from stop_time import stop_began

MODES = {'query': 'left', 'redirect': 'right', 'inflight': 'left', 'single': 'right', 'during': 'right'}

ONE = 'Watch for one second. Share only the final image.'
VOICE = 'While you work, watch for three seconds and tell me which way the circle moves.'


def prompts(case):
    if case == 'query':
        return [(1450, VOICE), (lambda end: end+5550, 'Stop.')]
    if case == 'redirect':
        return [(1450, 'Type End of section.')]
    if case == 'during':
        return [(2040, 'Stop.')]
    if case == 'inflight':
        return [(1450, 'What are you doing?'), (4000, 'Stop.')]
    if case == 'single':
        return [(1450, 'What are you doing?'), (4480, 'Stop.')]
    raise ValueError('Unknown case')


def spec(case, audio, cues):
    check(case in MODES and audio.is_file() and not audio.is_symlink(), 'Missing generated audio')
    check(len(cues) == len(prompts(case)), 'Cue count')
    previous = 0
    for (when, line), cue in zip(prompts(case), cues):
        at = when(previous) if callable(when) else when
        check(cue['prompt'] == line and at <= cue['first_ms'] < cue['end_ms'] < at+7700, 'Cue mismatch')
        previous = cue['end_ms']
    duration = 16500 if case == 'query' else 9850
    check(previous <= duration-2900, 'Insufficient stop observation')
    events = [dict(at=100, audio=str(audio.resolve())), dict(at=640, text='Type ' + TEXT)]
    if case == 'query':
        events += [dict(at=cues[0]['end_ms']+1200, text='/status')]
    else:
        events += [dict(at=1290, text='/ask ' + (ONE if case == 'single' else QUESTION))]
    if case in ('redirect', 'during'):
        events.append(dict(at=1790, text='/status'))
    events.extend(dict(at=t, control='sample') for t in range(420, duration-110, 180))
    events.extend(dict(at=t, control='proof') for t in range(2020, duration-450, 705))
    return dict(duration=duration, cloud=True, shareSequence=True, rapid=False, pace=0,
                audio_sha256=sha256(audio.read_bytes()).hexdigest(), audio_intervals=cues,
                events=sorted(events, key=lambda e: e['at']))


def verify(case, plan, app, receiver, labels):
    """Check a pinned schedule and OCR results from the app against independent AppKit events."""
    def clock(x):
        return x['uptime_ms'] if 'uptime_ms' in x else x['uptime_s'] * 1000
    def rows(name):
        return [e for e in app if e['event'] == name]
    def one(name):
        group = rows(name)
        check(len(group) == 1, 'Expected one ' + name)
        return group[0]
    def count(a, b):
        return sum(a < t < b for t in edits)
    def gap(a, b):
        return round(b - a, 2)
    ready, end = one('scenario_ready'), one('scenario_end')
    access = one('permissions')
    check(all(access[p] for p in ('post', 'accessibility', 'capture')) and ready['front'] and
          not end['active'] and end['frames'] > 0 and clock(end) >= clock(ready) + plan['duration']-10, 'Incomplete trial')
    check(all(clock(a) <= clock(b) for stream in (app, receiver) for a, b in zip(stream, stream[1:])), 'Clock order')
    forbidden = {'unexpected_submission', 'scenario_failed', 'error', 'takeover', 'click', 'muted', 'voice_mode',
               'transport_retry', 'capture_failed', 'review_required', 'review_approved', 'detector_failure'}
    check(all(e['event'] not in forbidden and not e.get('remote') for e in app), 'Unexpected action or error')
    first, last = receiver[0], receiver[-1]
    check(first['event'] == 'ready' and last['event'] == 'summary' and
          [e['index'] for e in receiver] == list(range(len(receiver))) and
          (first['width'], first['height']) == (ready['width'], ready['height']) and
          first['direction'] == {'left': -1, 'right': 1}[MODES[case]], 'Incomplete or wrong fixture')
    check(all(e['event'] in ('ready', 'summary', 'draw', 'edit') and e.get('key', True)
              and e.get('editor_focus', True) for e in receiver), 'Lost editor or unexpected receiver action')
    check(not one('voice_start')['rapid'], 'Wrong voice mode')
    replay, = [v for v in rows('voice_status') if v['status'].startswith('Listening to replay')]
    check(not replay['rapid'], 'No regular replay')
    cues = [(clock(replay) + e['first_ms'], clock(replay) + e['end_ms']) for e in plan['audio_intervals']]
    onset, offset = cues[0]
    finals = [e for e in rows('transcript') if e.get('final')]
    check(len(finals) == len(cues) and all(start <= clock(e) <= finish+1100
          for (start, finish), e in zip(cues, finals)), 'Missing, extra or mistimed final')
    if case != 'redirect':
        check(finals[-1]['value'].lower().strip(' .?!') == 'stop', 'Wrong final interruption')
    if case == 'query':
        words = lambda text: re.findall(r'[a-z]+', text.lower().replace('3', 'three'))
        check(words(finals[0]['value']) == words(VOICE), 'Spoken question changed')
    running = rows('accepted')
    expected = 2 if case == 'redirect' else 1
    check(len(running) == expected and not running[0]['steering'] and running[0]['source'] == 'typed'
          and running[0]['value'] == 'Type ' + TEXT and running[0]['listening'], 'Wrong initial action or no speech monitoring')
    check([e['op'] for e in rows('action')] == ['type'] * expected and [e['revision'] for e in running] ==
          [e['revision'] for e in rows('action')], 'Unrelated action')
    check(all(0 <= clock(command) - clock(ready) < plan['duration'] for command in running), 'Task bounds')
    changes = [x for x in receiver if x['event'] == 'edit']
    edits = list(map(clock, changes))
    chunks = rows('text_chunk')
    check(len(changes) == len(chunks) == last['edits'] and edits and edits[0] >= clock(running[0]), 'Missing input')
    length = 0
    for i, (edit, chunk) in enumerate(zip(changes, chunks), 1):
        check(1 <= chunk['utf16'] <= 2 and edit['edits'] == i, 'Unexpected burst')
        length += chunk['utf16']
        check(edit['length'] == length and abs(clock(edit) - clock(chunk)) < 150, 'Unexpected or delayed receiver edit')
    check(all(c['revision'] == running[0]['revision'] for c in chunks) or case == 'redirect', 'Unrelated input revision')
    check(length == last['length'] and length < len(TEXT) and not last['complete'], 'Final length or missed Stop')
    check(edits[0] < onset and count(onset, offset) > 0, 'No typing during speech')
    proofs = rows('proof')
    check([p['at'] for p in proofs] == [e['at'] for e in plan['events'] if e.get('control') == 'proof']
          and len(labels) == len(proofs), 'Missing proof')
    check(all(-4 <= e['ms'] - e['at'] < 550 for e in proofs), 'Delayed proof')
    pairs = list(zip(map(clock, proofs), labels))
    samples = rows('sample')
    ticks = [e['at'] for e in plan['events'] if e.get('control') == 'sample']
    check(len(samples) == len(ticks) and all(-5 <= e['ms'] - t < 500 and e['frame'] > 0 for t, e in zip(ticks, samples)),
          'Delayed session sample')
    reports = rows('local_question')
    check(len(reports) == 1 and reports[0].get('status')
          and reports[0]['revision'] == running[0]['revision'], 'No local status')
    report = clock(reports[0])
    observations = rows('timed_view')
    views = list(map(clock, observations))
    check(len(views) >= 2 and [x['index'] for x in observations] == list(range(1, len(views)+1)),
          'Missing or duplicate timed views')
    check(all(edits[0] < t < edits[-1] for t in views), 'No typing around view')
    overlap = [count(a, b) for a, b in zip(views, views[1:])]
    check(all(n > 0 for n in overlap), 'No typing between views')
    check(all(s['active'] and s['listening'] for s in samples if views[0] <= clock(s) <= views[-1]),
          'Stopped while sampling')
    out = dict(case=case, views=[gap(views[0], v) for v in views], edits=len(edits), length=length,
               edits_in_speech=count(onset, offset), edits_between_views=overlap,
               receiving_delay_ms=gap(clock(running[0]), edits[0]),
               peak_ms=max(gap(a, b) for a, b in zip(edits, edits[1:])),
               status_proofs=sum('typing' in label and t >= report for t, label in pairs))
    if case in ('inflight', 'single'):
        check(clock(finals[0]) <= report <= offset+900
              and finals[0]['value'].lower().strip(' .?!') == 'what are you doing', 'Missing or slow status')
        out['status_after_voice_ms'] = gap(offset, report)
    actions = [e for e in rows('stopped') if e['source'] != 'hide']
    if case == 'redirect':
        command = running[1]
        check(not actions and command['source'] == 'voice' and command['steering'] and command['listening'] and
              command['value'].strip().lower().rstrip('.') == 'type end of section' and last['redirect'], 'No exact voice redirect')
        cutoff = clock(command)
        check(0 <= cutoff - offset < 1100 and sum(t >= cutoff for t in edits) > 0, 'Redirect delay or missing edit')
        check(all((clock(e) < cutoff and clock(c) < cutoff) if c['revision'] == running[0]['revision']
                  else c['revision'] == command['revision'] and clock(c) >= cutoff for c, e in zip(chunks, changes)),
              'Late edit from old request')
        check(one('finished')['revision'] == command['revision'] and one('edit_verified')['revision'] == command['revision'],
              'Failed second task')
        out.update(redirect_ms=gap(offset, cutoff), new_edit_ms=gap(cutoff, next(t for t in edits if t >= cutoff)))
    else:
        check(len(actions) == 1 and actions[0]['source'] == 'voice' and 'began_ms' in actions[0] and not actions[0]['listening'],
              'Wrong Stop')
        stop = actions[0]
        cutoff = stop_began(stop)
        start, finish = cues[-1]
        check(last['prefix'] and count(start, finish) > 0 and start <= cutoff
              and -450 <= cutoff - finish <= 550 and stop['cancel_ms'] < 100,
              'Slow Stop or missing speech overlap')
        check(max(map(clock, chunks)) < cutoff, 'New dispatch after Stop')
        check(max(edits) < cutoff, 'Receiver changed after Stop')
        check(all(not e.get('listening') and not e.get('active') for e in samples if clock(e) >= clock(stop)), 'Listening after Stop')
        out.update(voice_stop_ms=gap(finish, cutoff), handler_ms=round(stop['cancel_ms'], 2), last_edit_ms=gap(finish, edits[-1]),
                   edits_in_stop=count(start, finish), edits_after_spoken_end=count(finish, cutoff))
    out['remaining_ms'] = gap(cutoff, clock(end))
    check(out['remaining_ms'] >= 2800 and max(views) < cutoff and report < cutoff, 'Observation window')
    check(all(not s['question'] for s in samples if clock(s) >= cutoff+120), 'Stale overlay after interruption')
    check(all(not re.search(r'\b(watching|observed|counterclockwise|clockwise|above|below)\b', s)
              for t, s in pairs if t >= cutoff+400), 'Stale OCR')
    if case in ('during', 'redirect', 'inflight'):
        check(all('observed' not in text for _, text in pairs), 'Unexpected answer after cancellation')
    if case in ('during', 'redirect'):
        check(len(views) < 4 and views[0] < cutoff < views[0]+3000 and not rows('model_request') and not rows('cost')
              and end['cost'] == 0, 'Unwanted or missed request')
        return out
    request = one('model_request')
    sent = clock(request)
    check(len(views) == 4 and request['question'] and request['images'] == (1 if case == 'single' else 4) and
          request['bytes'] > 0 and views[-1] <= sent < cutoff, 'Wrong outbound scope')
    interval = 1000 if case == 'single' else 3000
    check(all(abs((t - views[0]) - interval * i/3) <= 170 for i, t in enumerate(views)), 'Bad sample timing')
    check(interval-90 <= sent - views[0] < interval+490, 'Slow encoding')
    out.update(images=request['images'], observation_to_request_ms=gap(views[0], sent))
    if case != 'single':
        span = [d for d in receiver if d['event'] == 'draw' and views[0] <= clock(d) <= views[-1]]
        out['rotation'] = verify_motion(span, first['direction'], first['width'])
    waiting = cutoff if case == 'inflight' else clock(one('cost'))
    check(all(x['active'] and x['listening'] for x in samples if sent < clock(x) < waiting),
          'Inactive during request')
    if case == 'inflight':
        check(not rows('cost') and end['cost'] == 0 and onset < report < sent < cutoff
              and count(sent, cutoff) > 0, 'Stop missed in-flight request')
        out.update(stop_during_request_ms=gap(sent, cutoff), edits_while_waiting=count(sent, cutoff))
    if case in ('query', 'single'):
        receipt = one('cost')
        returned = clock(receipt)
        check(0 <= receipt['usd'] == end['cost'] and sent < returned < cutoff and count(sent, returned) > 0, 'Receipt or concurrent edit')
        # Recording completion can lag actual capture. A proof spanning Stop
        # cannot establish which side of that boundary the label belongs to.
        answer = (r'observed 1s at [0-9 ]+s (?:above|below)' if case == 'single'
                  else r'observed 3s at [0-9 ]+s ' + DIRECTIONS[MODES[case]].lower())
        seen = []
        for proof, (t, label) in zip(proofs, pairs):
            if not label.startswith('observed'):
                continue
            check(re.fullmatch(answer, label), 'Incorrect observed answer')
            scheduled = clock(ready) + proof['at']
            check(not scheduled <= cutoff <= t, 'Answer proof spans Stop')
            check(returned <= scheduled <= t < cutoff, 'Answer outside verified window')
            seen.append(t)
        check(seen and any(t > seen[0] for t in edits), 'Missing OCR answer during edits')
        out.update(edits_while_waiting=count(sent, returned), answer_ocr_count=len(seen), request_to_ocr_ms=gap(sent, seen[0]))
    if case == 'query':
        check(any(report <= t < sent and 'typing' in label for t, label in pairs),
              'No visible concurrent progress')
        check(views[0] - offset < 1500 and views[0] > offset-300 and views[0] < report < sent, 'Missed concurrent spoken question')
        out.update(first_view_after_voice_ms=gap(offset, views[0]))
    return out


def score(case, folder, audio, proof):
    # Require an explicit file. Do not follow an untrusted log path.
    plan = json.loads((folder / 'scenario.json').read_text())
    expected = spec(case, audio, plan['audio_intervals'])
    check(expected == plan, "Schedule, cue or waveform changed")
    check(not (folder / 'operator.jsonl').read_bytes() and not (folder / 'errors.log').read_bytes(),
          'Desktop intervention or process error')
    labels = read_proof(proof, folder, expected)
    return verify(case, expected, read(folder / 'events.jsonl'), read(folder / 'truth.jsonl'), labels)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=MODES)
    parser.add_argument('--evidence', type=Path, required=True, help='Local trace directory from a supervised test')
    parser.add_argument('--audio', type=Path, required=True, help='Original synthetic speech.wav file')
    parser.add_argument('--proof', type=Path, required=True, help='Trusted local PressureProof executable you compiled')
    args = parser.parse_args()
    print(json.dumps(score(args.case, args.evidence, args.audio, args.proof), indent=2))
