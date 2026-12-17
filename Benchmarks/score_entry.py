#!/usr/bin/env python3
"""Compare character-by-character bar input with external draft progress."""
import argparse
import json
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('folder', type=Path)
folder = parser.parse_args().folder


def rows(name):
    return [json.loads(line) for line in (folder / name).read_text().splitlines()]


ops = rows('operator.jsonl')
truth = rows('truth.jsonl')
app = rows('events.jsonl')
fields = [e for e in ops if e['event'] == 'field']
requests = [e for e in app if e['event'] == 'accepted']
commands = [e for e in ops if e['event'] == 'submit']
instruction = "Keep the heading and number the bullets."
heading = "Packing for camp ☕\n"
wanted = heading + ("1. Carry a small torch\n2. Pack the blue blanket\n"
                    "3. Clean both water bottles\n4. Bring a map and a spare compass")
before = fields[0]['uptime_ms'] if fields else 0
submit = commands[0]['uptime_ms'] if commands else before
accepted = requests[-1]['uptime_ms'] if len(requests) > 1 else float('inf')
edits = [e for e in truth if e['event'] == 'text']
during = [e for e in edits if before <= e['uptime_s'] * 1000 < submit]
after = [e for e in edits if e['uptime_s'] * 1000 >= accepted]
stale = [e for e in app if e['event'] == 'text_chunk' and e['revision'] == 1 and e['uptime_ms'] >= accepted]
report = dict(
    binary_sha256=(folder / 'binary.sha256').read_text().strip(),
    prefixes_verified=len(fields),
    focused_samples=sum(e['focus'] for e in fields),
    entry_ms=round(submit-before, 3),
    edits_during_entry=len(during),
    change_after_acceptance_ms=round(after[0]['uptime_s']*1000-accepted, 3) if after else None,
    final_change_ms=round(after[-1]['uptime_s']*1000-accepted, 3) if after else None,
    stale_dispatches=len(stale),
    all_post_acceptance_edits_preserved_heading=bool(after) and all(e['text'].startswith(heading) for e in after),
    received_text=truth[-1].get('text'),
    matched=truth[-1].get('text') == wanted and truth[-1].get('send_count') == 0,
    accepted_while_active=len(requests)==2 and requests[-1]['steering'] and requests[-1]['value']==instruction,
    local=not any(e['event']=='model_request' or e.get('listening') for e in app),
    errors=[e['reason'] for e in app if e['event']=='error'])
report['passed'] = (all(report[k] for k in ('all_post_acceptance_edits_preserved_heading','matched',
                    'accepted_while_active','local')) and not stale and not report['errors']
                    and [r['n'] for r in fields] == list(range(1,len(instruction)+1))
                    and len(commands) == 1 and len(during) > 1
                    and any(r['event']=='revision_verified' for r in app))
print(json.dumps(report, indent=2, ensure_ascii=False))
