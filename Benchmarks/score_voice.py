#!/usr/bin/env python3
"""Score a clock-paced audio trial using Notebook's independent event and edit log."""
import argparse
import json
import math
import re
import subprocess
from pathlib import Path
from statistics import median

from stop_time import stop_began

def p95(values):
    return sorted(values)[math.ceil(len(values) * 0.95) - 1] if values else None

def pin_pixels(path, ready):
    # FixtureProof uses a two-pixel/pt image with 30 pt left margin.
    # Transform independently logged control bounds into its crop.
    pin = ready['targets']['pin']
    cx = round(2*(pin['cx']-max(0,ready['x']-30)))
    cy = round(2*pin['cy'])
    half_w, half_h = round(pin['width']), round(pin['height'])
    rw, rh = half_w+40, half_h+36
    crop = f'crop={rw*2}:{rh*2}:{cx-rw}:{cy-rh}'
    rgb = subprocess.check_output(['ffmpeg', '-v', 'error', '-i', str(path),
                                  '-vf', crop, '-frames:v', '1', '-pix_fmt', 'rgb24',
                                  '-f', 'rawvideo', '-'])
    # Require bright teal material extending past all four edges of the button.
    # White text and neutral outlines cannot qualify.
    edges = [0,0,0,0]
    for i in range(0,len(rgb),3):
        red, green, blue = rgb[i:i+3]
        if green >= 180 and blue >= 140 and green-red >= 55:
            y,x = divmod(i//3, rw*2)
            x,y = x-rw, y-rh
            for n, outside in enumerate((x < -half_w, x > half_w, y < -half_h, y > half_h)):
                if outside:
                    edges[n]+=1
    return dict(zip(('left','right','above','below'),edges))

def score(folder):
    read = lambda name: [json.loads(s) for s in (folder / name).read_text().splitlines() if s.strip()]
    events = read('events.jsonl')
    truth = read('truth.jsonl')
    spec = json.loads((folder / 'scenario.json').read_text())
    name = Path(next(e['audio'] for e in spec['events'] if 'audio' in e)).stem
    if any(e.get('text') == 'type Chosen.' for e in spec['events']):
        name = 'supersede'
    if any(e.get('control') == 'approve' for e in spec['events']):
        name = 'guide4allow'
    name = spec.get('voice_case', name)
    cues = spec['audio_intervals']
    statuses = [r for r in events if r['event'] == 'voice_status' and r['status'].startswith('Listening to replay')]
    if not statuses or not truth or truth[-1]['event'] != 'summary':
        return dict(test=name, passed=False, why='No active playback or no final fixture state')
    start = statuses[0]['uptime_ms']
    for t in truth:
        t['relative'] = t['uptime_s'] * 1000 - start
    buttons = [t for t in truth if t.get('event') == 'button']
    pins = [t for t in buttons if t.get('id') == 'pin']
    changes = [t['relative'] for t in truth if t['event'] == 'text']
    downs = [t for t in truth if 'key_code' in t and 'repeat' in t]
    accepts = [e for e in events if e['event'] == 'accepted']
    finals = [e['value'] for e in events if e['event'] == 'transcript' and e.get('final')]
    errors = [e.get('reason') for e in events if e['event'] in ('error', 'scenario_failed')]
    result = dict(test=name, binary_sha256=(folder / 'binary.sha256').read_text().strip(),
                  errors=errors, final_transcripts=finals, send_count=truth[-1]['send_count'])
    request = next((r['uptime_ms'] for r in events if r['event']=='voice_status'), None)
    if request:
        result['replay_prepare_ms'] = round(start-request)
    ends = [e for e in events if e['event'] == 'scenario_end']
    complete = len(ends) == 1 and ends[0].get('active') is False
    requests = sum(e['event'] == 'model_request' for e in events)
    result.update(completed=complete, model_requests=requests)
    general = result['send_count'] == 0 and not errors and complete
    if spec.get('cloud') is False:
        general = general and not requests and ends[0].get('cost') == 0
    if name in ('stop', 'halt', 'mute'):
        source = 'typed' if name == 'mute' else 'voice'
        stop = next((e for e in events if e['event'] == 'stopped' and e.get('source') == source), None)
        result.update(stopped=stop is not None)
        if stop:
            stopped_at = stop['uptime_ms'] - start
            began = stop_began(stop) - start
            # Count edits even when the corresponding CGEvent was posted earlier.
            after = [t['relative'] for t in truth if t['relative'] >= began and
                     (t['event'] in ('text', 'button', 'drop', 'scroll') or 'repeat' in t)]
            posts = [e for e in events if e['event'] == 'text_chunk' and e['uptime_ms'] - start >= began]
            end = truth[-1]['relative'] - stopped_at
            result.update(post_stop_effects=len(after), post_stop_chunks=len(posts), observation_after_stop_ms=round(end),
                          cancel_ms=round(stop['cancel_ms'], 3),
                          listening_after_stop=stop.get('listening'), edits=len(changes))
            settled = general and changes and not after and not posts and not stop.get('listening') and stop['cancel_ms'] <= 100
            if name == 'mute':
                muted = next((e for e in events if e['event'] == 'muted'), None)
                during = [c for c in changes if muted and c > muted['uptime_ms'] - start]
                result.update(edits_after_mute=len(during))
                good = settled and during and not any(e['event'] == 'transcript' for e in events)
            else:
                end_ms = cues[-2]['end_ms']
                latency = stopped_at - end_ms
                during = [c for c in changes if cues[-2]['first_ms'] <= c <= end_ms]
                transcript = next((e['uptime_ms'] for e in events if e['event']=='transcript' and
                                   e['value'].strip('. !?').casefold() == 'stop'), None)
                result.update(stop_after_phrase_ms=round(latency), edits_during_stop_phrase=len(during),
                              recognition_after_phrase_ms=round(transcript-start-end_ms) if transcript else None,
                              last_edit_after_phrase_ms=round(changes[-1]-end_ms) if changes else None,
                              seconds_observed_at_least_five=end >= 5000)
                good = settled and during and -450 <= latency <= 500 and end >= 5000
                if name == 'stop':
                    kept_going = any(e['event'] == 'continue' for e in events)
                    result.update(negation_explicitly_handled=kept_going)
                    good = good and kept_going
        else:
            good = False
    elif name in ('steer', 'prefix'):
        pin_ms = round(pins[0]['relative'] - cues[0]['end_ms']) if pins else None
        text = truth[-1]['text']
        result.update(pin_after_phrase_ms=pin_ms, pins=len(pins), final_text=text)
        if name == 'steer':
            during = [c for c in changes if cues[0]['first_ms'] <= c <= cues[0]['end_ms']]
            ordered = [e['source'] for e in accepts]
            expected_order = ['typed', 'voice', 'typed', 'typed', 'voice']
            redirect = next((e['uptime_ms']-start for e in accepts if e['source']=='voice'), None)
            stale = [t for t in truth if t['event']=='text' and redirect and t['relative'] > redirect
                     and t.get('text','').lower().startswith('draft')]
            result.update(edits_during_redirection=len(during), accepted_sources=ordered,
                          redirect_after_phrase_ms=round(redirect-cues[0]['end_ms']) if redirect else None,
                          final_edit_after_phrase_ms=round(changes[-1]-cues[1]['end_ms']) if changes else None,
                          stale_edits_after_redirection=len(stale))
            redirected = any(e.get('steering') and e.get('listening') and e['source']=='voice' for e in accepts)
            good = general and len(pins) == 1 and during and redirected and not stale and ordered == expected_order and text.casefold() == 'edited.green meadow'
        else:
            normalize = lambda s: re.sub(r'[^a-z0-9 ]', '', s.lower()).strip()
            correct = normalize(text) == normalize(cues[0]['prompt'].split('type ', 1)[1])
            result.update(body_matches_ignoring_case_and_punctuation=correct,
                          first_real_edit_after_phrase_ms=round(changes[0]-cues[0]['end_ms']) if changes else None,
                          final_edit_after_phrase_ms=round(changes[-1]-cues[0]['end_ms']) if changes else None)
            good = general and len(pins) == 1 and pin_ms < 0 and correct
    elif name in ('literal', 'article'):
        text = truth[-1]['text']
        interrupted = any(e['event'] == 'stopped' and e['source'] == 'voice' for e in events)
        result.update(spurious_voice_stop=interrupted, final_text=text)
        expected = cues[0]['prompt'].split(' ', 1)[1].strip(' .').lower()
        good = general and not interrupted and text.strip(' .').lower() == expected
    elif name == 'supersede':
        text = truth[-1]['text']
        edit = next((e['uptime_ms'] for e in accepts if e.get('value') == 'type Chosen.'), None)
        final = next((e['uptime_ms'] for e in events if e['event']=='transcript' and e['final']), None)
        stale = sum(1 for e in accepts if edit and e['source'] in ('partial','voice') and e['uptime_ms'] > edit)
        partial = any(e['event'] == 'transcript' and not e.get('final') and edit and e['uptime_ms'] < edit for e in events)
        lag = round(edit-start-cues[0]['end_ms']) if edit else None
        advance = round(final-edit) if edit and final else None
        ran = partial and lag is not None and lag > 0 and (advance is None or advance > 0)
        result.update(typed_after_phrase_ms=lag, final_after_typed_ms=advance,
                      late_speech_commands=stale, tested_race=ran, final_text=text)
        good = general and ran and not stale and text == 'Chosen.'
    elif name.startswith('guide'):
        marks = [e for e in events if e['event'] == 'applied' and e.get('op') == 'show' and e.get('marks') == 1]
        cue = cues[0]
        body = cue['prompt'].split('type ', 1)[1]
        normalize = lambda s: re.sub(r'[^a-z0-9 ]', '', s.lower()).strip()
        ended = cue['end_ms']
        exact = normalize(body) == normalize(truth[-1]['text'])
        mark_ms = round(marks[0]['uptime_ms'] - start - ended) if marks else None
        initial_ms = round(changes[0] - ended) if changes else None
        length = ended - cue['first_ms']
        result.update(review_required=any(e['event']=='review_required' for e in events),
                      phrase_duration_ms=length, applied_mark_after_phrase_ms=mark_ms,
                      first_real_edit_after_phrase_ms=initial_ms, mark_count=len(marks),
                      final_edit_after_phrase_ms=round(changes[-1]-ended) if changes else None,
                      final_text=truth[-1]['text'], body_matches_ignoring_case_and_punctuation=exact,
                      long_trial=length >= 6000)
        good = general and exact and not pins and len(marks)==1 and mark_ms < 0
        if any(e.get('control') == 'proof' for e in spec['events']):
            frames = [e for e in events if e['event']=='proof' and
                      (folder/f"desktop-{e['at']}.png").is_file()]
            proof_ms = round(frames[0]['uptime_ms'] - start - ended) if frames else None
            edges = pin_pixels(folder/f"desktop-{frames[0]['at']}.png",truth[0]) if frames else {}
            result.update(scoped_screenshot_after_phrase_ms=proof_ms, surrounding_pin_teal_pixels=edges)
            good = good and proof_ms is not None and mark_ms <= proof_ms < 0 and min(edges.values()) >= 120
    elif name == 'directions':
        arrows = {123: 'left', 124: 'right', 125: 'down', 126: 'up'}
        keys = [e for e in downs if e['key_code'] in arrows]
        observed = [arrows[e['key_code']] for e in keys]
        expected = [c['prompt'] for c in cues]
        values = []
        for i, c in enumerate(cues):
            upper = cues[i+1]['first_ms'] if i < len(cues)-1 else c['end_ms'] + 1000
            bucket = [e for e in keys if c['first_ms'] <= e['relative'] < upper]
            val = None
            if len(bucket) == 1 and arrows[bucket[0]['key_code']] == c['prompt']:
                val = round(bucket[0]['relative'] - c['end_ms'])
            values.append(val)
        # A reference no-op still needs a correctly timed key and draw.
        # Old scenarios without reference metadata report latency for all cues.
        def timed(deltas):
            return [v for c, v in zip(cues, deltas) if c.get('reference_motion', True) and v is not None]

        matched = timed(values)
        exact = observed == expected
        result.update(expected=expected, received=observed, exact_order=exact,
                      end_to_keydown_ms_by_cue=values, matched_reference_n=len(matched),
                      p95_matched_end_to_keydown_ms=p95(matched),
                      median_matched_end_to_keydown_ms=median(matched) if matched else None)
        good = (general and exact and len(keys) == len(downs) and not any(e['repeat'] for e in keys)
                and all(v is not None for v in values) and bool(matched) and median(matched) <= 238)
        draws = [t for t in truth if t.get('event') == 'arrow_draw']
        if not draws:
            result['draw_measurement'] = 'No draw callbacks recorded'
            good = False
        if draws:
            displayed = [arrows[e['key_code']] for e in draws]
            deltas = [round(r['relative']-c['end_ms']) for r, c in zip(draws, cues)] if displayed == expected else []
            visible = timed(deltas)
            # Require each callback to follow its key and precede the next key.
            aligned = displayed == observed and all(
                d['relative'] >= keys[i]['relative']
                and (i+1 == len(keys) or d['relative'] < keys[i+1]['relative'])
                for i, d in enumerate(draws))
            result.update(drawn=displayed, end_to_draw_ms_by_cue=deltas,
                          p95_matched_end_to_draw_ms=p95(visible),
                          median_matched_end_to_draw_ms=median(visible) if visible else None)
            good = good and aligned and displayed == expected and median(visible) <= 238
        if (folder / 'operator.jsonl').exists():
            pixels = [r for r in read('operator.jsonl') if r.get('event') == 'pixels' and r['word'] != 'none']
            observed = [r['word'] for r in pixels]
            offsets = [round(r['uptime_ms']-start-c['end_ms']) for r, c in zip(pixels,cues)] if observed == expected else []
            comparable = timed(offsets)
            result.update(captured=observed, end_to_capture_ms_by_cue=offsets,
                          p95_matched_end_to_capture_ms=p95(comparable),
                          median_matched_end_to_capture_ms=median(comparable) if comparable else None)
            good = good and observed == expected and median(comparable) <= 238
    else:
        raise ValueError('Unknown scenario')
    return {**result, 'passed': bool(good)}


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('run', type=Path)
    args = p.parse_args()
    print(json.dumps(score(args.run), indent=2, ensure_ascii=False))
