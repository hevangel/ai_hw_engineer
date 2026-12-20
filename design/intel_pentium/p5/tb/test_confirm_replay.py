"""Synthetic, media-independent tests for replay confirmation."""
import json
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import sys
import tempfile
import unittest

import confirm_replay


class ConfirmReplayTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.test_root = Path(__file__).resolve().parents[1] / "work" / "confirm_replay_tests"
        cls.test_root.mkdir(parents=True, exist_ok=True)

    def setUp(self):
        self.temp_context = tempfile.TemporaryDirectory(dir=self.test_root)
        self.root = Path(self.temp_context.name)
        self.archive = self.root / "archive"
        self.archive.mkdir()
        self._write_archive()
        self.bench = self.root / "fake_vtb_scalar"
        self.write_bench({})
        self.disk = self.root / "synthetic.raw"
        self.disk.write_bytes(b"synthetic disk fixture\n")
        self.output = self.root / "result"

    def tearDown(self):
        self.temp_context.cleanup()

    def _write_archive(self):
        # Row 0 and row 2 share a PC. Their distinct retirement indices must
        # remain distinct when the first failure is selected from the log.
        rows = [
            (0x100, 0x90, 0x101),
            (0x101, 0xeb, 0x100),
            (0x100, 0x01, 0x102),
            (0x102, 0x90, 0x103),
        ]
        with (self.archive / "disk.trace").open("w", encoding="ascii") as trace:
            trace.write("4 103 0f\n")
            for pc, opcode, next_pc in rows:
                values = [pc, opcode, next_pc, 0x18, pc, 0, 2, 0, 0, 0,
                          0, 0, 0, 0, 0, 0xffff, 0]
                trace.write(" ".join(f"{value:x}" for value in values) + "\n")
        (self.archive / "disk.mem").write_text("", encoding="ascii")
        (self.archive / "disk.hex").write_text("00\n", encoding="ascii")
        (self.archive / "vga.hex").write_text("00\n", encoding="ascii")

    def write_bench(self, actions):
        source = f'''#!{sys.executable}
import json
import sys
import time
from pathlib import Path

actions = {actions!r}
trace = Path("work/disk.trace").read_text(encoding="ascii").splitlines()
header = trace[0].split()
count, stop_pc, stop_opcode = int(header[0]), int(header[1], 16), int(header[2], 16)
action = actions.get(str(count), {{"kind": "pass"}})
if action["kind"] == "candidate":
    step = action.get("step", 2)
    pc, opcode, next_pc = (int(value, 16) for value in trace[step + 1].split()[:3])
    if action.get("wrong_pc"):
        pc += 1
    if action.get("wrong_opcode"):
        opcode ^= 1
    print(f"%Error: disk step {{step}} PC {{pc:08x}} opcode {{opcode:02x}} "
          f"next {{next_pc:08x}} retire=0 unsupported=1")
    raise SystemExit(action.get("exit", 1))
if action["kind"] == "error":
    print(action["line"])
    if "after" in action:
        print(action["after"])
    raise SystemExit(action.get("exit", 1))
if action["kind"] == "sleep":
    time.sleep(action.get("seconds", 2))
    raise SystemExit(0)
if action["kind"] == "pass":
    passed_count = action.get("count", count)
    passed_pc = action.get("pc", stop_pc)
    passed_opcode = action.get("opcode", stop_opcode)
    print(f"PASS disk: {{passed_count}} retirements, stopped at "
          f"{{passed_pc:x}} opcode {{passed_opcode:x}}")
    raise SystemExit(action.get("exit", 0))
raise SystemExit(2)
'''
        self.bench.write_text(source, encoding="utf-8")
        self.bench.chmod(self.bench.stat().st_mode | 0o111)

    def run_confirmation(self, actions=None, *, timeout=5):
        if actions is not None:
            self.write_bench(actions)
        return confirm_replay.confirm_replay(
            self.archive, self.bench, self.disk, self.output, 4, timeout)

    def candidate_actions(self, exact_action=None):
        actions = {"4": {"kind": "candidate", "step": 2}}
        if exact_action is not None:
            actions["2"] = exact_action
        return actions

    def test_confirms_step_by_index_even_when_pc_repeats(self):
        result = self.run_confirmation(self.candidate_actions())
        self.assertEqual(result["status"], "confirmed_stop")
        self.assertEqual(result["candidate_stop"], {
            "step": 2, "pc": "0x00000100", "opcode": "0x01"})
        self.assertTrue((self.output / "long" / "diagnosis.md").is_file())
        self.assertTrue((self.output / "long" / "verilator.log").is_file())
        self.assertTrue((self.output / "exact" / "verilator.log").is_file())
        exact_header = (self.output / "exact" / "work" / "disk.trace").read_text()
        self.assertEqual(exact_header.splitlines()[0], "2 100 1")
        self.assertEqual(json.loads((self.output / "result.json").read_text())["status"],
                         "confirmed_stop")

    def test_cli_emits_compact_json_result(self):
        self.write_bench(self.candidate_actions())
        stdout = StringIO()
        with redirect_stdout(stdout):
            exit_code = confirm_replay.main([
                "--archive", str(self.archive), "--bench", str(self.bench),
                "--disk", str(self.disk), "--output-dir", str(self.output),
                "--retirement-budget", "4",
            ])
        rendered = stdout.getvalue().strip()
        self.assertEqual(exit_code, 0)
        self.assertNotIn("\n", rendered)
        self.assertEqual(json.loads(rendered)["status"], "confirmed_stop")

    def test_clean_long_budget_completion_is_not_a_confirmed_stop(self):
        result = self.run_confirmation({"4": {"kind": "pass"}})
        self.assertEqual(result["status"], "budget_completed")
        self.assertNotIn("exact", result["runs"])

    def test_off_by_one_pass_count_is_rejected(self):
        result = self.run_confirmation(
            self.candidate_actions({"kind": "pass", "count": 3}))
        self.assertEqual(result["status"], "rejected")
        self.assertIn("exact expected PASS", result["reason"])
        self.assertFalse(result["runs"]["exact"]["pass_check"]["matches"])

    def test_mismatched_pass_stop_is_rejected(self):
        result = self.run_confirmation(
            self.candidate_actions({"kind": "pass", "pc": 0x101}))
        self.assertEqual(result["status"], "rejected")
        self.assertFalse(result["runs"]["exact"]["pass_check"]["matches"])

    def test_nonzero_exact_exit_is_rejected_even_with_pass_text(self):
        result = self.run_confirmation(
            self.candidate_actions({"kind": "pass", "exit": 1}))
        self.assertEqual(result["status"], "rejected")
        self.assertIn("strict bench checks failed", result["reason"])
        self.assertIn("PASS disk:", (self.output / "exact" / "verilator.log").read_text())

    def test_final_disk_assertion_failure_is_not_a_confirmation(self):
        result = self.run_confirmation(self.candidate_actions({
            "kind": "error", "line": "%Error: DOS allocation incomplete"}))
        self.assertEqual(result["status"], "rejected")
        self.assertIn("strict bench checks failed", result["reason"])
        exact_log = (self.output / "exact" / "verilator.log").read_text()
        self.assertIn("DOS allocation incomplete", exact_log)

    def test_malformed_failure_log_is_not_a_candidate(self):
        result = self.run_confirmation({"4": {
            "kind": "error", "line": "%Error: unsupported opcode"}})
        self.assertEqual(result["status"], "rejected")
        self.assertIn("lacks a retirement step, PC, or opcode", result["reason"])
        self.assertNotIn("exact", result["runs"])

    def test_first_memory_error_is_not_promoted_to_unsupported_candidate(self):
        line = ("%Error: disk step 1 write=0 dword=0 word=1 data 0000 expected "
                "0000 at 00000174 expected 00000175")
        later = ("%Error: disk step 2 PC 00000100 opcode 01 next 00000102 "
                 "retire=0 unsupported=1")
        result = self.run_confirmation({"4": {
            "kind": "error", "line": line, "after": later}})
        self.assertEqual(result["status"], "rejected")
        self.assertIn("lacks a retirement step, PC, or opcode", result["reason"])
        self.assertNotIn("exact", result["runs"])

    def test_reference_step_pc_or_opcode_mismatch_is_rejected(self):
        result = self.run_confirmation({"4": {
            "kind": "candidate", "step": 2, "wrong_opcode": True}})
        self.assertEqual(result["status"], "rejected")
        self.assertIn("does not match the reference row", result["reason"])
        self.assertNotIn("exact", result["runs"])

    def test_timeout_is_reported_and_log_is_preserved(self):
        result = self.run_confirmation({"4": {"kind": "sleep", "seconds": 1}},
                                       timeout=0.05)
        self.assertEqual(result["status"], "rejected")
        self.assertEqual(result["reason"], "long replay timed out")
        self.assertTrue((self.output / "long" / "verilator.log").is_file())

    def test_nonempty_output_directory_is_rejected_as_stale(self):
        self.output.mkdir()
        stale = self.output / "old.log"
        stale.write_text("stale\n", encoding="utf-8")
        result = self.run_confirmation(self.candidate_actions())
        self.assertEqual(result["status"], "error")
        self.assertIn("not fresh", result["error"])
        self.assertEqual(stale.read_text(encoding="utf-8"), "stale\n")


if __name__ == "__main__":
    unittest.main()
