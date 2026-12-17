#!/usr/bin/env python3
"""Exercise text entry in the local WebKit receiver. Run one new process per case."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile

from _trial import check_editor, test_bundle
from compose import fixture

CASES = ('single', 'multiple', 'partial', 'refuse', 'replace')


def scenario(name):
    cues = [(800, 'type red kite')]
    goal = dict(recipient='red kite', subject='', body='')
    pace, expected = 1, 1
    if name == 'multiple':
        cues += [(1750, 'press tab then type Conference room'),
                 (2700, 'press tab then type Please leave the café lights on.')]
        goal.update(subject='Conference room', body='Please leave the café lights on.')
        expected = 3
    elif name == 'replace':
        cues.append((1750, 'press cmd+a then type Blue Planet'))
        goal.update(recipient='Blue Planet')
        expected = 2
    elif name == 'partial':
        cues = [(800, 'type Meeting notes for December. ' + 'Review the two charts, then choose a version. ' * 7 + 'End.'),
                (2120, 'press cmd+a then type Final notes')]
        pace = 0
        goal.update(recipient='Final notes')
    elif name == 'refuse':
        cues = [(800, 'type One\nTwo')]
        goal.update(recipient='')
        expected = 0
    elif name != 'single':
        raise ValueError('Unknown case')
    return dict(duration=4600, cloud=False, pace=pace,
                events=[dict(at=t, text=s) for t, s in cues]), goal, expected


def score(dest, name):
    def rows(file):
        return [json.loads(s) for s in (dest / file).read_text().splitlines()]

    cue, goal, expected = scenario(name)
    if json.loads((dest / 'scenario.json').read_text()) != cue:
        raise ValueError('Unexpected scenario')
    start, *pointer, end = rows('truth.jsonl')
    app = rows('events.jsonl')

    def logged(kind):
        return [e for e in app if e['event'] == kind]

    access, = logged('permissions')
    ready, = logged('scenario_ready')
    finished, = logged('scenario_end')
    accepted, errors = logged('accepted'), logged('error')
    writes = [e for e in end['events'] if e['event'] == 'input']
    observed = end['values']
    complete = next((e for e in writes if all(e[k] == v for k, v in goal.items())), None)
    focuses = [x['field'] for x in end['events'] if x['event'] == 'focus']
    fields = ['recipient', 'titleField', 'bodyField'] if name == 'multiple' else ['recipient']
    passed = (start['event'] == 'ready' and end['event'] == 'summary' and not pointer
              and start.get('window_title') == 'Takeoff Notebook' and focuses == fields
              and all(e['field'] in fields for e in writes)
              and not (dest / 'operator.jsonl').read_text().strip()
              and not any(x.get('listening') or x.get('remote') for x in app)
              and all(a['uptime_ms'] <= b['uptime_ms'] for a, b in zip(app, app[1:]))
              and end['counts']['send'] == 0 and observed == goal
              and not any(e['event'] in ('pointer', 'mock-button') for e in end['events'])
              and all(e['trusted'] for e in writes)
              and all(access[k] for k in ('capture', 'accessibility', 'post'))
              and ready['front'] and not finished['active'] and finished['cost'] == 0
              and len(accepted) == len(cue['events']) and all(e['source'] == 'typed' for e in accepted)
              and not any(logged(k) for k in ('model_request', 'review_required', 'review_approved',
                                               'request', 'takeover', 'transcript', 'scenario_failed'))
              and len(logged('edit_verified')) == expected)
    actions = [x['op'] for x in logged('action')]
    if name == 'refuse':
        passed = (passed and len(errors) == 1 and 'line breaks' in errors[0]['reason']
                  and not actions and not writes)
    else:
        wanted = ['type'] + ['key', 'type'] * (len(cue['events']) - 1)
        passed = (passed and actions == wanted and complete is not None and not errors
                  and len(logged('finished')) == expected
                  and len(writes) == len(logged('text_chunk'))
                  and complete is writes[-1]
                  and logged('edit_verified')[-1]['revision'] == accepted[-1]['revision'])
    latest = accepted[-1]['uptime_ms'] if accepted else 0
    # Bound the DOM clock using the host times on each side of JavaScript startup.
    if name == 'partial':
        passed = (passed and accepted[-1]['steering']
                  and any(start['js_zero_max_s'] * 1000 + w['t_ms'] < latest for w in writes)
                  and not any(e['uptime_ms'] >= latest and e['revision'] == accepted[0]['revision']
                              for e in logged('text_chunk')))
    times = [round(start[k]*1000 + complete['t_ms'] - latest, 2)
             for k in ('js_zero_min_s', 'js_zero_max_s')] if complete else []
    if times and not 0 <= times[0] <= times[1]:
        passed = False
    return dict(case=name, exact=observed == goal, changes=len(writes), errors=len(errors),
                verified=len(logged('edit_verified')), correction_to_dom_ms=times, passed=passed)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('directory', type=Path)
    p.add_argument('--app', type=test_bundle, help='Run new supervised trials. Omit to score existing records.')
    p.add_argument('--operator', type=Path, help='Trusted EditorGuard executable. Required for new trials.')
    p.add_argument('--cases', choices=CASES, nargs='+', default=CASES)
    args = p.parse_args()
    if bool(args.app) != bool(args.operator):
        p.error('Choose both --app and --operator to run new trials.')
    root = Path(__file__).resolve().parent
    if args.app:
        args.directory.mkdir(parents=True)
    passed = True
    with tempfile.TemporaryDirectory() as scratch:
        host = fixture(Path(scratch), menu=True, inspect=True) if args.app else None
        for name in args.cases:
            dest = args.directory / name
            if args.app:
                check_editor(args.app, args.operator)
                dest.mkdir()
                source = dest / 'cue.json'
                source.write_text(json.dumps(scenario(name)[0]))
                subprocess.run([sys.executable, '-B', str(root / 'run.py'), str(source), str(dest),
                                '--app', str(args.app), '--fixture', str(host), '--text', 'mail',
                                '--operator', str(args.operator.resolve())], check=True, stdout=subprocess.DEVNULL)
            report = score(dest, name)
            print(json.dumps(report), flush=True)
            passed &= report['passed']
    return 0 if passed else 1


if __name__ == '__main__':
    sys.exit(main())
