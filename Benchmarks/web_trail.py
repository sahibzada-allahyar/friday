#!/usr/bin/env python3
"""One supervised, scoped local WebKit run or offline scoring without any desktop access."""
import argparse
import hashlib
import json
import math
import os
import random
import statistics
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
ARROWS = ['left', 'right', 'down', 'up']
TRIALS = {'survey': (2001, 12, 460), 'relay': (2077, 16, 210), 'dash': (937, 18, 141)}
CELLS = {'0': 17, '871': 8, '1934': 34}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def stimulus(case, replay):
    if case in TRIALS:
        require(not replay, 'Choose replay only with directions.')
        seed, count, step = TRIALS[case]
        rng = random.Random(seed)
        events = [dict(at=800 + i*step, text=rng.choice(ARROWS)) for i in range(count)]
        duration = events[-1]['at'] + 1190
        return dict(cloud=False, pace=2, duration=duration,
                    events=events + [dict(at=duration-130, control='sample')])
    require(case == 'directions' and replay and replay.is_file(), 'Supply a generated directions.json.')
    raw = json.loads(replay.read_text())
    file = replay.resolve().with_name('directions.wav')
    expected = [dict(at=100, audio=str(file)), dict(at=6200, control='sample'),
                dict(at=11600, control='sample')]
    require(raw['voice_case'] == 'directions' and raw['cloud'] is False and raw['rapid'] is True
            and raw['duration'] == 13000 and raw['pace'] == 2 and raw['events'] == expected,
            'Only a local, unmodified launch replay is supported.')
    require(len(raw['audio_intervals']) == 11 and all(c['prompt'] in ARROWS for c in raw['audio_intervals']),
            'Expected 11 direction cues.')
    require(not file.is_symlink() and file.is_file() and file.stat().st_size < 500000 and
            hashlib.sha256(file.read_bytes()).hexdigest() == raw['audio_sha256'] ==
            '8d17227c4c6a2033417a7aeac4804c99b573df1884675796be54a5745f35441a',
            'This WAV differs from the verified English AAC replay. No launch.')
    # Rebuild the allowlisted schema so no unrelated controls reach the app.
    return dict(voice_case='directions', cloud=False, duration=13000, rapid=True, pace=2,
                audio_sha256=raw['audio_sha256'], audio_intervals=raw['audio_intervals'],
                events=expected + [dict(at=12870, control='sample')])


