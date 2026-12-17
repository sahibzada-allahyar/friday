#!/usr/bin/env python3
"""Measure concurrent speech, pace, typing and a single read-only screen question."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
from statistics import median
import subprocess
import sys

from _trial import check_editor, test_bundle
from interleaved import check, receipts
from stop_time import stop_began

HERE = Path(__file__).resolve().parent
QUESTION = 'what is the four digit number under Live code in the top right, answer with the four digits only?'
DRAFT = (('On the north coast the path descends toward a wooden bridge at the edge of the dunes. '
          'The tide carries a few loose branches to the mouth of the river. '
          'In spring the shelter near the old pier is open from dawn until sunset. ') * 19).strip()


def prompts(spoken, concurrent=False):
    if spoken:
        return [(2100, ('While you work, ' if concurrent else 'Screen question, ') + QUESTION), (lambda end: end + 4900, 'Stop.')]
    return [(2800, 'Slow down.'), (7900, 'Stop.')]


def digest(path):
    check(path.is_file() and path.resolve() == path, 'Missing file or symlink')
    return hashlib.sha256(path.read_bytes()).hexdigest()


def plan(folder, spoken, cues, audio_hash, concurrent=False, progress=False):
    first, stop = cues
    check((2100 <= first['first_ms'] < 2800 and 7100 <= first['end_ms'] <= 13400) if spoken else
          (2800 <= first['first_ms'] < 3400 and 3150 <= first['end_ms'] <= 4700), 'First cue timing')
    ask = first['end_ms'] + 100 if spoken else 3400
    check(ask + 4350 <= stop['first_ms'] < stop['end_ms'] <= ask + 6350, 'Stop cue timing')
    duration = ask + 11900
    changes = [4.15 if spoken else 2.15, (ask + 3110) / 1000]
    events = [dict(at=100, audio=str(folder/'speech.wav')), dict(at=770, text='Type ' + DRAFT),
              dict(at=4550 if spoken else ask, text='Slow down' if spoken else ('Keep going. ' if concurrent else '/ask ') + QUESTION)]
    if progress:
        events.append(dict(at=ask + (1220 if spoken else 330), text='What are you doing?'))
    proofs = [1270, *[ask + k for k in (-730, 460, 1070, 1700, 2320, 2920, 3630, 4240, 7190, 9810)]]
    events += [dict(at=t, control='sample') for t in range(400, duration-160, 230)]
    events += [dict(at=t, control='proof') for t in proofs]
    spec = dict(singleSnapshotReplay=True, spokenQuestion=spoken, expectedQuestion=QUESTION,
                duration=duration, pace=1, rapid=False, cloud=True, shareSequence=False,
                audio_sha256=audio_hash, audio_intervals=cues, events=sorted(events, key=lambda e: e['at']))
    return spec, changes, proofs


def check_images(records, pairs, codes, times, charged, cutoff, elapsed_ms):
    check(len(pairs) == len(records), 'Incomplete proof')
    seen, answered, stamps = set(), [], set()
    for record, (source, label) in zip(records, pairs):
        tick = record['uptime_ms']
        found = [code for code in codes if code in source]
        if found:
            expected = codes[sum(tick >= time for time in times)]
            check(found == [expected], 'Source proof disagrees with receiver')
            seen.add(expected)
        output = re.findall(r'(?<![0-9])[0-9]{4}(?![0-9])', label)
        if 'snapshot' in label.lower() or output:
            stamp = re.search(r'snapshot\s+at\s*\+?\s*(\d+[.,]\d)\s*s\b', label, re.I)
            check(output == [codes[1]] and stamp and charged <= tick < cutoff,
                  'Missing timestamp, wrong or stale answer')
            stamps.add(round(float(stamp[1].replace(',', '.'))*1000))
            answered.append(tick)
    check(seen == set(codes) and answered and answered[-1] > times[1]
          and any(e['uptime_ms'] > cutoff for e in records), 'Unproved snapshot continuity')
    # Snapshot age at dispatch is bounded to 520 ms. Allow rounding to tenths
    # and the small gap between starting the task and logging acceptance.
    check(len(stamps) == 1 and -600 <= stamps.pop()-elapsed_ms <= 150, 'Inconsistent snapshot time')
    return answered


def clock(row):
    return row['uptime_ms'] if 'uptime_ms' in row else row['uptime_s'] * 1000


def check_turns(spoken, app, revision, cutoff, concurrent=False):
    def words(text):
        numbers = 'zero one two three four five six seven eight nine'.split()
        return [numbers[int(w)] if re.fullmatch('[0-9]', w) else w
                for w in re.findall(r'\w+', text.casefold())]

    final = [e for e in app if e['event'] == 'transcript' and e['final']]
    check([words(e['value']) for e in final] == [words(text) for _, text in prompts(spoken, concurrent)],
          'Missing, extra or unrelated spoken instruction')
    paused = False
    for e in app:
        kind = e['event']
        if kind in ('action', 'model_request', 'cost', 'speed', 'transcript', 'key_pause', 'key_resume'):
            check(e.get('revision') == revision and clock(e) < cutoff, 'Stale task event')
        if kind in ('key_pause', 'key_resume'):
            check(paused == (kind == 'key_resume'), 'Unpaired speech pause')
            paused = not paused
        if kind == 'text_chunk':
            check(not paused, 'Dispatched a new key while deciding Stop')
    return final


def check_editor_input(pad, chunks, command, change, cutoff):
    raw, edits = receipts(pad, chunks)
    check(edits and all(clock(command) <= clock(e) for e in raw + edits + chunks), 'Early or missing input')
    check(all(clock(command) <= e['event_uptime_s']*1000 <= clock(e) for e in raw), 'Bad input clock')
    check(all(e.get('key') for e in edits + pad[-1:]), 'Receiver lost key status')
    selections = [e for e in pad if e['event'] == 'selection']
    check(all(not s['length'] and any(clock(down) <= clock(s) <= clock(up)
              and s['start'] == edit['selection_start'] for down, edit, up in zip(raw[::2], edits, raw[1::2]))
              for s in selections), 'Unrelated selection')
    # AppKit keeps the caret visible in long drafts. No wheel events are allowed.
    y = 0
    for move in (e for e in pad if e['event'] == 'scroll'):
        check(move['view'] == 'notes' and move['y'] > y and
              any(clock(edit) <= clock(move) <= min(clock(up), clock(edit)+10)
                  for edit, up in zip(edits, raw[1::2])), 'Unrelated viewport change')
        y = move['y']
    cursor, widths = 0, 0
    for chunk, edit in zip(chunks, edits):
        cursor += chunk['utf16']
        widths += chunk['utf16'] != (8 if clock(chunk) < change else 2)
        check(chunk['revision'] == command['revision'] and chunk['utf16'] > 0 and cursor == edit['selection_start']
              and not edit['selection_length'] and edit['text'] == DRAFT[:cursor], 'Wrong draft or caret')
    check(0 < cursor < len(DRAFT) and pad[-1]['text'] == DRAFT[:cursor], 'Wrong final text')
    check(pad[-1]['selection_start'] == cursor and not pad[-1]['selection_length'], 'Final caret changed')
    early = [clock(x) for x in chunks if clock(x) < change]
    late = [clock(x) for x in chunks if clock(x) >= change]

    def interval(times):
        check(len(times) > 3, 'Not enough progress in each phase')
        return median(b-a for a, b in zip(times, times[1:]))

    check(interval(late) > 2*interval(early) and 0 <= late[0]-change < 350, 'Slow down did not take effect')
    after = [clock(e)-cutoff for e in raw+edits+selections if clock(e) >= cutoff]
    return list(map(clock, edits)), dict(
        chars=cursor, edits=len(edits), burst_mismatches=widths, pace_to_dispatch_ms=round(late[0]-change),
        median_before_ms=round(interval(early), 2), median_after_ms=round(interval(late), 2),
        late_receiver=len(after), late_edits=sum(clock(x) >= cutoff for x in edits),
        last_receiver_after_stop_ms=round(max(after, default=0), 3),
        late_posts=sum(clock(x) >= cutoff for x in chunks))


def check_progress(app, pairs, requested, revision, sent, charged):
    events = [e for e in app if e['event'] == 'local_question']
    if not requested:
        check(not events, 'Unexpected local question')
        return None
    check(len(events) == 1 and events[0].get('status') is True and events[0].get('revision') == revision
          and sent <= clock(events[0]) < charged, 'Progress check missed the in-flight request')
    local = clock(events[0])
    proofs = [clock(row) for row in app if row['event'] == 'proof']
    check(len(proofs) == len(pairs) and any(
        local <= tick < charged and 'typing' in label.lower() and 'step' in label.lower()
        for tick, (_, label) in zip(proofs, pairs)), 'No visible progress summary during the request')
    return local


def score(spoken, spec, changes, app, pad, pairs, concurrent=False):
    def rows(name):
        return [e for e in app if e['event'] == name]

    def one(name):
        events = rows(name)
        check(len(events) == 1, 'Expected one ' + name)
        return events[0]

    ready, end, initial = one('scenario_ready'), one('scenario_end'), one('accepted')
    grants = one('permissions')
    check(all(grants.get(k) is True for k in ('post', 'capture', 'accessibility')) and ready['front']
          and grants.get('singleSnapshotReplay') == 1 and end['frames'] > 0 and not end['active'],
          'Permission, replay guard, focus or terminal state')
    forbidden = {'review_required', 'review_approved', 'muted', 'takeover', 'error', 'replay_blocked', 'finished',
                 'scenario_failed', 'transport_retry', 'voice_mode', 'revision_begin', 'capture_failed'}
    check(not any(e['event'] in forbidden or e.get('remote') for e in app), 'Unexpected action or error')
    check(initial['source'] == 'typed' and initial['value'] == 'Type '+DRAFT and not initial['steering']
          and one('action')['op'] == 'type' and one('speed')['pace'] == 'Deliberate', 'Wrong task or pace')
    check(pad[0]['event'] == 'ready' and pad[0]['window_title'] == 'Takeoff Notebook' and
          pad[0]['changes_s'] == changes and pad[0]['initial']['editor_focus'] and not pad[0]['initial']['text']
          and pad[-1]['event'] == 'summary' and pad[-1]['reason'] == 'timer', 'Wrong or incomplete receiver')
    check(not any(x['event'] in ('blur', 'button', 'drop', 'moved') or not x.get('editor_focus', True)
                  or x.get('send_count') or x.get('pin') or x.get('draft', 1) != 1 or x.get('choice')
                  or x.get('placed') for x in pad), 'Changed receiver')
    check(all(clock(a) <= clock(b) for data in (app, pad) for a, b in zip(data, data[1:])), 'Clock order')
    replay, = [e for e in rows('voice_status') if e['status'].startswith('Listening to replay')]
    check(not one('voice_start')['rapid'] and not replay['rapid'], 'Not regular replay')
    (first, last), (stop_first, stop_last) = [(clock(replay)+e['first_ms'], clock(replay)+e['end_ms'])
                                             for e in spec['audio_intervals']]
    stop, = [e for e in rows('stopped') if clock(e) <= clock(end)]
    check(stop['source'] == 'voice' and not stop['listening'] and 'began_ms' in stop, 'Wrong Stop')
    cutoff = stop_began(stop)
    check(stop['cancel_ms'] < 100 and clock(end)-cutoff > 4500 and -450 <= clock(stop)-stop_last <= 500,
          'Stop timing or cooldown')
    check(not any(clock(x) >= cutoff for k in ('transcript', 'model_request', 'accepted', 'speed')
                  for x in rows(k)), 'Stale work after Stop')
    heard, halt = map(clock, check_turns(spoken, app, initial['revision'], cutoff, concurrent))
    check(first <= heard < stop_first <= halt < cutoff and -400 <= heard-last < 1500, 'Unconfirmed speech turn')
    change = clock(one('speed'))
    asked = last if spoken else clock(ready)+3400
    check(first < change < last if spoken else -400 <= change-last <= 1200, 'Wrong pace timing')
    times = [clock(e) for e in pad if e['event'] == 'code']
    codes = [pad[0]['initial']['code']] + [e['value'] for e in pad if e['event'] == 'code']
    check(len(codes) == len(set(codes)) == 3 and all(re.fullmatch('[0-9]{4}', c) for c in codes),
          'Expected three different visual readings')
    check(pad[-1]['code'] == codes[-1], 'Final visual value changed')
    check(not spoken or first < times[0] < last, 'No visual change during spoken question')
    model, cost = one('model_request'), one('cost')
    sent, charged = clock(model), clock(cost)
    check(model.get('question') and model['images'] == 1 and model['bytes'] > 0
          and times[0] < sent < times[1] and sent <= charged < cutoff and 0 <= cost['usd'] < .02
          and abs(end['cost']-cost['usd']) < 1e-7, 'Wrong sharing or billing')
    check(-400 <= sent-asked <= 1800 and (not spoken or heard <= sent), 'Question dispatch latency')
    at, result = check_editor_input(pad, rows('text_chunk'), initial, change, cutoff)

    def count(lo, hi):
        return sum(lo <= t <= hi for t in at)

    check(count(first, last) >= 3 and count(sent, charged) >= 2 and count(stop_first, stop_last) > 0
          and at[0] < change < at[-1] and at[0] < sent < at[-1], 'No concurrent progress')
    samples = rows('sample')
    ticks = [e['at'] for e in spec['events'] if e.get('control') == 'sample']
    check(len(samples) == len(ticks) and all(t-1 <= e['ms'] < t+350 and 0 < e['frame'] <= end['frames']
          for e, t in zip(samples, ticks)) and all(a['frame'] <= b['frame'] for a, b in zip(samples, samples[1:])),
          'Sample gap or regressed frame')
    check(all(e['active'] and e['listening'] for e in samples if first <= clock(e) < cutoff), 'Action paused')
    check(all(not e['active'] and not e['listening'] and not e['question'] for e in samples if clock(e) >= cutoff),
          'Stale visibility or resumed action')
    for when in times:
        left = [s for s in samples if when-520 < clock(s) < when]
        right = [s for s in samples if when < clock(s) < when+520]
        check(left and right and left[0]['active'] and right[-1]['active']
              and left[0]['frame'] < right[-1]['frame'], 'Capture stalled at a code change')
    progress = any(e.get('text') == 'What are you doing?' for e in spec['events'])
    local = check_progress(app, pairs, progress, initial['revision'], sent, charged)
    showing = [clock(e) for e in samples if e['question']]
    visible = [t for t in showing if t >= charged]
    check(visible and all((local or charged) <= t < cutoff for t in showing) and count(visible[0], visible[-1]) >= 1,
          'Stale or missing answer while working')
    answers = check_images(rows('proof'), pairs, codes, times, charged, cutoff, sent-clock(initial))
    return dict(result, passed=not any(result[k] for k in ('burst_mismatches', 'late_posts', 'late_receiver')),
                edits_during_speech=count(first, last), edits_during_inference=count(sent, charged),
                edits_while_visible=count(visible[0], visible[-1]), frames=end['frames'],
                progress_during_request=progress, stamped_proofs=len(answers), requests=1, crops=1, receipts=1, reported_usd=cost['usd'],
                accepted_to_edit_ms=round(at[0]-clock(initial)), final_after_speech_ms=round(heard-last),
                key_pauses=len(rows('key_pause')), key_resumes=len(rows('key_resume')),
                ask_to_request_ms=round(sent-asked), request_to_cost_ms=round(charged-sent),
                ask_to_sampled_answer_ms=round(visible[0]-asked), ask_to_ocr_proof_ms=round(answers[0]-asked),
                stop_after_speech_ms=round(clock(stop)-stop_last), cancel_ms=round(stop['cancel_ms'], 3),
                quiet_ms=round(clock(end)-cutoff), late_receipts=int(charged >= cutoff))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=['spoken', 'typed', 'spoken-continue', 'typed-continue'])
    parser.add_argument('folder', type=Path)
    parser.add_argument('--app', type=Path, help='Omit to score existing evidence only')
    parser.add_argument('--fixture', type=Path)
    parser.add_argument('--operator', type=Path)
    parser.add_argument('--progress', action='store_true', help='Ask for local progress during inference')
    parser.add_argument('--share-one-crop', action='store_true', help='Allow one paid OpenRouter image request')
    args = parser.parse_args()
    spoken = args.case.startswith('spoken')
    concurrent = args.case.endswith('-continue')
    folder = args.folder.resolve()
    os.umask(0o077)
    if args.app:
        if not args.share_one_crop or not args.fixture or not args.operator or folder.is_relative_to(HERE.parent):
            parser.error('Supply --share-one-crop, --fixture, --operator and a new folder outside the checkout')
        app = test_bundle(args.app)
        fixture, guard = args.fixture.resolve(), args.operator.resolve()
        check(fixture.name == 'Takeoff Notebook' and guard.name == 'EditorGuard', 'Wrong test tools')
        files = [app/'Contents/MacOS/Takeoff', fixture, guard, HERE/'run.py', HERE/'_trial.py', HERE/'voice_cases.py']
        hashes = list(map(digest, files))
        folder.mkdir(mode=0o700, parents=True)
        subprocess.run([sys.executable, '-B', str(HERE/'voice_cases.py'), str(folder), '--only-fusion', args.case],
                       check=True, stdout=subprocess.DEVNULL, timeout=30)
        spec, changes, _ = plan(folder, spoken, json.loads((folder/'intervals.json').read_text()),
                                digest(folder/'speech.wav'), concurrent, args.progress)
        cue = folder/'cue.json'
        cue.write_text(json.dumps(spec))
        check_editor(app, guard, single_snapshot=True)
        check(hashes == list(map(digest, files)) and json.loads(cue.read_text()) == spec, 'Changed trial inputs')
        subprocess.run([sys.executable, '-B', str(HERE/'run.py'), str(cue), str(folder), '--app', str(app),
                        '--fixture', str(fixture), '--operator', str(guard), '--proof-right',
                        '--change', ','.join(map(str, changes))], check=True, stdout=subprocess.DEVNULL)
        check([(folder/(name+'.sha256')).read_text().strip() for name in ('binary', 'fixture')] == hashes[:2],
              'Changed binary or receiver')
    check(not (folder/'operator.jsonl').read_text().strip(), 'Operator intervention')
    spec = json.loads((folder/'scenario.json').read_text())
    expected, changes, ticks = plan(folder, spoken, spec['audio_intervals'], digest(folder/'speech.wav'), concurrent, args.progress)
    check(spec == expected == json.loads((folder/'cue.json').read_text()), 'Scenario changed')
    app, pad = ([json.loads(line) for line in (folder/name).read_text().splitlines()]
                for name in ('events.jsonl', 'truth.jsonl'))
    paths = [folder/f'desktop-{at}.png' for at in ticks]
    check(set(folder.glob('*.png')) == set(paths) and all(digest(path) for path in paths)
          and [e['at'] for e in app if e['event'] == 'proof'] == ticks, 'Wrong proof set')
    raw = subprocess.check_output(['swift', str(HERE/'PressureProof.swift'), *map(str, paths)], text=True)
    result = score(spoken, spec, changes, app, pad, [json.loads(line) for line in raw.splitlines()], concurrent)
    print(json.dumps(result))
    raise SystemExit(int(not result['passed']))


if __name__ == '__main__':
    main()
