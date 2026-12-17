"""No app, permission, network or real log required. Run with python3 Tests/test-audit-tools.py."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

TOOLS = Path(__file__).resolve().parents[1] / "Tools"
TIMELINE = "test-log.py"
REPORT = "audit-report.py"


class AuditTools(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        folder = self.home / "Library/Logs/FRIDAY/Tests"
        folder.mkdir(parents=True, mode=0o700)
        self.log = folder / "run.jsonl"
        self.debug = folder.parent / "debug.jsonl"
        self.rows = []
        self.add("session_started", build="Fixture", pid=7117)

    def add(self, event, **fields):
        n = len(self.rows) + 1
        self.rows.append(dict(seq=n, ms=n, time=f"2026-01-01T00:00:00.{n:03d}Z", event=event, **fields))

    def save(self, tail=b""):
        self.log.write_bytes(b"".join(json.dumps(r).encode() + b"\n" for r in self.rows) + tail)

    def run_tool(self, name, *args, fail=False, latest=False):
        cmd = [sys.executable, "-B", TOOLS / name]
        if not latest:
            cmd.append(self.log)
        result = subprocess.run([*cmd, *args], env={"HOME": str(self.home), "LANG": "en_US.UTF-8"},
                                cwd=self.home, capture_output=True, text=True, timeout=8)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(result.returncode, 2 if fail else 0, result.stderr)
        if fail:
            self.assertFalse(result.stdout)
            self.assertNotIn("HIDDEN", result.stderr)
            return result.stderr
        if name == TIMELINE:
            return result.stdout
        out = Path(result.stdout.strip())
        self.assertEqual(out.parent, self.log.parent)
        self.assertEqual(out.stat().st_mode & 0o777, 0o600)
        self.assertEqual(out.name.endswith(".private.md"), "--text" in args)
        return out.read_text()

    def test_default_and_explicit_text(self):
        self.add("transcript", text="FRAGMENT", final=False)
        self.add("transcript", text="HIDDENVOICE", final=True)
        self.add("input", text="HIDDENTYPE", input_id=1)
        self.add("accepted", command=1, text="HIDDENTYPE", input_id=1, front_app="org.example.fixture")
        self.add("action", command=1, op="open", requested_app="HIDDENAPP")
        self.add("reply", command=1, text="HIDDENREPLY")
        self.add("test_note", command=1, text="HIDDENNOTE")
        self.add("error", command=1, code=15, reason="HIDDENREASON | <test>")
        self.add("accepted", command=2, text="HIDDENONLY")
        self.add("model_request", command=2, images=2, prompt="OUTOFSCOPE", future="OUTOFSCOPE", text="OUTOFSCOPE")
        self.add("session_ended")
        self.save()
        for tool in (TIMELINE, REPORT):
            metadata = self.run_tool(tool)
            self.assertNotIn("HIDDEN", metadata)
            self.assertIn("org.example.fixture", metadata)
            private = self.run_tool(tool, "--text")
            for key in ("VOICE", "TYPE", "APP", "REPLY", "NOTE", "REASON", "ONLY"):
                self.assertIn("HIDDEN" + key, private)
            self.assertNotIn("FRAGMENT", metadata + private)
            self.assertNotIn("OUTOFSCOPE", metadata + private)
            if tool == TIMELINE:
                self.assertEqual(private.count("HIDDENTYPE"), 1)
            else:
                self.assertIn("&#124; &lt;test&gt;", private)

    def test_cutoff_and_invalid_boundary(self):
        self.add("accepted", command=1, text="FIRST")
        self.add("test_note", command=1, text="HIDDEN")
        self.save(b"INVALID HIDDEN\n")
        for tool in (TIMELINE, REPORT):
            for n in ("0", "-1"):
                self.run_tool(tool, "--text", "--through", n, fail=True)
            snap = self.run_tool(tool, "--text", "--through", "2")
            self.assertIn("FIRST", snap)
            self.assertNotIn("HIDDEN", snap)
            self.run_tool(tool, "--text", fail=True)

    def test_partial_optional_and_completed(self):
        self.add("environment")
        self.add("click", x=4.5)
        self.add("click_observed")
        self.add("model_request")
        self.save(b'{"text":"HIDDEN\xf0')
        for tool in (TIMELINE, REPORT):
            self.assertIn("click_observed", self.run_tool(tool, "--text"))
        self.add("session_ended")
        self.add("test_note", text="HIDDEN")
        self.save()
        for tool in (TIMELINE, REPORT):
            self.assertNotIn("HIDDEN", self.run_tool(tool, "--text"))

    def test_steering_timing(self):
        self.add("steer_timing", phase="model", turn=2, duration_ms=124.567, text="HIDDEN")
        self.add("steer_timing", phase="settled_view", turn=3)
        self.save()
        output = self.run_tool(TIMELINE)
        self.assertIn("model after 2 keys, 124.6 ms", output)
        self.assertIn("settled_view", output)
        self.assertNotIn("HIDDEN", output)

    def test_bad_session_and_sequence(self):
        for changes in ({"event": "input"}, {"seq": 2}, {"ms": None}, {"time": "HIDDEN"}):
            row = dict(self.rows[0], **changes)
            self.log.write_text(json.dumps(row) + "\n")
            for tool in (TIMELINE, REPORT):
                self.run_tool(tool, fail=True)
        self.assertFalse(list(self.log.parent.glob("*.md")))

    def test_debug_opt_in_only(self):
        self.add("model_request")
        self.add("cost")
        self.save()
        row = dict(event="cost", time=self.rows[1]["time"], pid=7117, usd=0.002, text="HIDDEN")
        self.debug.write_text("bad\n" + "".join(json.dumps(x) + "\n" for x in
                              [dict(row, pid=9), dict(row, time="2099"), row]))
        self.assertIn("No amounts", self.run_tool(REPORT))
        result = self.run_tool(REPORT, "--include-debug", "--text")
        self.assertIn("$0.00200000", result)
        self.assertNotIn("HIDDEN", result)
        self.rows[-1]["usd"] = 0.003
        self.save()
        self.assertIn("$0.00300000", self.run_tool(REPORT, "--include-debug"))
        self.log = self.home / "other.jsonl"
        self.save()
        self.run_tool(REPORT, "--include-debug", fail=True)

    def test_symlinks_and_shared_destinations(self):
        self.add("model_request")
        self.add("cost")
        self.save()
        self.debug.symlink_to(self.log)
        self.assertIn("No amounts", self.run_tool(REPORT, "--include-debug"))
        real = self.log
        self.log = real.with_name("z-link.jsonl")
        self.log.symlink_to(real)
        for tool in (TIMELINE, REPORT):
            self.run_tool(tool, fail=True)
        self.assertTrue(self.run_tool(TIMELINE, latest=True).startswith(real.name))
        self.log = real
        self.log.parent.chmod(0o777)
        self.run_tool(REPORT, "--text", fail=True)


if __name__ == "__main__":
    unittest.main()
