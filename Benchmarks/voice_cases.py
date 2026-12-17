#!/usr/bin/env python3
"""Generate clock-paced replay cases. Run from Takeoff/ on macOS, then use Benchmarks/run.py."""
import argparse
import array
import hashlib
import json
import pathlib
import subprocess
import sys
import wave

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("directory", type=pathlib.Path)
parser.add_argument("--launch", type=pathlib.Path, help="Optional AAC launch recording to reproduce direction test")
parser.add_argument("--only-directions", action="store_true")
parser.add_argument("--only-guidance", action="store_true")
parser.add_argument("--only-articles", action="store_true")
parser.add_argument("--prove-guidance", action="store_true", help="Save a scoped Notebook and Takeoff frame mid-utterance")
parser.add_argument("--only-fusion", choices=["spoken", "typed", "spoken-continue", "typed-continue"],
                    help="Generate speech for the supervised screen question benchmark")
parser.add_argument("--only-overlap", choices=["query", "redirect", "during", "inflight", "single"],
                    help="Generate silent audio and cue times only for the motion receiver")
parser.add_argument("--only-interleaved", choices=["question", "revision"],
                    help="Generate one silent real-time question, draft revision and Stop case")
parser.add_argument("--transfer", action="store_true", help="Use the multilingual interleaved fixture")
args = parser.parse_args()
if args.transfer and not args.only_interleaved:
    parser.error("--transfer requires --only-interleaved")
folder = args.directory.resolve()
folder.mkdir(mode=0o700, parents=True, exist_ok=True)

