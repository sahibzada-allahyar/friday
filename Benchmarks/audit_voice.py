#!/usr/bin/env python3
"""Re-score recorded full-app speech trials, retaining failures and observer limitations."""
import argparse
import json
from pathlib import Path
from statistics import median

from score_voice import score, p95


def aggregate(paths):
    rows = {}
    for p in sorted(paths):
        try:
            rows[p.name] = score(p)
        except (FileNotFoundError, json.JSONDecodeError) as error:
            rows[p.name] = dict(test='incomplete', passed=False, why=str(error))
    groups = {
        'stop': ('stop_after_phrase_ms','recognition_after_phrase_ms','cancel_ms','last_edit_after_phrase_ms'),
        'steering': ('pin_after_phrase_ms','redirect_after_phrase_ms','final_edit_after_phrase_ms'),
    }
    summary = {}
    for group, fields in groups.items():
        names = ('halt','stop') if group=='stop' else ('steer',)
        relevant = {k:v for k,v in rows.items() if v['test'] in names}
        if not relevant:
            continue
        events = 'edits_during_stop_phrase' if group=='stop' else 'edits_during_redirection'
        stats = dict(overlap=sum(1 for r in relevant.values() if r.get(events,0)>0),trials=len(relevant),
                     failures=[k for k,v in relevant.items() if not v['passed']])
        for field in fields:
            values = [v[field] for v in relevant.values() if v.get(field) is not None]
            if values:
                stats[field] = dict(n=len(values),median=median(values),p95=p95(values))
        summary[group] = stats
    trials = [v for v in rows.values() if v['test']=='directions']
    if trials:
        stats = dict(attempts=len(trials), complete_sequences=sum(v.get('exact_order',False) for v in trials))
        for event in ('keydown','draw','capture'):
            key = 'median_matched_end_to_'+event+'_ms'
            medians = [t[key] for t in trials if t.get('exact_order') and t.get(key) is not None]
            if medians:
                stats[event] = dict(n=len(medians),median_of_run_medians_ms=median(medians),run_medians_ms=medians)
        summary['directions'] = stats
    return {'summary':summary, 'trials':rows}


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('runs',type=Path,nargs='+')
    args=parser.parse_args()
    print(json.dumps(aggregate(args.runs),indent=2,ensure_ascii=False))
