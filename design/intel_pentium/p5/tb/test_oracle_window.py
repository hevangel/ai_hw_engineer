"""Bounded oracle-window tests; no BIOS, DOS, or Doom media is required.

From design/intel_pentium/p5 run:
    python3 -m unittest discover -s tb -p 'test_oracle_window.py' -v
    python3 -m unittest discover -s tb -p 'test_protected_interrupt.py' -v

Window indices are zero-based retirement indices. A window with start N and
count C includes exactly N through N+C-1, even when the same physical PC is
visited repeatedly. JSONL records include the pre/post register locations,
the instruction bytes, and ordered data transactions.
"""
import json
import tempfile
import unittest
from pathlib import Path

from oracle import generate


def synthetic_rom(code):
    """Build a reset-vector ROM that jumps to F000:0100 and executes code."""
    rom = bytearray(0x10000)
    rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
    rom[0x100:0x100 + len(code)] = code
    return bytes(rom)


def synthetic_cross_selector_rom():
    """Build the no-media cross-gate program exercised by the scalar oracle."""
    fixture = bytearray(65536)
    fixture[0xfff0:0xfff5] = bytes.fromhex("ea 07 01 00 f0")
    code = bytearray()
    for address, words in (
            (0x300, (0x27, 0x500, 0, 0x1ff, 0x600, 0)),
            (0x508, (0xffff, 0, 0x9b0f, 0, 0xffff, 0x1200, 0x9300, 0)),
            (0x518, (0xffff, 0x100, 0x9b0f, 0, 0xffff, 0, 0x9200, 0x8f)),
            (0x788, (0x240, 8, 0x8e00, 0)),
            (0x1500, (0x55, 0x290, 8, 0, 1, 0, 0x300, 0x20))):
        for word in words:
            code += b"\xc7\x06" + address.to_bytes(2, "little") + word.to_bytes(2, "little")
            address += 2
    code += bytes.fromhex("""
        bc 00 08 66 0f 01 16 00 03 0f 01 1e 06 03
        0f 01 e0 0c 01 0f 01 f0 ea 00 02 08 00
    """)
    fixture[0x107:0x107 + len(code)] = code
    entry = bytes.fromhex("ba 10 00 8e d2 8e da 8e c2 80 3e 00 03 55 cd 31")
    fixture[0x200:0x200 + len(entry)] = entry
    ret = bytes.fromhex("6a 55 6a 18 b8 80 01 50 ca 02 00")
    fixture[0x210:0x210 + len(ret)] = ret
    resume = bytes.fromhex("0f 20 c0 66 0f ba f0 20 0f 22 c0 ea 00 03 00 f0")
    fixture[0x280:0x284] = bytes.fromhex("ff 2e 02 03")
    transfer = bytes.fromhex("""
        bb 03 80 c1 cb 01 c1 cb 04 c1 cb 10 c1 cb 20
        bd 02 03 66 8b 5e 04 66 c1 e3 04 66 8b 7e 04 66 c1 e7 04
        c4 76 0a c4 76 0a 67 66 36 a5 66 0f b7 76 08
        26 67 8b 04 33 26 67 8b 54 33 02
    """)
    fixture[0x290:0x290 + len(transfer + resume)] = transfer + resume
    fixture[0x300:0x30a] = bytes.fromhex("a1 00 03 8e da a1 00 03 9b cc")
    handler = bytes.fromhex("66 60 06 1e bb 34 12 1f 07 66 61 66 cf")
    fixture[0x240:0x240 + len(handler)] = handler
    cross = code.replace(
        bytes.fromhex("c7 06 88 07 40 02 c7 06 8a 07 08 00"),
        bytes.fromhex("c7 06 88 07 40 01 c7 06 8a 07 18 00"))
    if cross == code:
        raise AssertionError("cross-selector gate patch did not match its fixture")
    fixture[0x107:0x107 + len(cross)] = cross
    return bytes(fixture)


