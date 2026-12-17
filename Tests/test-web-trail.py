"""Exercise the WebKit scorer on generated rows without starting either GUI process."""
from copy import deepcopy
import json
from pathlib import Path
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'Benchmarks'))
from web_trail import score

# Move left, then revisit the start without gaining a point.
spec = dict(cloud=False, events=[dict(text='left'), dict(text='right')])
events = [
    dict(event='permissions', accessibility=True, capture=True, post=True),
    dict(event='accepted', source='typed', value='left', uptime_ms=1500),
    dict(event='accepted', source='typed', value='right', uptime_ms=1600),
    dict(event='scenario_end', active=False, cost=0),
]
web = dict(focused=True, loaded=True, remaining=9, rows=[
    dict(code=123, x=2, y=2, trusted=True),
    dict(code=124, x=3, y=2, trusted=True),
])
truth = [
    dict(event='pixel', cell=17, uptime_s=1.0),
    dict(event='ready', layout='0'),
    dict(event='keydown', code=123, uptime_s=1.51),
    dict(event='keyup', code=123, uptime_s=1.52),
    dict(event='pixel', cell=16, uptime_s=1.53),
    dict(event='keydown', code=124, uptime_s=1.61),
    dict(event='keyup', code=124, uptime_s=1.62),
    dict(event='pixel', cell=17, uptime_s=1.64),
    dict(event='summary', web=web, key=True, stationary=True),
]
evidence = dict(events=events, truth=truth, operator=[dict(owner_verified=True, checks=10)])


def evaluate(records):
    with TemporaryDirectory() as root:
        folder = Path(root)
        (folder / 'scenario.json').write_text(json.dumps(spec))
        (folder / 'binary.sha256').write_text('0' * 64)
        for name, rows in records.items():
            (folder / (name + '.jsonl')).write_text('\n'.join(map(json.dumps, rows)))
        return score(folder)


result = evaluate(evidence)
assert result['passed'] and result['rendered']['median_ms'] == 35
invalid = [
    lambda r: r['operator'].clear(),
    lambda r: r['operator'][0].update(owner_verified=False),
    lambda r: r['events'][0].update(post=False),
    lambda r: r['events'][1].update(value='up'),
    lambda r: r['events'][-1].update(active=True),
    lambda r: r['events'].append(dict(event='model_request')),
    lambda r: r['truth'].insert(2, dict(event='blocked')),
    lambda r: r['truth'][2].update(code=124),
    lambda r: r['truth'][3].update(code=124),
    lambda r: r['truth'][4].update(cell=18),
    lambda r: r['truth'][4].update(uptime_s=1.49),
    lambda r: r['truth'].pop(4),
    lambda r: r['truth'][-1].update(stationary=False),
    lambda r: r['truth'][-1]['web'].update(focused=False),
    lambda r: r['truth'][-1]['web'].update(remaining=99),
    lambda r: r['truth'][-1]['web']['rows'][1].update(trusted=False),
    lambda r: r['truth'][-1]['web']['rows'][1].update(x=4),
]
for index, change in enumerate(invalid):
    rows = deepcopy(evidence)
    change(rows)
    try:
        assert not evaluate(rows)['passed'], f'Accepted invalid evidence {index}'
    except ValueError:
        pass
print(f'WebKit scorer accepted valid evidence and rejected {len(invalid)} altered cases.')
