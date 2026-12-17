"""Shared paths and preflight checks. Only check_editor launches a test app."""
import json
import os
import subprocess
import tempfile
from pathlib import Path
import plistlib

TEST_APP = Path(__file__).resolve().parents[1] / "build-tests" / "Takeoff.app"


def test_bundle(path):
    """Keep automation off the ordinary app, including when --app is explicit."""
    bundle = Path(path).resolve()
    contents = bundle / "Contents"
    msg = "Build the isolated test app with ./build.sh --testing build-tests"
    try:
        with (contents / "Info.plist").open("rb") as file:
            info = plistlib.load(file)
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        raise SystemExit(f"Cannot read the test bundle at {bundle}. {msg}") from error
    if info.get("CFBundleIdentifier") != "org.takeoff.desktop.tests":
        raise SystemExit(f"Scenario runs require org.takeoff.desktop.tests. {msg}")
    exe = contents / "MacOS" / "Takeoff"
    if info.get("CFBundleExecutable") != exe.name or not exe.is_file() or not os.access(exe, os.X_OK):
        raise SystemExit(f"Missing test executable at {exe}. {msg}")
    return bundle


def require_logs(folder, *names):
    """Explain missing logs before invoking scorers on an incomplete directory."""
    for name in names or ("events.jsonl", "truth.jsonl"):
        if not (folder / name).is_file():
            raise SystemExit(f"Missing {folder / name}. Supply a recorded trial directory. "
                             "Raw evidence is omitted from the repository. "
                             "See Benchmarks/README.md for fresh runs.")


def check_editor(app, operator, *, single_snapshot=False):
    """Fail before opening the receiver when the isolated app lacks access."""
    bundle = test_bundle(app)
    subprocess.run(['codesign', '--verify', '--strict', str(bundle)], check=True)
    subprocess.run([str(Path(operator).resolve())], check=True, timeout=6)
    # The test entry point checks permissions before looking up the impossible
    # receiver. The preflight cannot dispatch input, capture or request access.
    with tempfile.TemporaryDirectory() as temp:
        cue = Path(temp) / 'preflight.json'
        cue.write_text(json.dumps(dict(duration=200, cloud=False, events=[])))
        result = subprocess.run([str(bundle / 'Contents/MacOS/Takeoff'), '--scenario', str(cue),
                                 '--window', '4294967295', '--pid', '2147483647'],
                                check=True, stdout=subprocess.PIPE, timeout=10)
    rows = [json.loads(line) for line in result.stdout.splitlines()]
    access = [r for r in rows if r['event'] == 'permissions']
    if (len(access) != 1 or not all(access[0].get(k) is True for k in ('accessibility', 'capture', 'post'))
            or any(r['event'] == 'scenario_ready' for r in rows)
            or not any(r['event'] == 'scenario_failed' for r in rows)):
        raise SystemExit('Stopped. Check grants and use a separate testing bundle.')
    if single_snapshot and access[0].get('singleSnapshotReplay') != 1:
        raise SystemExit('This test build lacks the single-image replay limit. Rebuild it before sharing.')
