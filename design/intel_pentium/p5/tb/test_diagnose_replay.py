"""Synthetic, media-independent tests for the bounded replay diagnostic."""
import json
from pathlib import Path
import tempfile
import unittest

import diagnose_replay as diagnostic


REGISTER_NAMES = diagnostic.REGISTER_NAMES


def packed_registers(values):
    low = 0
    high = 0
    for index, name in enumerate(REGISTER_NAMES):
        value = values.get(name, 0)
        low |= (value & 0xffff) << (16 * index)
        high |= ((value >> 16) & 0xffff) << (16 * index)
    return low, high


def make_row(pc, opcode, next_pc, *, cs=0x18, ip=None, regs=None,
             flags=0x60000213, event=0, port=0, io_value=0,
             ds=0x20, es=0x28, ss=0x30, accesses=0, mask=0, io_size=0):
    regs = regs or {}
    low, high = packed_registers(regs)
    if ip is None:
        ip = next_pc & 0xffff
    return [pc, opcode, next_pc, cs, ip, low, flags, event, port, io_value,
            ds, es, ss, accesses, high, mask, io_size]


def fixture_rows():
    initial = {"eax": 0x00010010}
    changed = {"eax": 0x00010011}
    row0 = make_row(0xfffffff0, 0x90, 0x100, regs=initial, ip=0x100,
                    accesses=0, mask=0xffff)
    # OR AL,1 changes AX and clears CF; AF is deliberately undefined.
    row1 = make_row(0x100, 0x0c, 0x102, regs=changed, ip=0x102,
                    flags=0x60000212, accesses=2, mask=0xffef)
    # A short backward branch creates a repeated physical instruction address.
    row2 = make_row(0x102, 0xeb, 0x100, regs=changed, ip=0x100,
                    flags=0x60000212, accesses=2, mask=0)
    # The RET is two retired rows after the OR and reads its return IP.
    row3 = make_row(0x100, 0xc3, 0x1bed, regs=changed, ip=0x1bed,
                    flags=0x60000212, accesses=3, mask=0)
    return [row0, row1, row2, row3]


class ReplayDiagnosticTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.archive = self.root / "archive"
        self.archive.mkdir()
        self.rows = fixture_rows()
        self.write_archive()

    def tearDown(self):
        self.temp.cleanup()

    def write_archive(self, *, rows=None, transactions=None, header=None):
        rows = self.rows if rows is None else rows
        transactions = ([(1, 0, 0x15000, 2, 0x1234),
                         (1, 1, 0x15002, 1, 0x34),
                         (3, 0, 0x17406, 2, 0x1bed)]
                        if transactions is None else transactions)
        header = (f"{len(rows)} 1bed f4\n" if header is None else header)
        with (self.archive / "disk.trace").open("w", encoding="ascii") as stream:
            stream.write(header)
            for row in rows:
                stream.write(" ".join(f"{value:x}" for value in row) + "\n")
        with (self.archive / "disk.mem").open("w", encoding="ascii") as stream:
            for transaction in transactions:
                stream.write(" ".join(f"{value:x}" for value in transaction) + "\n")

    def write_log(self, content):
        path = self.root / "verilator.log"
        path.write_text(content, encoding="utf-8")
        return path

    def test_first_error_step_report_and_memory_order(self):
        log = self.write_log(
            "ordinary step 99 PC 00000100 opcode 90 next 00000101\n"
            "%Error: disk step 1 PC 00000100 opcode 0c next 00000102 "
            "CS:IP 0018:0102 GPR 00000000000000000000000000000011 "
            "FLAGS 0212\n")
        output = self.root / "report.md"
        selected = diagnostic.diagnose(
            self.archive, log_path=log, before=0, after=2, output=output)
        report = output.read_text(encoding="utf-8")
        self.assertEqual(selected, 1)
        self.assertIn("Expected physical PC/opcode: `0x00000100` / `0c`", report)
        self.assertIn("`0x00000100` | `0x00000100`", report)
        self.assertIn("Post EFLAGS | `0x0212` | `0x0212`", report)
        self.assertIn("Expected CS:IP: `0018:0100` -> `0018:0102`", report)
        self.assertIn("EAX `0x00010010` -> `0x00010011`", report)
        self.assertIn("CF 1->0", report)
        self.assertNotIn("AF 1->0", report)
        self.assertIn("Defined EFLAGS mask: `0xffef`", report)
        self.assertIn("0: READ 2 byte(s) at `0x00015000` value `0x1234`", report)
        self.assertIn("1: WRITE 1 byte(s) at `0x00015002` value `0x34`", report)
        self.assertIn("Expected ordered memory transactions", report)
        self.assertIn("### Retirement 3", report)
        self.assertIn("Expected physical PC/opcode: `0x00000100` / `c3`", report)
        self.assertIn("0x00017406", report)
        self.assertIn("0x1bed", report)
        self.assertIn("Observed RTL post-state", report)

    def test_status_signals_distinguish_a_stop_with_matching_pcs(self):
        for suffix, retire, unsupported in (
                ("", "unknown", "unknown"),
                (" retire=0 unsupported=1", "0", "1"),
                (" retire=1 unsupported=0", "1", "0")):
            log = self.write_log("%Fatal: disk step 1 PC 100 opcode 0c next 102" + suffix)
            output = self.root / "status.md"
            diagnostic.diagnose(self.archive, log_path=log, output=output)
            report = output.read_text()
            self.assertIn(f"| Retire | `1` | `{retire}` |", report)
            self.assertIn(f"| Unsupported | `0` | `{unsupported}` |", report)

    def test_extra_data_log_distinguishes_instruction_pc_from_bus_address(self):
        for line in ("%Fatal: extra data request at 00000102",
                     "%Fatal: disk step 2 extra data request at 00015002 PC 00000102"):
            self.assertEqual(diagnostic.parse_failure_log(self.write_log(line)).pc, 0x102)

    def test_memory_failure_line_supplies_observed_values_and_step(self):
        log = self.write_log(
            "%Error: disk step 1 write=1 dword=0 word=0 data 35 expected 34 "
            "at 15002 expected 15002\n")
        output = self.root / "memory-report.md"
        selected = diagnostic.diagnose(
            self.archive, log_path=log, before=0, after=0, output=output)
        report = output.read_text(encoding="utf-8")
        self.assertEqual(selected, 1)
        self.assertIn("Observed RTL memory request", report)
        self.assertIn("RTL write data: `0x35`", report)
        self.assertIn("Reference address/value printed by bench", report)
        self.assertIn("`0x00015002` / `0x34`", report)
        self.assertIn("Physical PC | `0x00000100` | `unknown`", report)

    def test_pc_only_repeated_address_requires_explicit_index(self):
        log = self.write_log("%Error: unsupported PC 00000100\n")
        with self.assertRaisesRegex(diagnostic.AmbiguousRetirement, "1, 3"):
            diagnostic.diagnose(self.archive, log_path=log, before=0, after=0)
        output = self.root / "selected.md"
        index = diagnostic.diagnose(
            self.archive, log_path=log, retirement_index=3,
            before=0, after=0, output=output)
        self.assertEqual(index, 3)
        self.assertIn("explicit retirement index", output.read_text(encoding="utf-8"))

    def test_short_verilator_hex_pc_is_parsed(self):
        observation = diagnostic._parse_failure_line("%Error: unsupported PC 7c0", 1)
        self.assertEqual(observation.pc, 0x7c0)

    def test_reset_alias_row_zero_and_initial_prestate_unknown(self):
        log = self.write_log("%Error: bad fetch at ffffff80 PC 000ffff0\n")
        output = self.root / "row-zero.md"
        self.assertEqual(diagnostic.diagnose(
            self.archive, log_path=log, before=0, after=0, output=output), 0)
        report = output.read_text(encoding="utf-8")
        self.assertIn("Failure selection: retirement `0`", report)
        self.assertIn("Expected physical PC/opcode: `0xfffffff0` / `90`", report)
        self.assertIn("Expected register changes: unknown", report)

    def test_terminal_stop_is_not_a_retired_row(self):
        output = self.root / "terminal.md"
        self.assertEqual(diagnostic.diagnose(
            self.archive, retirement_index=4, before=1, after=2, output=output), 4)
        report = output.read_text(encoding="utf-8")
        self.assertIn("Terminal stop at retirement 4 (not retired)", report)
        self.assertIn("Instruction bytes: unknown", report)
        self.assertIn("Expected memory transactions: none", report)

    def test_window_jsonl_matches_index_pc_state_and_ordered_accesses(self):
        rows = self.rows
        records = []
        row_values = [rows[1], rows[2], rows[3]]
        byte_sequences = ["0c01", "ebfc", "c3"]
        accesses = [
            [{"order": 0, "kind": "read", "address": "0x15000", "size": 2, "value": "0x1234"},
             {"order": 1, "kind": "write", "address": "0x15002", "size": 1, "value": "0x34"}],
            [],
            [{"order": 0, "kind": "read", "address": "0x17406", "size": 2, "value": "0x1bed"}],
        ]
        for index, row, encoded, row_accesses in zip((1, 2, 3), row_values,
                                                      byte_sequences, accesses):
            regs = diagnostic.TraceRow(index, *row).post_state
            records.append({
                "retirement_index": index,
                "physical_pc": f"0x{row[0]:08x}",
                "cs_ip": f"{row[3]:04x}:{row[4]:04x}",
                "instruction_bytes": encoded,
                "registers_before": {"eax": "0x00010010"},
                "registers_after": {key: f"0x{value:08x}" for key, value in regs.items()},
                "data_accesses": row_accesses,
            })
        window = self.root / "disk.window.jsonl"
        window.write_text("".join(json.dumps(record) + "\n" for record in records),
                          encoding="utf-8")
        output = self.root / "windowed.md"
        diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=2,
                            window_jsonl=window, output=output)
        report = output.read_text(encoding="utf-8")
        self.assertIn("Instruction bytes from matching window: `0c 01`", report)
        self.assertIn("Instruction bytes from matching window: `c3`", report)

    def test_window_pc_or_memory_mismatch_is_rejected(self):
        record = {
            "retirement_index": 1,
            "physical_pc": "0x101",
            "instruction_bytes": "0c01",
            "registers_before": {},
            "registers_after": {},
            "data_accesses": [],
        }
        window = self.root / "bad.window.jsonl"
        window.write_text(json.dumps(record) + "\n", encoding="utf-8")
        with self.assertRaisesRegex(diagnostic.DiagnosticError, "does not match archive PC"):
            diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=0,
                                window_jsonl=window)

        record["physical_pc"] = "0x100"
        record["data_accesses"] = [{"order": 0, "kind": "write", "address": "0x15002",
                                   "size": 1, "value": "0x35"}]
        window.write_text(json.dumps(record) + "\n", encoding="utf-8")
        with self.assertRaisesRegex(diagnostic.DiagnosticError, "memory order or values"):
            diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=0,
                                window_jsonl=window)

        record["registers_after"] = {"eax": "0xdeadbeef"}
        record["data_accesses"] = [
            {"order": 0, "kind": "read", "address": "0x15000", "size": 2, "value": "0x1234"},
            {"order": 1, "kind": "write", "address": "0x15002", "size": 1, "value": "0x34"},
        ]
        window.write_text(json.dumps(record) + "\n", encoding="utf-8")
        with self.assertRaisesRegex(diagnostic.DiagnosticError, "eax disagrees"):
            diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=0,
                                window_jsonl=window)

    def test_grouped_rep_remains_one_retirement_with_ordered_transfers(self):
        rows = fixture_rows()
        rows[1][1] = 0xf3  # Legacy trace stores one row for the grouped REP.
        self.write_archive(rows=rows)
        row = diagnostic.TraceRow(1, *rows[1]).post_state
        window = self.root / "rep.window.jsonl"
        window.write_text(json.dumps({
            "retirement_index": 1,
            "physical_pc": "0x100",
            "instruction_bytes": "f3a4",
            "registers_before": {"eax": "0x00010010"},
            "registers_after": {key: f"0x{value:08x}" for key, value in row.items()},
            "data_accesses": [
                {"order": 0, "kind": "read", "address": "0x15000", "size": 2, "value": "0x1234"},
                {"order": 1, "kind": "write", "address": "0x15002", "size": 1, "value": "0x34"},
            ],
        }) + "\n", encoding="utf-8")
        output = self.root / "rep.md"
        diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=0,
                            window_jsonl=window, output=output)
        report = output.read_text(encoding="utf-8")
        self.assertEqual(report.count("### Retirement 1"), 1)
        self.assertIn("Instruction bytes from matching window: `f3 a4`", report)
        self.assertIn("0: READ 2 byte(s)", report)
        self.assertIn("1: WRITE 1 byte(s)", report)

    def test_context_window_has_a_hard_row_bound(self):
        with self.assertRaisesRegex(diagnostic.DiagnosticError, "window must include"):
            diagnostic.diagnose(self.archive, retirement_index=1,
                                before=diagnostic.MAX_CONTEXT_ROWS, after=0)

    def test_malformed_archives_and_windows_fail_closed(self):
        bad_trace = self.archive / "disk.trace"
        good = bad_trace.read_text(encoding="ascii")
        bad_trace.write_text(good.replace("90", "gg", 1), encoding="ascii")
        with self.assertRaises(diagnostic.DiagnosticError):
            diagnostic.diagnose(self.archive, retirement_index=0, before=0, after=0)
        bad_trace.write_text(good, encoding="ascii")

        window = self.root / "malformed.window.jsonl"
        window.write_text("{no json}\n", encoding="utf-8")
        with self.assertRaisesRegex(diagnostic.DiagnosticError, "malformed JSON"):
            diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=0,
                                window_jsonl=window)

        bad_mem = [(1, 0, 0x15000, 2, 0x1234),
                   (1, 1, 0x15002, 1, 0x34),
                   (0, 0, 0x17406, 2, 0x1bed)]
        self.write_archive(transactions=bad_mem)
        with self.assertRaisesRegex(diagnostic.DiagnosticError, "owner order decreases"):
            diagnostic.diagnose(self.archive, retirement_index=1, before=0, after=0)

    def test_trace_row_accepts_full_width_eflags(self):
        row = diagnostic._parse_trace_row(
            " ".join(f"{value:x}" for value in self.rows[0]) + "\n",
            self.archive / "disk.trace", 0)
        self.assertEqual(row.eflags, 0x60000213)


if __name__ == "__main__":
    unittest.main()
