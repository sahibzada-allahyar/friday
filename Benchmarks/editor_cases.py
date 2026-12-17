#!/usr/bin/env python3
"""Eight AppKit receiver checks. Score existing traces unless --app is supplied."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import unicodedata

from stop_time import stop_began


def cases():
    def sample(name, initial, goal=None, correction=None, *, prefix='Type ', slow=False,
               at=2350, duration=4650):
        events = [dict(at=810, text=prefix + initial)]
        if correction:
            events.append(dict(at=at, control='stop') if name == 'button' else dict(at=at, text=correction))
        spec = dict(duration=duration, cloud=False, pace=0 if slow else 1, events=events)
        return name, spec, initial, initial if goal is None else goal

    yield sample('scripts', 'گھر تک کا راستہ\n京橋駅 → 西口 🚇\nAleja Żółta · 18 °C\n東京と京都 🇯🇵')
    yield sample('literal', 'Sketch a route and then type the distance in kilometres.', prefix='Insert text ')
    yield sample('note', 'Measure the east wall and then type the height.', goal='', prefix='Add a note saying ')
    heading = 'Österlen 🇸🇪\n'
    rows = ['豆乳とお茶', 'Lunch i Simrishamn', 'شام کی سیر']
    bullets = heading + '\n'.join('• ' + x for x in rows)
    numbers = heading + '\n'.join(f'{i}. {x}' for i, x in enumerate(rows, 1))
    yield sample('redirect', bullets, numbers, 'Preserve the title and number the lines.',
                 slow=True, at=1980, duration=6400)
    yield sample('format', numbers, bullets, 'Convert the numbered list to bullet points.', duration=5800)
    yield sample('quote', 'Menu du jour\n• Salad\n• Tea', "Menu du jour\n1. Chef’s soup\n2. Kid's bowl",
                 "Keep the header and replace the items with a numbered list of exactly “Chef’s soup” and “Kid's bowl”.",
                 duration=5800)
    phrase = 'Along the ridge, the path turns east and follows the stream. ' * 4 + 'Fin.'
    yield sample('typed', phrase, correction='Please stop.', slow=True, at=2080)
    yield sample('button', phrase, correction='stop', slow=True, at=2360)


def check(value, reason):
    if not value:
        raise ValueError(reason)


def normalized(text):
    return unicodedata.normalize('NFC', text)


def score(folder, case):
    name, spec, original, expected = case
    check(json.loads((folder / 'scenario.json').read_text()) == spec, 'Changed scenario')
    check(not (folder / 'operator.jsonl').read_text().strip(), 'Operator interrupted the run')
    app = [json.loads(line) for line in (folder / 'events.jsonl').read_text().splitlines()]
    pad = [json.loads(line) for line in (folder / 'truth.jsonl').read_text().splitlines()]

    def events(key):
        return [x for x in app if x['event'] == key]

    grants, = events('permissions')
    ready, = events('scenario_ready')
    end, = events('scenario_end')
    check(all(grants[k] for k in ('capture', 'accessibility', 'post')) and ready['front'], 'Missing access or focus')
    check(not end['active'] and not end['cost'] and end['frames'] > 0, 'Incomplete local trial')
    forbidden = {'request', 'model_request', 'cost', 'scenario_failed', 'takeover', 'transcript', 'review_required', 'review_approved', 'error'}
    check(not any(e['event'] in forbidden or e.get('listening') or e.get('remote') for e in app), 'Unexpected app event')
    check(pad[0].get('window_title') == 'Takeoff Notebook', 'Wrong receiver title')
    check(pad[0]['event'] == 'ready' and not pad[0]['initial']['text'] and pad[0]['initial']['editor_focus']
          and pad[-1]['event'] == 'summary' and pad[-1]['reason'] == 'timer', 'Bad receiver')
    check(all(x['event'] != 'blur' and x.get('editor_focus', True) and not x.get('send_count')
              and not x.get('pin') and x.get('draft', 1) == 1 and not x.get('choice') and not x.get('placed')
              for x in pad), 'Changed destination or extra action')
    check(all(a['uptime_ms'] <= b['uptime_ms'] for a, b in zip(app, app[1:])) and
          all(a['uptime_s'] <= b['uptime_s'] for a, b in zip(pad, pad[1:])), 'Nonmonotonic clock')
    chunks = events('text_chunk')
    raw = [e for e in pad if e['event'].startswith('NSEventType')]
    check(len(raw) == 2 * len(chunks) and all(
        e['key'] and not e['key_code'] and not e['flags'] and e['event'] == f'NSEventType(rawValue: {10 + i % 2})'
        for i, e in enumerate(raw)), 'Missing or unexpected key pair')
    check([x['op'] for x in events('action')] == ['say' if name == 'note' else 'type'], 'Wrong action')
    commands = events('accepted')
    check(len(commands) == (2 if name in ('redirect', 'format', 'quote') else 1)
          and all(x['source'] == 'typed' for x in commands), 'Wrong typed instruction count')
    changes = [e for e in pad if e['event'] == 'text']
    text = normalized(pad[-1]['text'])
    result = dict(case=name, edits=len(changes), keys=len(raw))
    if name == 'note':
        applied, = events('applied')
        check(not raw and not changes and not text and applied['marks'] > 0, 'Missing note or unwanted input')
        return result
    check(changes and len(changes) == len(chunks) and normalized(changes[-1]['text']) == text
          and all(down['uptime_s'] <= edit['uptime_s'] <= up['uptime_s']
                  for down, edit, up in zip(raw[::2], changes, raw[1::2])), 'Missing edit evidence')
    check(commands[0]['uptime_ms'] <= raw[0]['uptime_s'] * 1000 <= raw[-1]['uptime_s'] * 1000 <= end['uptime_ms'],
          'Input outside the active task')
    result['start_ms'] = round(changes[0]['uptime_s'] * 1000 - commands[0]['uptime_ms'], 3)
    if name in ('typed', 'button'):
        stopped, = [x for x in events('stopped') if x['uptime_ms'] <= end['uptime_ms']]
        start = stop_began(stopped)
        check(stopped['source'] == name and not events('finished') and not events('edit_verified')
              and 0 < len(text) < len(original) and all(text.startswith(e['text']) for e in changes)
              and original.startswith(text), 'Stop did not interrupt typing')
        check(all(r['uptime_s'] * 1000 < start for r in raw + changes)
              and all(c['uptime_ms'] < start for c in chunks), 'Late input')
        quiet = end['uptime_ms'] - stopped['uptime_ms']
        check(0 <= stopped['cancel_ms'] < 100 and quiet > 1400, 'Slow cancellation or short observation')
        return dict(result, cancel_ms=round(stopped['cancel_ms'], 3), quiet_ms=round(quiet, 3))
    target = normalized(expected)
    check(text == target, 'Wrong final text')
    last, = [e for e in events('finished') if e['revision'] == commands[-1]['revision']]
    kind = 'edit_verified' if len(commands) == 1 else 'revision_verified'
    proof, = [e for e in events(kind) if e['revision'] == commands[-1]['revision']]
    check(changes[-1]['uptime_s'] * 1000 <= proof['uptime_ms'] <= last['uptime_ms'] <= end['uptime_ms'],
          'Early or stale verification')
    if len(commands) == 1:
        check(len(events('edit_verified')) == 1 and all(target.startswith(normalized(e['text'])) for e in changes),
              'Unverified or out-of-order literal')
        return result
    final = commands[-1]
    moment = final['uptime_ms']
    before = [x for x in changes if x['uptime_s'] * 1000 < moment]
    after = changes[len(before):]
    check(final['steering'] == (name == 'redirect') and before and after
          and len(events('revision_verified')) == 1, 'Missing revision or wrong steering state')
    check(all(normalized(original).startswith(normalized(e['text'])) for e in before)
          and (normalized(before[-1]['text']) != normalized(original)) == (name == 'redirect'), 'Wrong initial draft')
    heading = target.split('\n')[0] + '\n'
    check(all(target.startswith(normalized(e['text'])) and normalized(e['text']).startswith(heading) for e in after)
          and all(x['revision'] == final['revision'] for x in chunks if x['uptime_ms'] >= moment),
          'Heading lost or stale input')
    return dict(result, first_change_ms=round(after[0]['uptime_s'] * 1000 - moment, 3))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('destination', type=Path)
    parser.add_argument('--app', type=Path)
    parser.add_argument('--fixture', type=Path)
    parser.add_argument('--operator', type=Path)
    args = parser.parse_args()
    if args.app:
        if not args.operator or not args.fixture:
            parser.error('Live runs require --operator and --fixture')
        from _trial import check_editor
        args.destination.mkdir(mode=0o700, parents=True)
    for case in cases():
        folder = args.destination / case[0]
        if args.app:
            folder.mkdir(mode=0o700)
            cue = folder / 'cue.json'
            cue.write_text(json.dumps(case[1], ensure_ascii=False))
            check_editor(args.app, args.operator)
            subprocess.run([sys.executable, '-B', str(Path(__file__).with_name('run.py')), str(cue), str(folder),
                            '--app', str(args.app), '--fixture', str(args.fixture), '--operator', str(args.operator)],
                           check=True, stdout=subprocess.DEVNULL)
        print(json.dumps(score(folder, case)), flush=True)


if __name__ == '__main__':
    main()