def render(name, duration, phrases):
    """Place separately synthesized commands on an exact timeline. No system audio output."""
    samples = array.array('h', [0] * (16000 * duration))
    intervals = []
    for start, prompt in phrases:
        if callable(start):
            start = start(intervals[-1]['end_ms'])
        part = folder / f'{name}-{start}.aiff'
        subprocess.run(['/usr/bin/say', '-v', 'Samantha', '-r', '164', '-o', str(part), prompt], check=True)
        raw = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', str(part), '-ar', '16000', '-ac', '1', '-f', 's16le', '-'])
        voice = array.array('h')
        voice.frombytes(raw)
        if not voice or start * 16 + len(voice) > len(samples):
            raise ValueError(f'Empty or overlong voice fixture for {name}. Check local speech assets.')
        active = [i for i in range(0, len(voice), 160) if sum(v*v for v in voice[i:i+160]) >= 160*(32768*.01)**2]
        if not active:
            raise ValueError('Silent speech file')
        samples[start*16 : start*16 + len(voice)] = voice
        intervals.append(dict(prompt=prompt, first_ms=start+active[0]//16, end_ms=start+active[-1]//16+10))
    path = folder / f'{name}.wav'
    with wave.open(str(path), 'wb') as w:
        w.setparams((1, 2, 16000, len(samples), 'NONE', 'not compressed'))
        w.writeframes(samples.tobytes())
    print(name, intervals, flush=True)
    return path, intervals

def scenario(name, audio, intervals, duration, extra, pace=0, rapid=False):
    events = [dict(at=100, audio=str(audio)), *extra]
    spec = dict(voice_case=name, duration=duration, pace=pace, rapid=rapid, cloud=False,
                audio_sha256=hashlib.sha256(audio.read_bytes()).hexdigest(),
                audio_intervals=intervals, events=sorted(events, key=lambda e:e['at']))
    (folder / f'{name}.json').write_text(json.dumps(spec, indent=2))

def sample(t):
    return dict(at=t, control='sample')

if args.only_overlap:
    from overlap import prompts
    voices = subprocess.check_output(['/usr/bin/say', '-v', '?'], text=True).splitlines()
    if not any(line.startswith('Samantha ') for line in voices):
        parser.error("These tests require the Samantha system voice to be installed already.")
    if any(folder.iterdir()):
        parser.error("Use an empty output directory.")
    _, intervals = render('speech', 15 if args.only_overlap == 'query' else 9, prompts(args.only_overlap))
    (folder/'intervals.json').write_text(json.dumps(intervals))
    sys.exit(0)

if args.only_fusion:
    from fusion import prompts
    _, intervals = render('speech', 24, prompts(args.only_fusion.startswith('spoken'), args.only_fusion.endswith('-continue')))
    (folder/'intervals.json').write_text(json.dumps([
        dict(first_ms=i['first_ms'], end_ms=i['end_ms']) for i in intervals]))
    sys.exit(0)

if args.only_interleaved:
    from interleaved import ORIGINAL, TRANSFER, prompts, scenario_events
    name = args.only_interleaved
    fixture = TRANSFER if args.transfer else ORIGINAL
    scenario(name, *render(name, 12, prompts(name)), 13800, scenario_events(name, fixture))
    sys.exit(0)

if args.only_directions and not args.launch:
    parser.error("--only-directions requires --launch and a local copy of the reference video")

if args.launch:
    audio = folder / 'directions.wav'
    subprocess.run(['ffmpeg', '-v', 'error', '-ss', '164.30', '-t', '9.90', '-i', str(args.launch),
                    '-vn', '-af', 'apad=pad_dur=1', '-ac', '1', '-ar', '16000', '-y', str(audio)], check=True)
    # Extract timing from this input so a fresh checkout needs no private trial archive.
    analysis = pathlib.Path(__file__).with_name('reference_launch.py')
    observations = json.loads(subprocess.check_output([sys.executable, str(analysis), str(args.launch)]))
    intervals = [dict(prompt=r['word'], first_ms=round(r['start']*1000)-164300, end_ms=round(r['end']*1000)-164300,
                      reference_motion=r['motion'] is not None)
                 for r in observations['measurements']['speech_to_board']]
    scenario('directions', audio, intervals, 13000, [sample(6200), sample(11600)], 2, True)

if not args.only_directions and not args.only_articles:
    notes = [
        "my long reminder to set aside some time on Thursday morning to finish the review before the afternoon meeting",
        "the planning team will meet in the library next Monday after lunch to decide the agenda for April",
        "please move the design review into the main conference room because the small room is full all week",
        "we should invite the entire team to the office tomorrow morning for a short conversation about the new schedule",
        "ask the group to bring a copy of the agenda and a list of questions for the morning meeting",
        "the library opens early on Thursday so we can meet by the front door before breakfast and plan the event for next month"
    ]
    for i, note in enumerate(notes, 1):
        name = "guide" + str(i)
        audio, cue = render(name, 11, [(450, f'Show me Pin and then type {note}.')])
        extra = [sample(3200), sample(6200), sample(10900)]
        if args.prove_guidance:
            extra.append(dict(at=3300, control="proof"))
        scenario(name, audio, cue, 11700, extra, 1)
        if i == 1:
            # Exercise the race between a late ASR final and a newer typed edit.
            # Scorer checks the actual ordering. Use the same settings for both cases.
            scenario("supersede", audio, cue, 11700, [sample(3200), sample(6200),
                     dict(at=cue[0]["end_ms"] + 400, text="type Chosen."), sample(10900)], 1)
        if i == 4:
            # A literal note about invitations triggered review in build 4.
            scenario("guide4allow", audio, cue, 11700, [sample(3200), sample(6200),
                     dict(at=10300, control="approve"), sample(10900)], 1)
if not args.only_directions and not args.only_guidance and not args.only_articles:
    underway = dict(at=450, text="type " + "draft " * 46)
    scenario('steer', *render('steer', 8, [(700, 'Click Pin.'), (5300, 'Type green meadow.')]), 9400,
             [underway, sample(1200), sample(3100), dict(at=3650, text='press cmd+a'),
              dict(at=4300, text='type Edited.'), sample(5000), sample(8200)])
    scenario('stop', *render('stop', 7, [(650, "Don't stop."), (2900, 'Stop.'), (4800, 'Type stale.')]), 9200,
             [underway, sample(2400), sample(4400), sample(6700), sample(8800)])
    scenario('mute', *render('mute', 5, [(1800, 'Type blocked text.')]), 7200,
             [underway, sample(800), dict(at=1050, control='mute'), sample(1400), sample(3000),
              dict(at=3550, text='stop'), sample(5650)])
    scenario('prefix', *render('prefix', 9, [(450, 'Click Pin and then type my long reminder to set aside some time on Thursday morning to finish the review.')]),
             10700, [sample(2900), sample(5400), sample(9800)], 1)
    scenario('halt', *render('halt', 4, [(1100, 'Stop.'), (2350, 'Type stale.')]), 7900,
             [underway, sample(900), sample(2450), sample(7600)])
if not args.only_directions and not args.only_guidance:
    scenario('literal', *render('literal', 5, [(550, 'Type a bus stop sign.')]), 6200,
             [sample(1700), sample(4200)], 1)
    scenario('article', *render('article', 5, [(550, 'Type the bus stop sign.')]), 6200,
             [sample(1700), sample(4200)], 1)