def read_window(directory, name="synthetic"):
    return [json.loads(line) for line in
            (Path(directory) / f"{name}.window.jsonl").read_text().splitlines()]


class OracleWindowTests(unittest.TestCase):
    def test_rep_insw_counts_only_committed_words(self):
        # Two reads from the unpopulated ATA port. Unicorn probes each
        # destination before writing it, but only the write is a transfer.
        rom = synthetic_rom(bytes.fromhex("ba f0 01 b9 02 00 f3 6d 90 cc"))
        with tempfile.TemporaryDirectory() as directory:
            generate(rom, "synthetic", 0, 0xf0109, output_dir=directory)
            rows = (Path(directory) / "synthetic.trace").read_text().splitlines()
            self.assertEqual(len((Path(directory) / "synthetic.mem").read_text().splitlines()), 2)
            self.assertEqual([int(row.split()[13], 16) for row in rows[-2:]], [2, 2])
            for start in (3, 4):
                result = generate(rom, "synthetic", 0, 0xf0109, output_dir=directory,
                                  explore=True, trace_window=(start, 1))
                self.assertEqual(result["data_accesses_seen"], 2)

    def run_exploration(self, code, *, budget, window, stop=None):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        summary = generate(
            synthetic_rom(code), "synthetic", 0, stop,
            instruction_budget=budget,
            output_dir=directory.name,
            trace_window=window,
            explore=True)
        return directory.name, summary

    def test_exact_half_open_boundaries_include_instruction_bytes_and_access_order(self):
        # Reset jump, MOV AX,1234h, MOV [0200h],AX, MOV AX,[0200h], then loop.
        code = bytes.fromhex("b8 34 12 a3 00 02 a1 00 02 eb fe")
        directory, summary = self.run_exploration(
            code, budget=7, window=(2, 2))

        self.assertEqual(summary["stop_reason"], "instruction_budget_exhausted")
        self.assertEqual(summary["retired_instructions"], 7)
        rows = read_window(directory)
        self.assertEqual([row["retirement_index"] for row in rows], [2, 3])
        self.assertEqual(
            sorted(path.name for path in Path(directory).iterdir()),
            ["synthetic.hex", "synthetic.status.json", "synthetic.window.jsonl"])
        self.assertEqual([row["instruction_bytes"] for row in rows],
                         ["a30002", "a10002"])
        self.assertEqual([row["cs_ip"] for row in rows],
                         ["f000:0103", "f000:0106"])
        self.assertEqual(rows[0]["registers_before"]["eax"], "0x00001234")
        self.assertEqual(rows[1]["registers_after"]["eax"], "0x00001234")
        self.assertEqual(rows[0]["data_accesses"], [{
            "order": 0, "kind": "write", "address": "0x00000200",
            "size": 2, "value": "0x1234"}])
        self.assertEqual(rows[1]["data_accesses"], [{
            "order": 0, "kind": "read", "address": "0x00000200",
            "size": 2, "value": "0x1234"}])

    def test_repeated_physical_pc_keeps_distinct_retirement_indices(self):
        directory, summary = self.run_exploration(
            bytes.fromhex("eb fe"), budget=6, window=(2, 3))

        self.assertEqual(summary["stop_reason"], "instruction_budget_exhausted")
        rows = read_window(directory)
        self.assertEqual([row["retirement_index"] for row in rows], [2, 3, 4])
        self.assertEqual([row["physical_pc"] for row in rows],
                         ["0x000f0100"] * 3)
        self.assertEqual([row["instruction_bytes"] for row in rows],
                         ["ebfe"] * 3)

    def test_checkpoint_is_reported_before_executing_checkpoint_instruction(self):
        directory, summary = self.run_exploration(
            bytes.fromhex("eb fe"), budget=10, window=(0, 4), stop=0xf0100)

        self.assertEqual(summary["stop_reason"], "checkpoint_reached")
        self.assertEqual(summary["retired_instructions"], 1)
        self.assertEqual(summary["next_physical_pc"], "0x000f0100")
        self.assertEqual([row["retirement_index"] for row in read_window(directory)], [0])

    def test_unsupported_instruction_has_distinct_status(self):
        directory, summary = self.run_exploration(
            bytes.fromhex("0f ff"), budget=10, window=(0, 10))

        self.assertEqual(summary["stop_reason"], "unsupported_reference_operation")
        self.assertEqual(summary["failed_instruction_index"], 1)
        self.assertEqual(summary["failed_physical_pc"], "0x000f0100")
        self.assertTrue(summary["failure_type"])
        self.assertEqual([row["retirement_index"] for row in read_window(directory)], [0])

    def test_synthetic_cross_selector_interrupt_is_visible_in_window(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        summary = generate(
            synthetic_cross_selector_rom(), "cross", 0, 0xf0309,
            instruction_budget=100, output_dir=directory.name,
            trace_window=(0, 100), explore=True)

        self.assertEqual(summary["stop_reason"], "checkpoint_reached")
        rows = read_window(directory.name, "cross")
        interrupt_rows = [row for row in rows
                          if row["instruction_bytes"] == "cd31"]
        self.assertEqual(len(interrupt_rows), 1)
        entry = interrupt_rows[0]
        self.assertTrue(entry["cs_ip"].startswith("0008:"))
        self.assertEqual(entry["physical_pc"], "0x000f020e")
        self.assertEqual(entry["registers_after"]["cs"], "0x00000018")
        self.assertEqual(entry["registers_after"]["eip"], "0x00000140")
        self.assertEqual(int(entry["registers_after"]["eflags"], 16) & 0x200, 0)
        self.assertEqual(
            [(access["kind"], access["address"], access["size"], access["value"])
             for access in entry["data_accesses"]],
            [("read", "0x00000788", 4, "0x00180140"),
             ("read", "0x0000078c", 4, "0x00008e00"),
             ("read", "0x00000518", 4, "0x0100ffff"),
             ("read", "0x0000051c", 4, "0x00009b0f"),
             ("write", "0x000019fc", 4, "0x00000046"),
             ("write", "0x000019f8", 4, "0x00000008"),
             ("write", "0x000019f4", 4, "0x00000210")])
        handler = rows[rows.index(entry) + 1]
        self.assertEqual(handler["cs_ip"], "0018:0140")
        self.assertEqual(handler["physical_pc"], "0x000f0240")

    def test_unsupported_protected_gate_reports_partial_ordered_reads(self):
        rom = bytearray(synthetic_cross_selector_rom())
        target_selector = bytes.fromhex("c7 06 8a 07 18 00")
        patch_offset = rom.index(target_selector)
        rom[patch_offset:patch_offset + len(target_selector)] = bytes.fromhex(
            "c7 06 8a 07 78 00")  # outside this fixture's GDT limit
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        summary = generate(
            bytes(rom), "invalid_gate", 0, None,
            instruction_budget=100, output_dir=directory.name,
            trace_window=(45, 5), explore=True)

        self.assertEqual(summary["stop_reason"], "unsupported_reference_operation")
        self.assertEqual(summary["failed_instruction_index"], 47)
        self.assertEqual(summary["failed_instruction_data_accesses"], 2)
        rows = read_window(directory.name, "invalid_gate")
        self.assertEqual([row["retirement_index"] for row in rows], [45, 46, 47])
        failed = rows[-1]
        self.assertEqual(failed["instruction_bytes"], "cd31")
        self.assertEqual(failed["outcome"], "unsupported_reference_operation")
        self.assertEqual(
            [(access["kind"], access["address"]) for access in failed["data_accesses"]],
            [("read", "0x00000788"), ("read", "0x0000078c")])


if __name__ == "__main__":
    unittest.main()
