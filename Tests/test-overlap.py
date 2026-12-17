#!/usr/bin/env python3
"""Offline schedules and receiver evidence. No UI, playback or provider calls."""
import math
import sys
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Benchmarks"))
from overlap import MODES, prompts, spec, verify


def bundle(case):
    cues = []
    for start, line in prompts(case):
        t = start(cues[-1]['end_ms']) if callable(start) else start
        ms = 4100 if case == 'query' and not cues else 500 if line == 'Stop.' else 1000
        cues.append(dict(prompt=line, first_ms=t, end_ms=t + ms))
    with TemporaryDirectory() as d:
        audio = Path(d) / 'speech.wav'
        audio.write_bytes(b'local timing fixture')
        cfg = spec(case, audio, cues)
    events = cfg['events']
    app = []
    receiver = []
    labels = []

    def emit(t, name, **kw):
        app.append(dict(event=name, ms=t, uptime_ms=t+1000, revision=1, **kw))

    def rec(t, name, **kw):
        receiver.append(dict(event=name, uptime_s=(t+1000)/1000, **kw))
    stop = dict(inflight=4770, during=2815, query=11900, redirect=2960, single=5310)[case]
    sent = dict(inflight=4490, query=9130, single=2480).get(case)
    emit(-90, 'permissions', post=True, capture=True, accessibility=True)
    emit(0, 'scenario_ready', width=820, height=620, front=True)
    emit(100, 'voice_start', rapid=False)
    emit(142, 'voice_status', status='Listening to replay', rapid=False)
    for cue in cues:
        emit(cue['end_ms']+290, 'transcript', final=True, value=cue['prompt'])
    draft = next(e['text'] for e in events if 'text' in e)
    emit(650, 'accepted', source='typed', value=draft, steering=False, listening=True)
    emit(710, 'action', op='type')
    report = 2800 if case in ('single', 'inflight') else next(e['at'] for e in events if e.get('text') == '/status')
    emit(report, 'local_question', status=True)
    for e in events:
        t = e['at']
        if e.get('control') == 'proof':
            emit(t+70, 'proof', at=t)
            if sent and sent+800 < t+70 < stop:
                labels.append('observed 1s at 2 3s above' if case == 'single' else 'observed 3s at 7 3s counterclockwise')
            else:
                labels.append('typing' if report < t < stop else '')
        if e.get('control') == 'sample':
            emit(t, 'sample', active=t > 650 and t < stop, listening=t < stop, frame=1, question=False)
    if sent:
        emit(sent, 'model_request', images=1 if case == 'single' else 4, question=True, bytes=34224)
        if case != 'inflight':
            emit(sent+810, 'cost', usd=0)
    for i in range(4):
        t = (6065 if case == 'query' else 1410) + round((1000 if case == 'single' else 3000) * i/3)
        if t < stop-88:
            emit(t, 'timed_view', index=i+1)
    if case != 'redirect':
        emit(stop+10, 'stopped', source='voice', listening=False, began_ms=stop+1000, cancel_ms=10)
    direction = 1 if MODES[case] == 'right' else -1
    rec(-180, 'ready', direction=direction, width=820, height=620)
    for i, t in enumerate(range(0, cfg['duration']+700, 33)):
        angle = t/3000*math.tau * direction
        rec(t, 'draw', x=386+112*math.cos(angle), y=154+112*math.sin(angle))
    n = 0
    for t in range(785, stop-50, 90):
        n += 1
        emit(t, 'text_chunk', utf16=2)
        rec(t+8, 'edit', edits=n, length=n*2)
    if case == 'redirect':
        emit(stop, 'accepted', listening=True, source='voice', value='Type End of section.', steering=True)
        emit(stop+45, 'action', op='type')
        for i in range(8):
            t = stop+80+i*90
            n += 1
            emit(t, 'text_chunk', utf16=2)
            rec(t+8, 'edit', edits=n, length=n*2)
        emit(stop+810, 'edit_verified')
        emit(stop+1100, 'finished')
        for e in app:
            if e['ms'] >= stop:
                e['revision'] = 2
    rec(cfg['duration']+1000, 'summary', complete=False, edits=n, length=n*2, redirect=case == 'redirect', prefix=case != 'redirect')
    emit(cfg['duration'], 'scenario_end', active=False, frames=5, cost=0)
    app.sort(key=lambda e: e['uptime_ms'])
    receiver.sort(key=lambda e: e['uptime_s'])
    for i, e in enumerate(receiver):
        e['index'] = i
    return cfg, app, receiver, labels