# Fixed repeated directions. Generate silent files only, with no audio device.
def echo(out):
    import array
    import wave
    commands = ('left', 'left', 'up', 'right', 'right', 'down',
                'left', 'up', 'up', 'right', 'down', 'down')
    syllables, cues = {}, []
    for word in ARROWS:
        aiff = out/(word+'.aiff')
        subprocess.run(['/usr/bin/say', '-v', 'Samantha', '-r', '176', '-o', aiff, word], check=True)
        part = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', aiff, '-ar', '16000', '-ac', '1',
                                       '-f', 's16le', '-'])
        samples = array.array('h', part)
        bins = [i for i in range(0, len(samples), 160)
                if sum(v*v for v in samples[i:i+160]) >= 160*(32768*.01)**2]
        require(bins and len(samples) <= 16000, 'Unexpected length or silence in local voice.')
        syllables[word] = (samples, bins[0]//16, bins[-1]//16+10)
    data = array.array('h', [0] * (14*16000))
    for i, word in enumerate(commands):
        part, first, last = syllables[word]
        at = 600+i*1000
        data[16*at:16*at+len(part)] = part
        cues.append(dict(prompt=word, first_ms=at+first, end_ms=at+last))
    target = out/'echo.wav'
    with wave.open(str(target), 'wb') as file:
        file.setparams((1, 2, 16000, len(data), 'NONE', 'not compressed'))
        file.writeframes(data.tobytes())
    return dict(voice_case='echo', cloud=False, duration=15500, rapid=True, pace=2,
                audio_intervals=cues, audio_sha256=hashlib.sha256(target.read_bytes()).hexdigest(),
                events=[dict(at=100, audio=str(target)), dict(at=15370, control='sample')])


def stats(values):
    return dict(n=len(values), median_ms=round(statistics.median(values), 2),
                p95_ms=round(sorted(values)[math.ceil(len(values)*.95)-1], 2))


def score(folder):
    def rows(log):
        return [json.loads(r) for r in (folder/log).read_text().splitlines() if r]

    events = rows('events.jsonl')
    truth = rows('truth.jsonl')
    spec = json.loads((folder/'scenario.json').read_text())
    proofs = rows('operator.jsonl') if (folder/'operator.jsonl').exists() else []
    require(len(proofs) == 1 and proofs[0].get('owner_verified') and proofs[0].get('checks', 0) > 0,
            'Missing independent keyboard owner verification.')
    find = lambda records, name: [row for row in records if row['event'] == name]
    require(truth and truth[-1]['event'] == 'summary' and len(find(truth, 'ready')) == 1
            and len(find(truth, 'summary')) == 1 and not find(truth, 'blocked'),
            'Incomplete receiver log.')
    ready = find(truth, 'ready')[0]
    final = truth[-1]
    require(final['key'] and final['stationary'] and final['web']['focused'] and final['web']['loaded'],
            'Changed keyboard, cursor or web focus.')
    permissions = find(events, 'permissions')
    require(len(permissions) == 1 and all(permissions[0].get(k) is True for k in ('accessibility', 'capture', 'post')),
            'Incomplete permission preflight.')
    require(spec['cloud'] is False and all(e['event'] not in ('model_request', 'provider', 'error',
            'proof', 'mic_signal_detected', 'review_required', 'synthesis_requested', 'scenario_failed',
            'takeover', 'capture_unavailable') for e in events), 'Unexpected session activity.')
    ends = find(events, 'scenario_end')
    require(len(ends) == 1 and ends[0]['active'] is False and ends[0]['cost'] == 0, 'Unsettled trial.')
    spoken = 'audio_intervals' in spec
    if spoken:
        starts = [e['uptime_ms'] for e in find(events, 'voice_status')
                  if e['status'].startswith('Listening to replay')]
        count = {'echo': 12, 'directions': 11}[spec['voice_case']]
        require(len(starts) == 1 and len(spec['audio_intervals']) == count, 'Incomplete replay.')
        expected = [123 + ARROWS.index(c['prompt']) for c in spec['audio_intervals']]
        origin = [starts[0] + c['end_ms'] for c in spec['audio_intervals']]
    else:
        accepts = find(events, 'accepted')
        commands = [e['text'] for e in spec['events'] if 'text' in e]
        require(not find(events, 'voice_start') and all(s['source'] == 'typed' for s in accepts)
                and [s['value'] for s in accepts] == commands, 'Missing or redirected typed command.')
        expected = [123 + ARROWS.index(s) for s in commands]
        origin = [s['uptime_ms'] for s in accepts]
    require(1 <= len(expected) <= 20, 'Missing or too many commands.')
    layout = ready.get('layout', '0')
    start = CELLS[layout]
    x, y = start%7, start//7
    seeds = {1, 5, 9, 21, 26, 31, 35, 38, 46}
    if layout != '0':
        seeds = set(random.Random(int(layout)).sample([i for i in range(49) if i != start], 9))
    path = []
    for key in expected:
        dx, dy = {123: (-1, 0), 124: (1, 0), 125: (0, 1), 126: (0, -1)}[key]
        x, y = (x+dx)%7, (y+dy)%7
        path.append(7*y+x)
        seeds.discard(path[-1])
    downs = find(truth, 'keydown')
    pairs = [(r['event'], r['code']) for r in truth if r['event'] in ('keydown', 'keyup')]
    dom = final['web']['rows']
    shots = find(truth, 'pixel')
    keys_ok = pairs == [(t, k) for k in expected for t in ('keydown', 'keyup')]
    dom_ok = len(dom) == len(expected) and all(r.get('trusted') is True for r in dom) and (
        [r['code'] for r in dom] == expected and [7*r['y']+r['x'] for r in dom] == path
        and final['web']['remaining'] == len(seeds))
    pixels_ok = [r['cell'] for r in shots] == [start] + path
    result = dict(expected=len(expected), keys=len(downs), changes=len(shots)-1, layout=layout,
                  key_pairs=keys_ok, trusted_dom=dom_ok, rendered_path=pixels_ok,
                  passed=keys_ok and dom_ok and pixels_ok, executable=(folder/'binary.sha256').read_text().strip())
    if result['passed']:
        dispatch = [d['uptime_s']*1000-z for d, z in zip(downs, origin)]
        render = [r['uptime_s']*1000-z for r, z in zip(shots[1:], origin)]
        require(all(math.isfinite(v) for v in origin + dispatch + render), 'Invalid timestamps.')
        require(all(a <= b for a, b in zip(dispatch, render)), 'Pixels preceded input.')
        if not spoken:
            require(min(dispatch) >= 0, 'A key preceded its typed command.')
        result.update(keydown=stats(dispatch), rendered=stats(render),
                      post_key=stats([b-a for a, b in zip(dispatch, render)]))
        if spoken and spec['voice_case'] == 'directions':
            # Cue 5 has no visible move in the published game. Keep it in all correctness checks.
            result.update(reference_keys=stats(dispatch[:4]+dispatch[5:]),
                          reference_rendered=stats(render[:4]+render[5:]))
    return result


def run(args):
    sys.path.insert(0, str(ROOT))
    from _trial import TEST_APP, test_bundle
    require(args.supervised, 'Select --supervised only on an idle, approved test desktop.')
    bundle = test_bundle(args.app or TEST_APP)
    fixture = args.fixture.resolve()
    require(fixture.name == 'Takeoff Notebook' and fixture.is_file(), 'Compile the dedicated WebTrail receiver.')
    test = bundle / 'Contents/MacOS/Takeoff'
    digest = hashlib.sha256(test.read_bytes()).hexdigest()
    require(args.sha256 == digest, 'Supply the expected test executable SHA-256.')
    for target in [fixture, bundle]:
        subprocess.run(['codesign', '--verify', '--strict', target], check=True)
    out = args.folder.resolve()
    out.mkdir(mode=0o700, parents=False, exist_ok=False)
    require(not args.replay or args.case == 'directions', 'Replay is only for directions.')
    case = echo(out) if args.case == 'echo' else stimulus(args.case, args.replay)
    spec = out/'stimulus.json'
    spec.write_text(json.dumps(case))
    env = dict(os.environ, TAKEOFF_TRAIL_SUPERVISED='1', TAKEOFF_TRAIL_LAYOUT=args.layout,
               TAKEOFF_TRAIL_TEST_APP=str(test.resolve()))
    with (out/'runner.log').open('w') as log:
        subprocess.run([sys.executable, '-B', ROOT/'run.py', spec, out, '--app', bundle,
                        '--fixture', fixture, '--operator', fixture], env=env, stdout=log, check=True)
    require((out/'binary.sha256').read_text().strip() == digest, 'Executable changed.')


if __name__ == '__main__':
    os.umask(0o077)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('folder', type=Path)
    parser.add_argument('--case', choices=[*TRIALS, 'directions', 'echo'])
    parser.add_argument('--layout', choices=list(CELLS), default='0')
    parser.add_argument('--replay', type=Path)
    parser.add_argument('--app', type=Path)
    parser.add_argument('--sha256')
    parser.add_argument('--fixture', type=Path)
    parser.add_argument('--supervised', action='store_true')
    args = parser.parse_args()
    if args.supervised:
        if not args.case or not args.fixture:
            parser.error('Select --case and --fixture for a supervised run.')
        run(args)
    elif args.case or args.fixture or args.replay or args.app or args.sha256:
        parser.error('Offline scoring accepts just the trial directory.')
    result = score(args.folder)
    print(json.dumps(result, indent=2))
    sys.exit(0 if result['passed'] else 1)
