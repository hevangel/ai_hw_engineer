"""Standalone replay-prefix tests; no BIOS, DOS, or Doom image is required.

From design/intel_pentium/p5 run:
    python3 -m unittest discover -s tb -p 'test_trace_replay.py' -v
"""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from export_trace_prefix import TraceFormatError, export_prefix
from oracle import generate


def _trace_row(pc, opcode, cumulative, after=None):
    row = [pc, opcode, pc + 1 if after is None else after, 0x18, 0x100, 0, 0x202,
           0, 0, 0, 0, 0, 0x1000, cumulative, 0, 0xffff, 0]
    return " ".join(f"{value:x}" for value in row) + "\n"


def _memory(owner, write, address, size, value):
    return " ".join(f"{value:x}" for value in
                    (owner, write, address, size, value)) + "\n"


def _synthetic_archive(directory):
    source = Path(directory)
    rows = [
        _trace_row(0xfffffff0, 0xea, 0, 0xf0100),
        _trace_row(0xf0100, 0xb8, 0, 0xf0103),
        _trace_row(0xf0103, 0xa3, 1, 0xf0106),
        _trace_row(0xf0106, 0xf3, 4, 0xf0106),
        # A later visit to the same PC is a separate retirement row.
        _trace_row(0xf0106, 0xf3, 6),
    ]
    (source / "disk.trace").write_text(
        "5 f0107 90\n" + "".join(rows))
    (source / "disk.mem").write_text("".join((
        _memory(2, 1, 0x200, 2, 0x1234),
        _memory(3, 0, 0x201, 1, 0x34),
        _memory(3, 1, 0x300, 1, 0x56),
        _memory(3, 1, 0x301, 1, 0x56),
        _memory(4, 0, 0x201, 1, 0x34),
        _memory(4, 1, 0x302, 1, 0x56),
    )))
    (source / "disk.hex").write_text("aa\n")
    (source / "vga.hex").write_text("bb\n")


