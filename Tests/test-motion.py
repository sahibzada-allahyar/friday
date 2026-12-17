#!/usr/bin/env python3
"""Validate generated scenarios and reject misleading motion traces. Offline only."""
import math
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from unittest.mock import patch
import sys
from pathlib import Path
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Benchmarks'))
from motion_question import CASES, QUESTION, TEXT, read_proof, spec, variant, verify_motion


class MotionTests(unittest.TestCase):
    def test_scope(self):
        source = (Path(__file__).resolve().parents[1] / 'Benchmarks' / 'MotionNotebook.swift').read_text()
        self.assertIn(TEXT, source)
        for case in CASES:
            with self.subTest(case=case):
                plan = spec(case)
                self.assertIn(variant(case), ('right', 'left', 'still', 'document'))
                self.assertEqual(plan['cloud'], case != 'private')
                self.assertEqual(plan['shareSequence'], case not in ('private', 'nosequence'))
                events = plan['events']
                times = [e['at'] for e in events]
                self.assertEqual(times, sorted(times))
                self.assertLess(times[-1], plan['duration'])
                self.assertEqual(events[0]['text'], 'Type ' + TEXT)
                self.assertEqual(sum(e.get('text', '').endswith(QUESTION) for e in events), 1)
                for event in events:
                    self.assertIn(set(event), ({'at', 'text'}, {'at', 'control'}))
                    self.assertIn(event.get('control'), ('sample', 'proof', 'stop', None))
        with self.assertRaises(ValueError):
            spec('unexpected')

    def test_proof_order(self):
        # Crossing a digit boundary must not swap OCR evidence between
        # the pending, answered and stopped states of a long-running job.
        with TemporaryDirectory() as d:
            folder = Path(d)
            def schedule(times):
                return dict(events=[dict(at=t, control='proof') for t in times])
            def reader(command, **kwargs):
                output = [Path(name).stem.split('-')[1] for name in command[1:]]
                return SimpleNamespace(stdout='\n'.join('[null, "' + s + '"]' for s in output))
            times = [920, 2140, 10400]
            for t in times:
                (folder / f"desktop-{t}.png").touch()
            with patch('motion_question.subprocess.run', side_effect=reader) as backend:
                actual = read_proof(folder / 'Proof', folder, schedule(times))
                self.assertEqual(actual, ['920', '2140', '10400'])
                for invalid in (times[::-1], [920, 2140, 2140, 10400], times[:2], times + [11500]):
                    with self.assertRaises(ValueError):
                        read_proof(folder / 'Proof', folder, schedule(invalid))
                self.assertEqual(backend.call_count, 1)

    def test_motion(self):
        for start in (0, 2.213, 4.71):
            for width in (704, 820):
                for direction in (-1, 0, 1):
                    trajectory = [start + direction * math.tau * i / 90 for i in range(91)]
                    rows = [dict(x=(width - 48) / 2 + 112 * math.cos(a), y=154 + 112 * math.sin(a))
                            for a in trajectory]
                    self.assertEqual(verify_motion(rows, direction, width), direction * 360)
                    for other in {-1, 0, 1} - {direction}:
                        with self.assertRaises(ValueError):
                            verify_motion(rows, other, width)
                    with self.assertRaises(ValueError):
                        verify_motion(rows[::3], direction, width)
                    if direction:
                        for bad in (rows[:60], rows[:36] + rows[24:40] + rows[36:], rows * 2):
                            with self.assertRaises(ValueError):
                                verify_motion(bad, direction, width)


if __name__ == '__main__':
    unittest.main()
