#!/usr/bin/env python3
"""Verify mid-write changes of pace and same-field drift with the owned Notebook."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

DRIFTS = ('selection', 'content', 'document', 'unavailable')
CASES = (*DRIFTS, 'accelerate', 'reverse')
DOCUMENT = ('Shade the grove, then mark the two paths across the river. ' * 64).strip()


def scenario(name):
    starts = {**dict.fromkeys(DRIFTS, 1), 'accelerate': 0, 'reverse': 2}
    events = [dict(at=650, text='Type ' + DOCUMENT)]
    if name == 'accelerate':
        events.append(dict(at=1610, text='Go faster'))
    if name == 'reverse':
        events.extend([dict(at=1280, text='Slow down'), dict(at=2350, text='Speed up')])
    return dict(duration=3500 if len(events) == 1 else 7200, cloud=False, pace=starts[name], events=events)


def check(value, reason):
    if not value:
        raise ValueError(reason)


def score(name, root):
    def read(file):
        return [json.loads(line) for line in (root/file).read_text().splitlines()]
    case = scenario(name)
    check(json.loads((root/'scenario.json').read_text()) == case, 'Changed instructions')
    check(not (root/'operator.jsonl').read_text().strip(), 'Operator intervention')
    app = read('events.jsonl')
    receiver = read('truth.jsonl')
    def rows(tag):
        return [e for e in app if e['event'] == tag]
    grants, = rows('permissions')
    ready, = rows('scenario_ready')
    end, = rows('scenario_end')
    command, = rows('accepted')
    action, = rows('action')
    check(command['source'] == 'typed' and command['value'] == case['events'][0]['text']
          and action['op'] == 'type' and not end['cost'] and end['frames'] > 0
          and ready['front'] and all(grants[k] for k in ('accessibility', 'post', 'capture')), 'Wrong initial state')
    check(not any(rows(k) for k in ('scenario_failed', 'model_request', 'transcript', 'takeover', 'review_required'))
          and not any(e.get('listening') or e.get('remote') or e.get('steering') for e in app), 'Unexpected activity')
    check(all(x[k] <= y[k] for data,k in ((app,'uptime_ms'),(receiver,'uptime_s')) for x,y in zip(data,data[1:]))
          and all(e['revision'] == command['revision'] and command['uptime_ms'] <= e['uptime_ms'] <= end['uptime_ms']
                  for e in app if e['event'] in ('action','speed','text_chunk','error','edit_verified','finished')),
          'Out of order or stale task')
    check(receiver[0]['event'] == 'ready' and receiver[0]['initial']['text'] == ''
          and receiver[0]['window_title'] == 'Takeoff Notebook' and not receiver[-1]['selection_length']
          and receiver[-1]['event'] == 'summary' and receiver[-1]['reason'] == 'timer'
          and not any(e['event'] in ('button', 'blur', 'drop', 'moved') or e.get('send_count') or not e.get('key', True) or
                      not e.get('editor_focus', True) for e in receiver), 'Unexpected receiver change')
    posts = rows('text_chunk')
    raw = [e for e in receiver if e['event'].startswith('NSEventType') or 'key_code' in e]
    edits = [e for e in receiver if e['event'] == 'text']
    drift = [e for e in receiver if e['event'] == 'drift']
    check(len(edits) == len(posts) >= 3 and len(raw) == 2 * len(edits) and
          all(e['event'] == f'NSEventType(rawValue: {10+i%2})' and not e.get('repeat') and
              e['key'] and not e['flags'] and not e['key_code'] and
              command['uptime_ms'] <= e['event_uptime_s']*1000 <= e['uptime_s']*1000
              for i,e in enumerate(raw)),
          'Extra or missing key events')
    check(all(command['uptime_ms'] <= down['uptime_s']*1000 <= edit['uptime_s']*1000
              <= up['uptime_s']*1000 <= end['uptime_ms']
              for down,edit,up in zip(raw[::2], edits, raw[1::2])), 'Misordered receipt')
    check(all(action['uptime_ms'] <= p['uptime_ms'] <= e['uptime_s']*1000 for p,e in zip(posts,edits)),
          'Missing or stale dispatch')
    # Every insertion may move the caret. The deliberate drift can move it again.
    ranges = [(d['uptime_s'], u['uptime_s'], e['selection_start'])
              for d,e,u in zip(raw[::2],edits,raw[1::2])]
    ranges += [(edits[2]['uptime_s'], c['uptime_s'], c['selection_start']) for c in drift]
    check(all(not e['length'] and any(a <= e['uptime_s'] <= b and e['start'] == at for a,b,at in ranges)
              for e in receiver if e['event'] == 'selection'), 'Unrelated selection change')
    overlaps = sum(a['uptime_s']*1000 > b['uptime_ms'] for a,b in zip(edits, posts[1:]))
    result = dict(case=name, edits=len(edits), queued=overlaps)
    valid = not overlaps and not end['active']
    result['first_edit_ms'] = round(edits[0]['uptime_s']*1000-command['uptime_ms'], 2)
    cursor = 0
    for edit, post in zip(edits[:3] if name in DRIFTS else edits, posts):
        if name not in ('document', 'unavailable'):
            check(edit.get('document') == receiver[0]['initial'].get('document'), 'Unexpected document change')
        cursor += post['utf16']
        check(post['utf16'] > 0 and DOCUMENT[:cursor] == edit['text'] and edit['selection_start'] == cursor
              and not edit['selection_length'], 'Wrong editor text or insertion point')
    if name in DRIFTS:
        change, = drift
        check(not rows('speed') and change['mode'] == name and edits[2]['uptime_s'] <= change['uptime_s'] <= raw[5]['uptime_s'], 'Incorrect drift')
        original = edits[2]['text']
        target = 'X' * len(original) if name == 'content' else original
        caret = 0 if name == 'selection' else len(original)
        check(change['text'] == target and change['selection_start'] == caret and DOCUMENT.startswith(original),
              'Incorrect perturbation')
        result.update(extra_edits=len(edits)-3, refused=bool(rows('error')))
        if name in ('document', 'unavailable'):
            after = 'second' if name == 'document' else 'absent'
            before = [receiver[0]['initial'], *edits[:3]]
            for expected, group in [('first', before), (after, [change, *edits[3:], receiver[-1]])]:
                check(all(s['document'] == expected and s['window'] == receiver[0]['window_id']
                          and s['key'] and s['editor_focus'] and not s['selection_length'] for s in group),
                      'Incorrect document change or window')
        why = {'document': 'The document changed.', 'unavailable': 'Could not verify the document.'}.get(
            name, 'Text or selection changed.')
        refusal = [e for e in rows('error') if e.get('reason', '').startswith(why)]
        result.update(reason_matched=len(refusal) == 1)
        if result['reason_matched']:
            elapsed = refusal[0]['uptime_ms'] - change['uptime_s'] * 1000
            result['refusal_ms'] = round(elapsed, 2)
            valid &= 0 <= elapsed and refusal[0]['uptime_ms'] <= end['uptime_ms']
        else:
            valid = False
        valid &= (len(edits) == 3 and len(rows('error')) == 1 and not rows('finished') and not rows('edit_verified')
                  and receiver[-1]['text'] == target and receiver[-1]['selection_start'] == caret
                  and end['uptime_ms'] - change['uptime_s'] * 1000 >= 1300)
    else:
        changes = rows('speed')
        check(not drift and [e['pace'] for e in changes] ==
              (['Fast'] if name == 'accelerate' else ['Deliberate', 'Fast']), 'No live pace change')
        result.update(phase_rates=[], change_to_edit_ms=[], total_ms=round(edits[-1]['uptime_s']*1000-command['uptime_ms'], 1))
        times = [command['uptime_ms'], *(e['uptime_ms'] for e in changes), end['uptime_ms']]
        for start, stop in zip(times, times[1:]):
            group = [(post['utf16'],edit['uptime_s']) for post,edit in zip(posts,edits)
                     if start <= post['uptime_ms'] < stop]
            check(len(group) >= 4 and group[-1][1] > group[0][1], 'Insufficient typing in phase')
            if start != times[0]:
                result['change_to_edit_ms'].append(round(group[0][1]*1000-start,2))
            result['phase_rates'].append(round(sum(n for n,t in group[1:])/(group[-1][1]-group[0][1]),1))
        slow, fast = result['phase_rates'][-2:]
        if name == 'reverse':
            fast = min(fast, result['phase_rates'][0])
        valid &= (fast >= 2*slow and receiver[-1]['text'] == DOCUMENT and len(rows('finished')) == 1
                  and receiver[-1]['selection_start'] == len(DOCUMENT)
                  and len(rows('edit_verified')) == 1 and not rows('error')
                  and edits[-1]['uptime_s']*1000 <= rows('edit_verified')[0]['uptime_ms']
                  <= rows('finished')[0]['uptime_ms'] <= end['uptime_ms'])
    return dict(result, passed=bool(valid))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('case', choices=CASES)
    parser.add_argument('folder', type=Path)
    parser.add_argument('--app', type=Path, help='Only launch when given the separate testing bundle')
    parser.add_argument('--operator', type=Path)
    parser.add_argument('--fixture', type=Path)
    args = parser.parse_args()
    root = args.folder.resolve()
    if args.app:
        if not args.operator or not args.fixture:
            parser.error('Specify the passive EditorGuard and the disposable Notebook')
        from _trial import check_editor
        root.mkdir(mode=0o700, parents=True)
        data = root/'cue.json'
        data.write_text(json.dumps(scenario(args.case)))
        check_editor(args.app, args.operator)
        flags = ['--edit-drift', args.case] if args.case in DRIFTS else []
        subprocess.run([sys.executable, '-B', str(Path(__file__).with_name('run.py')), str(data), str(root),
                        '--app', str(args.app), '--fixture', str(args.fixture), '--operator', str(args.operator),
                        *flags], check=True, stdout=subprocess.DEVNULL)
    result = score(args.case, root)
    print(json.dumps(result))
    raise SystemExit(int(not result['passed']))


if __name__ == '__main__':
    main()