class TraceReplayTests(unittest.TestCase):
    def test_streamed_checkpoint_matches_legacy_files_byte_for_byte(self):
        rom = bytearray(65536)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        code = bytes.fromhex("b8 34 12 a3 00 02 a1 00 02 eb fe")
        rom[0x100:0x100 + len(code)] = code
        with tempfile.TemporaryDirectory() as legacy, \
                tempfile.TemporaryDirectory() as streamed:
            generate(bytes(rom), "disk", 0, 0xf0106,
                     instruction_budget=10, output_dir=legacy)
            generate(bytes(rom), "disk", 0, 0xf0106,
                     instruction_budget=10, output_dir=streamed,
                     drive=object(), record_reference=True)
            for suffix in ("trace", "mem", "hex"):
                self.assertEqual(
                    (Path(legacy) / f"disk.{suffix}").read_bytes(),
                    (Path(streamed) / f"disk.{suffix}").read_bytes())

    def test_prefix_uses_exact_rows_ordered_transactions_and_row_n_stop(self):
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            _synthetic_archive(source)
            result = export_prefix(source, output, 3)
            trace = (Path(output) / "disk.trace").read_text().splitlines()
            memory = (Path(output) / "disk.mem").read_text().splitlines()

            self.assertEqual(trace[0], "3 f0106 f3")
            self.assertEqual(len(trace), 4)
            self.assertEqual([int(row.split()[0], 16) for row in trace[1:]],
                             [0xfffffff0, 0xf0100, 0xf0103])
            self.assertEqual(len(memory), 1)
            self.assertEqual(memory[0], _memory(2, 1, 0x200, 2, 0x1234).strip())
            self.assertEqual(result["memory_transactions"], 1)
            self.assertEqual((Path(output) / "disk.hex").read_text(), "aa\n")
            self.assertEqual((Path(output) / "vga.hex").read_text(), "bb\n")

    def test_zero_rows_and_source_terminal_checkpoint(self):
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            _synthetic_archive(source)
            zero = export_prefix(source, output, 0)
            self.assertEqual((Path(output) / "disk.trace").read_text(),
                             "0 fffffff0 ea\n")
            self.assertEqual((Path(output) / "disk.mem").read_text(), "")
            self.assertEqual(zero["memory_transactions"], 0)

            terminal = export_prefix(source, output, 5)
            self.assertEqual((Path(output) / "disk.trace").read_text().splitlines()[0],
                             "5 f0107 90")
            self.assertEqual(terminal["memory_transactions"], 6)
            self.assertTrue(terminal["used_source_terminal_checkpoint"])

    def test_out_of_range_and_truncated_sources_are_rejected(self):
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            _synthetic_archive(source)
            with self.assertRaisesRegex(ValueError, "source contains 5"):
                export_prefix(source, output, 6)
            trace = Path(source) / "disk.trace"
            trace.write_text("5 f0108 90\n" + "".join(
                _trace_row(0xf0100 + i, 0x90, 0) for i in range(4)))
            (Path(source) / "disk.mem").write_text("")
            with self.assertRaisesRegex(TraceFormatError, "missing line"):
                export_prefix(source, output, 2)

    def test_inconsistent_stop_row_pc_is_rejected(self):
        with tempfile.TemporaryDirectory() as source, tempfile.TemporaryDirectory() as output:
            _synthetic_archive(source)
            trace = Path(source) / "disk.trace"
            rows = trace.read_text().splitlines()
            rows[4] = rows[4].replace("f0106 ", "f0107 ", 1)
            trace.write_text("\n".join(rows) + "\n")
            with self.assertRaisesRegex(TraceFormatError, "PC mismatch"):
                export_prefix(source, output, 3)
            self.assertFalse((Path(output) / "disk.trace").exists())

    def test_budget_ending_at_hlt_uses_wakeup_pc(self):
        # The oracle injects IRQ0 after HLT. Its frame belongs to the next row.
        rom = bytearray(65536)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        rom[0x100:0x105] = bytes.fromhex("bc 00 08 fb f4")
        with tempfile.TemporaryDirectory() as source, tempfile.TemporaryDirectory() as output:
            generate(bytes(rom), "disk", 0, None, instruction_budget=4,
                     output_dir=source, drive=object(), record_reference=True)
            result = export_prefix(source, output, 4)
            self.assertEqual(result["stop_pc"], "0x00000000")
            self.assertEqual(result["memory_transactions"], 0)

    def test_inconsistent_cumulative_count_is_rejected(self):
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            _synthetic_archive(source)
            trace = Path(source) / "disk.trace"
            rows = trace.read_text().splitlines()
            fields = rows[3].split()
            fields[13] = "2"  # source .mem has one access owned by row 2
            rows[3] = " ".join(fields)
            trace.write_text("\n".join(rows) + "\n")
            with self.assertRaisesRegex(TraceFormatError, "cumulative memory count"):
                export_prefix(source, output, 2)

    def test_export_does_not_read_entire_source_into_python_memory(self):
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            _synthetic_archive(source)
            with patch.object(Path, "read_text", side_effect=AssertionError("read_text")):
                export_prefix(source, output, 3)

    def test_oracle_can_stream_a_reusable_trace_then_export_a_prefix(self):
        rom = bytearray(65536)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        code = bytes.fromhex("b8 34 12 a3 00 02 a1 00 02 eb fe")
        rom[0x100:0x100 + len(code)] = code
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            summary = generate(
                bytes(rom), "disk", 0, None,
                instruction_budget=7, output_dir=source,
                drive=object(), record_reference=True)
            self.assertEqual(summary["stop_reason"], "instruction_budget_exhausted")
            self.assertEqual(summary["archive_rows"], 7)
            self.assertTrue((Path(source) / "disk.status.json").is_file())
            result = export_prefix(source, output, 3)
            self.assertEqual(result["retirements"], 3)
            self.assertEqual(result["memory_transactions"], 1)
            self.assertEqual((Path(output) / "disk.mem").read_text().splitlines()[0].split()[:2],
                             ["2", "1"])

    def test_real_rep_instruction_is_one_row_with_ordered_writes(self):
        rom = bytearray(65536)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        code = bytes.fromhex("b9 03 00 bf 00 02 b0 5a f3 aa eb fe")
        rom[0x100:0x100 + len(code)] = code
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            generate(bytes(rom), "disk", 0, None,
                     instruction_budget=5, output_dir=source,
                     drive=object(), record_reference=True)
            result = export_prefix(source, output, 5)
            rows = (Path(output) / "disk.trace").read_text().splitlines()
            accesses = (Path(output) / "disk.mem").read_text().splitlines()

            rep_rows = [line for line in rows[1:]
                        if int(line.split()[1], 16) == 0xf3]
            self.assertEqual(len(rep_rows), 1)
            self.assertEqual(len(accesses), 3)
            self.assertTrue(all(line.split()[0] == "4" for line in accesses))
            self.assertEqual([int(line.split()[2], 16) for line in accesses],
                             [0x200, 0x201, 0x202])
            self.assertEqual(result["memory_transactions"], 3)

    def test_empty_archive_keeps_the_scalar_reset_alias(self):
        rom = bytearray(65536)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        with tempfile.TemporaryDirectory() as source, \
                tempfile.TemporaryDirectory() as output:
            generate(bytes(rom), "disk", 0, 0xffff0,
                     instruction_budget=1, output_dir=source,
                     drive=object(), record_reference=True)
            result = export_prefix(source, output, 0)
            self.assertEqual((Path(output) / "disk.trace").read_text(),
                             "0 fffffff0 ea\n")
            self.assertEqual(result["stop_pc"], "0xfffffff0")


if __name__ == "__main__":
    unittest.main()