class TestOverlap(unittest.TestCase):
    def test_correct(self):
        for case in MODES:
            with self.subTest(case=case):
                outcome = verify(case, *bundle(case))
                self.assertGreater(outcome['edits_in_speech'], 0)
                self.assertEqual(outcome.get('images'), dict(query=4, inflight=4, single=1).get(case))

    def test_adversarial(self):
        for case in MODES:
            for fault in ['voice', 'status', 'receiver', 'sample', 'action', 'proof', 'cutoff', 'scope', 'duplicate']:
                with self.subTest(case=case, fault=fault):
                    cfg, events, receiver, labels = bundle(case)

                    def first(kind):
                        return next(x for x in events if x['event'] == kind)

                    if fault == 'voice':
                        first('voice_start')['rapid'] = True
                    elif fault == 'status':
                        first('local_question')['status'] = False
                    elif fault == 'receiver':
                        receiver[-1]['length'] += 1
                    elif fault == 'sample':
                        first('sample')['frame'] = 0
                    elif fault == 'action':
                        first('action')['op'] = 'key'
                    elif fault == 'proof':
                        labels[-1] = 'watching view 3 of 4'
                    elif fault == 'cutoff':
                        if case == 'redirect':
                            receiver[-1]['redirect'] = False
                        else:
                            first('stopped')['source'] = 'typed'
                    elif fault == 'scope':
                        if case in ('during', 'redirect'):
                            events[-1]['event'] = 'model_request'
                        else:
                            first('model_request')['images'] = 2
                    elif fault == 'duplicate':
                        first('timed_view')['index'] = 2
                    with self.assertRaises(ValueError):
                        verify(case, cfg, events, receiver, labels)

    def test_ambiguous_proof(self):
        cfg, events, receiver, labels = bundle('single')
        stop = next(x for x in events if x['event'] == 'stopped')
        marked = next(x for x in events if x['event'] == 'proof' and x['at'] == 4840)
        # The screenshot was requested before Stop but finished afterward.
        marked['uptime_ms'] = stop['began_ms'] + 1
        marked['ms'] = marked['uptime_ms'] - 1000
        events.sort(key=lambda x: x['uptime_ms'])
        with self.assertRaisesRegex(ValueError, 'Answer proof spans Stop'):
            verify('single', cfg, events, receiver, labels)

    def test_wrong_spoken_question(self):
        cfg, events, receiver, labels = bundle('query')
        final = next(x for x in events if x['event'] == 'transcript')
        final['value'] = 'Watch for thirty seconds.'
        with self.assertRaisesRegex(ValueError, 'Spoken question changed'):
            verify('query', cfg, events, receiver, labels)

    def test_late_effect(self):
        cfg, events, receiver, labels = bundle('during')
        stop = next(x for x in events if x['event'] == 'stopped')
        edit = next(x for x in reversed(receiver) if x['event'] == 'edit')
        receiver.remove(edit)
        edit['uptime_s'] = (stop['began_ms']+1)/1000
        receiver.append(edit)
        receiver.sort(key=lambda x: x['uptime_s'])
        for i, x in enumerate(receiver):
            x['index'] = i
        with self.assertRaisesRegex(ValueError, 'Receiver changed after Stop'):
            verify('during', cfg, events, receiver, labels)


if __name__ == '__main__':
    unittest.main()
