#!/usr/bin/env python3
"""Score a real-time voice, typed revision, progress and cancellation trial in Notebook."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import unicodedata
from typing import NamedTuple

from stop_time import stop_began


class Fixture(NamedTuple):
    title: str
    changes: tuple
    rows: tuple

    @property
    def draft(self):
        return self.title + '\n'.join('• ' + row for row in self.rows)

    @property
    def revised(self):
        return self.title + '\n'.join(f'{i}. {row}' for i, row in enumerate(self.rows, 1))


ORIGINAL = Fixture('Tide pools 🌊\n', (2.70, 4.25, 6.42), (
    'Fresh green fronds at the northern edge, above the rocks.',
    'Pink coralline algae along cracks under the upper shelf.',
    'Small mussels clustering on the shaded side of the outcrop.',
    'Two anemones drifting beneath a broad arch, close to shore.',
    'Pale sand settling between pockets of bright red seaweed.',
    'Purple sea stars near the submerged ledges below the steps.',
    'A silver shoal passing through the narrow channel at dusk.',
))
TRANSFER = Fixture('Fête du vélo 🚲\n', (2.82, 3.97, 6.05), (
    '朝の地図を確認して、橋の近くで会いましょう。',
    'Start the ride at the north gate of the botanical garden.',
    'Spot the blue markers on the path through the orchard.',
    'Meet cyclists at the broad steps overlooking the river.',
    'Reserve the shaded picnic table at the summit of the hill.',
    'Bring spare rain jackets and a map for the return journey.',
    'Pass the brick station and follow the path into town.'
))


def prompts(name):
    if name == 'question':
        return [(1550, 'What is happening right now?'), (7400, 'Stop.'), (9910, 'Cerulean.')]
    return [(2190, 'Please turn the list into numbers.'), (9910, 'Cerulean.')]


def scenario_events(name, fixture=ORIGINAL):
    events = [dict(at=720, text='Type ' + fixture.draft)]
    if name == 'question':
        events.append(dict(at=5150, text='Actually, change these bullets to a numbered list.'))
    else:
        events.extend([dict(at=1630, text='/status'), dict(at=8390, text='Stop.')])
    return events + [dict(at=t, control='sample') for t in range(980, 13800, 125)]


def check(value, reason):
    if not value:
        raise ValueError(reason)


def cues(spec, name, fixture=ORIGINAL):
    expected = [dict(at=100, audio=spec['events'][0]['audio']), *scenario_events(name, fixture)]
    check(spec['events'] == sorted(expected, key=lambda e: e['at']) and spec['cloud'] is False
          and spec['rapid'] is False and spec['duration'] == 13800 and spec['pace'] == 0
          and spec['voice_case'] == name and not spec.get('acoustic'), 'Changed scenario')
    spoken = spec['audio_intervals']
    check(len(prompts(name)) == len(spoken) and all(
        line == cue['prompt'] and position <= cue['first_ms'] < cue['end_ms'] <= position + 3000
        for (position, line), cue in zip(prompts(name), spoken)), 'Wrong speech cues')
    return spoken


def receipts(pad, chunks):
    """Require one unmodified key pair around each text insertion."""
    raw = [e for e in pad if e['event'].startswith('NSEventType')]
    edits = [e for e in pad if e['event'] == 'text']
    check(len(raw) == len(chunks)*2 == len(edits)*2 and all(
        e['key'] and not e['flags'] and not e['key_code'] and not e.get('repeat')
        and e['event'] == f'NSEventType(rawValue: {10+i%2})'
        for i, e in enumerate(raw)), 'Unexpected or missing input')
    check(all(down['uptime_s'] <= edit['uptime_s'] <= up['uptime_s'] for down, edit, up in
              zip(raw[::2], edits, raw[1::2])), 'Missing key evidence')
    return raw, edits


def score(name, spec, app, pad, fixture=ORIGINAL):
    spoken = cues(spec, name, fixture)
    draft, revised = fixture.draft, fixture.revised
    question = name == 'question'

    def rows(key):
        return [x for x in app if x['event'] == key]

    grants, = rows('permissions')
    ready, = rows('scenario_ready')
    end, = rows('scenario_end')
    check(all(grants[k] for k in ('accessibility', 'post', 'capture')) and ready['front'], 'Missing access or focus')
    check(not end['active'] and not end['cost'] and end['frames'] > 0, 'Incomplete trial')
    forbidden = {'model_request', 'cost', 'error', 'scenario_failed', 'review_required', 'takeover',
                 'review_approved', 'finished', 'revision_verified', 'edit_verified', 'muted'}
    check(not any(e['event'] in forbidden or e.get('remote') for e in app), 'Unwanted event')
    check(pad[0]['event'] == 'ready' and pad[0]['window_title'] == 'Takeoff Notebook'
          and not pad[0]['initial']['text'] and pad[0]['initial']['editor_focus']
          and pad[0]['changes_s'] == list(fixture.changes) and pad[-1]['event'] == 'summary'
          and pad[-1]['reason'] == 'timer', 'Wrong receiver or incomplete run')
    check(all(a['uptime_ms'] <= b['uptime_ms'] for a, b in zip(app, app[1:])) and all(
        a['uptime_s'] <= b['uptime_s'] for a, b in zip(pad, pad[1:])), 'Clock order')
    check(not any(x['event'] in ('blur', 'button', 'drop', 'scroll', 'moved') or not x.get('editor_focus', True)
                  or x.get('send_count') or x.get('pin') or x.get('draft', 1) != 1
                  or x.get('choice') or x.get('placed') for x in pad), 'Changed receiver or unwanted operation')
    replay, = [r for r in rows('voice_status') if r['status'].startswith('Listening to replay')]
    start = replay['uptime_ms']
    stopped, = [x for x in rows('stopped') if x['uptime_ms'] <= end['uptime_ms']]
    check('began_ms' in stopped, 'Missing Stop handler entry')
    cutoff = stop_began(stopped)
    check(stopped['source'] == ('voice' if question else 'typed') and not stopped['listening']
          and 0 <= stopped['cancel_ms'] < 100 and end['uptime_ms'] - cutoff > 4500, 'Stop or cooldown')
    check(not any(e['uptime_ms'] > stopped['uptime_ms'] for e in rows('transcript')), 'Late transcript')
    commands = rows('accepted')
    initial, revision = commands
    change = revision['uptime_ms']
    check(initial['source'] == 'typed' and not initial['steering'] and revision['steering']
          and revision['source'] == ('typed' if question else 'voice') and revision['listening']
          and [e['op'] for e in rows('action')] == ['type'], 'Correction did not steer the running task')
    begin, = rows('revision_begin')
    check(change <= begin['uptime_ms'] < cutoff, 'Revision out of order')
    chunks = rows('text_chunk')
    raw, edits = receipts(pad, chunks)
    check(all(initial['uptime_ms'] <= e['uptime_s']*1000 < cutoff for e in raw + edits)
          and all(e['uptime_ms'] < cutoff and e['revision'] ==
                  (initial if e['uptime_ms'] < change else revision)['revision'] for e in chunks), 'Late or stale input')
    # A release in the new task still belongs to the old key pair.
    # Compare each dispatch with both edges and the receiver's actual caret.
    def units(text):
        return len(text.encode('utf-16-le')) // 2

    check(begin['preserved_utf16'] == units(fixture.title), 'Unexpected preserved heading')
    lengths = {initial['revision']: 0, revision['revision']: units(fixture.title)}
    for chunk, down, edit, up in zip(chunks, raw[::2], edits, raw[1::2]):
        new = chunk['uptime_ms'] >= change
        check(all((r['uptime_s'] * 1000 >= change) == new for r in (down, edit, up)),
              'Key crossed the correction boundary')
        key = chunk['revision']
        lengths[key] += chunk['utf16']
        check(lengths[key] == units(edit['text']) == edit['selection_start'] and not edit['selection_length'],
              'Mismatched receipt or insertion point')
    before = [e for e in edits if e['uptime_s']*1000 < change]
    after = edits[len(before):]
    norm = lambda x: unicodedata.normalize('NFC', x['text'])
    check(before and after and norm(edits[-1]) == norm(pad[-1]) and norm(before[-1]) != draft
          and norm(after[-1]) != revised and all(draft.startswith(norm(e)) for e in before)
          and all(revised.startswith(norm(e)) and norm(e).startswith(fixture.title) for e in after), 'Wrong draft prefix')
    check(all(len(norm(a)) < len(norm(b)) for group in (before, after)
              for a, b in zip(group, group[1:])), 'Lost progress')
    samples = rows('sample')
    ticks = [e['at'] for e in spec['events'] if e.get('control') == 'sample']
    check(len(samples) == len(ticks) and all(
        left <= s['ms'] < right and 0 < s['frame'] <= end['frames']
        for s, left, right in zip(samples, ticks, [*ticks[1:], spec['duration']]))
        and all(x['frame'] <= y['frame'] for x, y in zip(samples, samples[1:])),
        'Missing, late or out-of-order frame sample')
    a, b = start + spoken[0]['first_ms'], start + spoken[0]['end_ms']
    during = [e for e in samples if a <= e['uptime_ms'] <= b]
    moving = sum(a <= e['uptime_s']*1000 <= b for e in before)
    check(moving >= 3 and len(during) >= 3 and during[-1]['frame'] > during[0]['frame']
          and all(e['active'] and e['listening'] for e in during), 'No concurrent activity')
    heard = [e['uptime_ms'] for e in rows('transcript') if e['final'] and a <= e['uptime_ms'] <= change]
    check(heard, 'No finalized speech during the first utterance')
    answers = [e for e in samples if e['question']]
    ask = b if question else ready['uptime_ms'] + 1630
    check(answers and all(e['active'] and e['listening'] and ask-300 < e['uptime_ms'] < change
                          for e in answers) and any(answers[0]['uptime_ms'] <= e['uptime_s']*1000 < change
                                                  for e in before), 'No overlapping answer or stale answer')
    check(all(not e['question'] and not e['listening'] and not e['active'] for e in samples
              if e['uptime_ms'] > stopped['uptime_ms']), 'Restarted after Stop')
    codes = [r['uptime_s']*1000 for r in pad if r['event'] == 'code']
    check(len(codes) == len(fixture.changes) == len({r['value'] for r in pad if r['event'] == 'code'}),
          'Missing visual updates')
    for t in codes:
        left = [s for s in samples if t-450 < s['uptime_ms'] < t]
        right = [s for s in samples if t < s['uptime_ms'] < t+450]
        check(left and right and left[0]['active'] and right[-1]['active'] and
              left[0]['frame'] < right[-1]['frame'], 'Stalled capture')
    visible = sum(answers[0]['uptime_ms'] <= e['uptime_s']*1000 <= answers[-1]['uptime_ms'] for e in before)
    check(visible > 0, 'No edit bracketed by visible answer samples')
    result = dict(case=name, edits=len(edits), edits_in_first_phrase=moving, edits_during_answer=visible,
                  frame_count=end['frames'], last_key_before_stop_ms=round(cutoff - raw[-1]['uptime_s']*1000, 3),
                  first_edit_ms=round(before[0]['uptime_s']*1000 - initial['uptime_ms']),
                  largest_edit_gap_ms=round(1000*max(y['uptime_s'] - x['uptime_s'] for x, y in zip(edits, edits[1:]))),
                  final_after_speech_ms=round(heard[-1] - b), sampled_answer_ms=round(answers[0]['uptime_ms'] - ask),
                  retype_ms=round(after[0]['uptime_s']*1000 - change),
                  cancel_ms=round(stopped['cancel_ms'], 3), quiet_ms=round(end['uptime_ms'] - cutoff),
                  frame_changes_checked=len(codes))
    if question:
        first, last = start + spoken[1]['first_ms'], start + spoken[1]['end_ms']
        check(any(first <= e['uptime_s']*1000 <= last for e in after), 'No typing during spoken Stop')
        result['stop_after_speech_ms'] = round(stopped['uptime_ms'] - last)
        result['last_edit_after_speech_ms'] = round(after[-1]['uptime_s']*1000 - last)
        check(-450 <= result['stop_after_speech_ms'] <= 500, 'Slow spoken Stop')
    else:
        result['accept_after_speech_ms'] = round(change - b)
        result['edit_after_speech_ms'] = round(after[0]['uptime_s']*1000 - b)
        check(-300 <= change-b <= 1100, 'Slow spoken revision')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=['question', 'revision'])
    parser.add_argument('folder', type=Path)
    parser.add_argument('--app', type=Path, help='Explicit isolated test bundle. Otherwise only score existing records.')
    parser.add_argument('--fixture', type=Path)
    parser.add_argument('--operator', type=Path)
    parser.add_argument('--transfer', action='store_true', help='Use a multilingual draft and different update times')
    args = parser.parse_args()
    fixture = TRANSFER if args.transfer else ORIGINAL
    folder = args.folder.resolve()
    if args.app:
        if not args.operator or not args.fixture:
            parser.error('Supply the passive EditorGuard and disposable Notebook')
        from _trial import check_editor
        folder.mkdir(mode=0o700, parents=True)
        base = Path(__file__).resolve().parent
        generate = [sys.executable, '-B', str(base/'voice_cases.py'), str(folder), '--only-interleaved', args.case]
        if args.transfer:
            generate.append('--transfer')
        subprocess.run(generate, check=True, stdout=subprocess.DEVNULL)
        cue = folder / (args.case+'.json')
        spec = json.loads(cue.read_text())
        cues(spec, args.case, fixture)
        check_editor(args.app, args.operator)
        subprocess.run([sys.executable, '-B', str(base/'run.py'), str(cue), str(folder), '--app', str(args.app),
                        '--fixture', str(args.fixture), '--operator', str(args.operator),
                        '--change', ','.join(map(str, fixture.changes))], check=True, stdout=subprocess.DEVNULL)
    check(not (folder/'operator.jsonl').read_text().strip(), 'Operator intervention')
    spec = json.loads((folder/'scenario.json').read_text())
    check(hashlib.sha256((folder/(args.case+'.wav')).read_bytes()).hexdigest() == spec['audio_sha256'], 'Audio hash')
    read = lambda name: [json.loads(line) for line in (folder/name).read_text().splitlines()]
    print(json.dumps(score(args.case, spec, read('events.jsonl'), read('truth.jsonl'), fixture)))


if __name__ == '__main__':
    main()
