"""Measure effects against Stop handler entry, including time spent cancelling."""
from math import isfinite


def stop_began(event):
    logged, elapsed = event['uptime_ms'], event['cancel_ms']
    # Legacy traces have only the later log time and handler duration.
    # Their estimate can miss work during the logging overhead.
    estimate = logged - elapsed
    start = event.get('began_ms', estimate)
    if not (all(isfinite(t) for t in (logged, elapsed, start)) and elapsed >= 0 and
            start >= 0 and -0.001 <= estimate - start < 50):
        raise ValueError('Inconsistent Stop timing')
    return min(start, estimate)
