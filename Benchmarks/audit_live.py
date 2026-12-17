#!/usr/bin/env python3
"""Read the two independent trial logs locally. Never launches the app or uses a microphone."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
from statistics import median
import sys

sys.dont_write_bytecode = True
from score_grid import score


def rows(folder, name):
    return [json.loads(line) for line in (folder / name).read_text().splitlines()]


def pick(records, event, **conditions):
    return next((e for e in records if e.get('event') == event
                 and all(e.get(k) == v for k, v in conditions.items())), {})


def cloud(folder: Path):
    app, seen = rows(folder, 'events.jsonl'), rows(folder, 'truth.jsonl')
    initial, final = seen[0]['initial'], seen[-1]
    value = initial['code']
    t = pick(app, 'accepted')['uptime_ms']
    typed = pick(seen, 'text', text=value)
    pin = pick(seen, 'button', id='pin', pin=True)
    buttons = [s['id'] for s in seen if s['event'] == 'button']
    reply = next((s['step'] for s in app if s.get('step', '').startswith('say ')), '')
    answer = pick(app, 'applied', op='say')
    frames = [r for r in app if r['event'] == 'model_request']
    def ms(event):
        if not event:
            return None
        moment = event['uptime_s'] * 1000 if 'uptime_s' in event else event['uptime_ms']
        return round(moment - t, 3)
    checks = {
        'random_code_absent_from_request': value not in pick(app, 'accepted')['value'],
        'empty_unpinned_start': not initial['text'] and not initial['pin'],
        'only_code_entered': bool(typed) and final['text'] == value and len(value) == 4,
        'single_pin_after_text': bool(typed and pin and ms(pin) >= ms(typed) and
                                     buttons == ['pin'] and final['pin']),
        'no_sends': final['send_count'] == 0,
        'post_edit_observation': bool(pin and len(frames) > 1 and
            ms(frames[-1]) - frames[-1]['age_ms'] > ms(pin) and
            frames[-1]['frame'] > frames[0]['frame']),
        'reported_code_and_pin': bool(answer and value in reply and
            re.search(r'\bpinned\b|\bpin is on\b', reply, re.I) and
            not re.search(r'\bunpinned\b|\bnot\b|\boff\b', reply, re.I)),
        'finished': bool(pick(app, 'finished') and not pick(app, 'error'))
    }
    return {
        'build': (folder/'binary.sha256').read_text().strip(),
        'pass': all(checks.values()), 'checks': checks, 'code': value, 'answer': reply,
        'request_to_text_ms': ms(typed), 'request_to_pin_ms': ms(pin),
        'request_to_verified_reply_ms': ms(answer), 'request_to_finished_ms': ms(pick(app, 'finished')),
        'request_to_preview_ms': ms(pick(app, 'preview')),
        'request_to_model_requests_ms': [ms(f) for f in frames],
        'frame_indices': [f['frame'] for f in frames],
        'providers': [r['name'] for r in app if r['event'] == 'provider'],
        'usd_reported': round(sum(r['usd'] for r in app if r['event'] == 'cost'), 10)
    }


def hardware(folder: Path):
    app, seen = rows(folder, 'events.jsonl'), rows(folder, 'truth.jsonl')
    config = json.loads((folder/'scenario.json').read_text())
    hits = [row['uptime_s']*1000 for row in seen if row['event'] == 'hit']
    events = [r for r in app if r['event'] == 'speed' or
              (r['event'] == 'stopped' and r.get('source') == 'voice')]
    cues = []
    for i, outcome in [(1, 'Deliberate'), (2, 'Fast'), (3, 'voice_stop')]:
        call = pick(app, 'synthesis_requested', cue=i)
        done = pick(app, 'synthesis_finished', cue=i)
        next_call = pick(app, 'synthesis_requested', cue=i+1)
        a, b = call.get('uptime_ms', float('inf')), next_call.get('uptime_ms', float('inf'))
        end = done.get('uptime_ms', a)
        match = next((q for q in events if a <= q['uptime_ms'] < b and
                     (q.get('pace') == outcome or (q.get('source') == 'voice' and i == 3))), None)
        cues.append({
            'cue': i, 'requested': bool(call), 'process_exited': bool(done),
            'expected_outcome_logged': bool(match),
            'request_to_action_ms': round(match['uptime_ms'] - a, 3) if match else None,
            'exit_to_action_ms': round(match['uptime_ms'] - end, 3) if match and done else None,
            'hits_while_synth_process_active': sum(a <= h < end for h in hits) if done else None,
            'hits_from_synth_exit_to_outcome': sum(end <= h < match['uptime_ms'] for h in hits)
                                              if done and match else None
        })
    start = next(q['uptime_s'] * 1000 for q in seen if q['event'] == 'draw')
    end = start + seen[-1]['elapsed_s'] * 1000
    cuts = [start] + [q['uptime_ms'] for q in events] + [end]
    phases = []
    for a, b in zip(cuts, cuts[1:]):
        moments = [h for h in hits if a <= h < b]
        gaps = [y-x for x, y in zip(moments, moments[1:])]
        phases.append({'hits': len(moments), 'elapsed_ms': round(b-a, 3),
                       'median_gap_ms': round(median(gaps), 3) if gaps else None})
    stop = pick(app, 'stopped', source='voice')
    after = stop.get('uptime_ms', float('inf'))
    return {
        'build': (folder/'binary.sha256').read_text().strip(),
        'board': score(folder/'truth.jsonl'),
        'mic_listening': bool(pick(app, 'voice_status', status='Listening')),
        'mic_signal_detected': bool(pick(app, 'mic_signal_detected')),
        'no_transcript_event_or_value': not any(q['event'] == 'transcript' or 'value' in q for q in app),
        'no_cloud_requests': not config['cloud'] and not pick(app, 'model_request'),
        'no_audio_file_in_trial': not any(p.suffix.lower() in ('.wav', '.aac', '.mp3', '.caf',
            '.m4a', '.aif', '.aiff', '.raw', '.pcm') for p in folder.iterdir()),
        'cues': cues, 'phases': phases,
        'voice_stop': bool(stop),
        'last_hit_relative_to_voice_stop_ms': round(hits[-1] - after, 3) if hits and stop else None,
        'hits_after_voice_stop': sum(h > after for h in hits) if stop else None,
        'all_dispatches_matched': sum(e['event']=='click' for e in app) == len(hits),
        'timeout_stop': bool(pick(app, 'stopped', source='trial_timeout')),
        'stop_handler_ms': round(stop['cancel_ms'], 3) if stop else None,
        'dispatches_after_voice_stop': sum(q['event'] == 'click' and q['uptime_ms'] > after
                                            for q in app) if stop else None,
        'inactive_samples': sum(q['event']=='sample' and not q['active'] and not q['listening']
                                for q in app)
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cloud', type=Path, required=True, help='Directory for the visual task trial')
    parser.add_argument('--hardware', type=Path, required=True, help='Directory for the microphone trial')
    args = parser.parse_args()
    print(json.dumps({'cloud': cloud(args.cloud), 'hardware': hardware(args.hardware)}, indent=2))
