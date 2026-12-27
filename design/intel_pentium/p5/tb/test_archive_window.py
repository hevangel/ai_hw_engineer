"""Synthetic tests for recording an archive and window in one Unicorn run.

From design/intel_pentium/p5 run:
    python3 -m unittest discover -s tb -p 'test_archive_window.py' -v
"""
import contextlib
import io
import json
import tempfile
import tracemalloc
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import oracle
from oracle import generate


def synthetic_rom(code):
    rom = bytearray(0x10000)
    rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
    rom[0x100:0x100 + len(code)] = code
    return bytes(rom)


def read_rows(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines()]


class ArchiveWindowTests(unittest.TestCase):
    def test_combined_run_preserves_archive_and_matches_exploration_window(self):
        # Reset far jump, MOV AX,1234h, store/load AX, then a repeated-PC loop.
        rom = synthetic_rom(bytes.fromhex(
            "b8 34 12 a3 00 02 a1 00 02 eb fe"))
        with tempfile.TemporaryDirectory() as archive_only, \
                tempfile.TemporaryDirectory() as combined, \
                tempfile.TemporaryDirectory() as explored:
            plain_summary = generate(
                rom, "disk", 0, None, instruction_budget=10,
                output_dir=archive_only, drive=object(), record_reference=True)
            combined_summary = generate(
                rom, "disk", 0, None, instruction_budget=10,
                output_dir=combined, drive=object(), record_reference=True,
                trace_window=(2, 3))
            explored_summary = generate(
                rom, "disk", 0, None, instruction_budget=10,
                output_dir=explored, drive=object(), explore=True,
                trace_window=(2, 3))

            # Adding a window must not change the legacy archive bytes or its
            # stop summary, and must not shorten the run at the window end.
            for suffix in ("trace", "mem", "hex", "status.json"):
                self.assertEqual(
                    (Path(archive_only) / f"disk.{suffix}").read_bytes(),
                    (Path(combined) / f"disk.{suffix}").read_bytes(),
                    suffix)
            self.assertEqual(plain_summary, combined_summary)
            self.assertEqual(combined_summary["stop_reason"],
                             "instruction_budget_exhausted")
            self.assertEqual(combined_summary["retired_instructions"], 10)
            self.assertEqual(combined_summary["archive_rows"], 10)
            self.assertEqual(
                (Path(combined) / "disk.trace").read_text().splitlines()[0],
                "10 f0109 eb")
            self.assertEqual(
                (Path(combined) / "disk.window.jsonl").read_bytes(),
                (Path(explored) / "disk.window.jsonl").read_bytes())
            self.assertEqual(explored_summary["window_start"], 2)

            rows = read_rows(Path(combined) / "disk.window.jsonl")
            self.assertEqual([row["retirement_index"] for row in rows], [2, 3, 4])
            self.assertEqual([row["instruction_bytes"] for row in rows],
                             ["a30002", "a10002", "ebfe"])
            self.assertEqual(rows[0]["data_accesses"], [{
                "order": 0, "kind": "write", "address": "0x00000200",
                "size": 2, "value": "0x1234"}])
            self.assertEqual(rows[1]["data_accesses"], [{
                "order": 0, "kind": "read", "address": "0x00000200",
                "size": 2, "value": "0x1234"}])
            self.assertEqual(rows[2]["physical_pc"], "0x000f0109")
            self.assertNotIn("disk.window.jsonl", {
                path.name for path in Path(archive_only).iterdir()})

    def test_early_unsupported_stop_writes_empty_intersection_and_clears_stale_window(self):
        rom = synthetic_rom(bytes.fromhex("0f ff"))
        with tempfile.TemporaryDirectory() as directory:
            stale = Path(directory) / "disk.window.jsonl"
            stale.write_text('{"stale": true}\n')
            summary = generate(
                rom, "disk", 0, None, instruction_budget=20,
                output_dir=directory, drive=object(), record_reference=True,
                trace_window=(100, 4))

            self.assertEqual(summary["stop_reason"],
                             "unsupported_reference_operation")
            self.assertEqual(summary["retired_instructions"], 1)
            self.assertEqual(summary["archive_rows"], 1)
            self.assertEqual(stale.read_bytes(), b"")
            self.assertEqual(
                (Path(directory) / "disk.trace").read_text().splitlines()[0],
                "1 f0100 f")

    def test_combined_window_keeps_rep_as_one_retirement_with_ordered_accesses(self):
        rom = synthetic_rom(bytes.fromhex(
            "b9 03 00 bf 00 02 b0 5a f3 aa eb fe"))
        with tempfile.TemporaryDirectory() as archive_only, \
                tempfile.TemporaryDirectory() as combined, \
                tempfile.TemporaryDirectory() as explored:
            generate(rom, "disk", 0, None, instruction_budget=8,
                     output_dir=archive_only, drive=object(), record_reference=True)
            generate(rom, "disk", 0, None, instruction_budget=8,
                     output_dir=combined, drive=object(), record_reference=True,
                     trace_window=(4, 1))
            generate(rom, "disk", 0, None, instruction_budget=8,
                     output_dir=explored, drive=object(), explore=True,
                     trace_window=(4, 1))

            for suffix in ("trace", "mem", "hex", "status.json"):
                self.assertEqual(
                    (Path(archive_only) / f"disk.{suffix}").read_bytes(),
                    (Path(combined) / f"disk.{suffix}").read_bytes())
            self.assertEqual(
                (Path(combined) / "disk.window.jsonl").read_bytes(),
                (Path(explored) / "disk.window.jsonl").read_bytes())
            (row,) = read_rows(Path(combined) / "disk.window.jsonl")
            self.assertEqual(row["instruction_bytes"], "f3aa")
            self.assertEqual(row["retirement_index"], 4)
            self.assertEqual(
                [(access["kind"], access["address"], access["value"])
                 for access in row["data_accesses"]],
                [("write", "0x00000200", "0x5a"),
                 ("write", "0x00000201", "0x5a"),
                 ("write", "0x00000202", "0x5a")])
            archived_accesses = [line.split() for line in
                                 (Path(combined) / "disk.mem").read_text().splitlines()]
            self.assertEqual([int(row[0], 16) for row in archived_accesses], [4, 4, 4])

    def test_combined_window_preserves_interrupt_frame_ownership(self):
        rom = bytearray(0x10000)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        main = bytes.fromhex(
            "31 c0 8e c0 "
            "26 c7 06 20 00 50 01 "
            "26 c7 06 22 00 00 f0 "
            "bc 00 08 fb f4 90 eb fe")
        rom[0x100:0x100 + len(main)] = main
        rom[0x150] = 0xcf  # real-mode IRET handler for the HLT wakeup
        rom = bytes(rom)
        with tempfile.TemporaryDirectory() as archive_only, \
                tempfile.TemporaryDirectory() as combined, \
                tempfile.TemporaryDirectory() as explored:
            generate(rom, "disk", 0, None, instruction_budget=14,
                     output_dir=archive_only, drive=object(), record_reference=True)
            generate(rom, "disk", 0, None, instruction_budget=14,
                     output_dir=combined, drive=object(), record_reference=True,
                     trace_window=(8, 1))
            generate(rom, "disk", 0, None, instruction_budget=14,
                     output_dir=explored, drive=object(), explore=True,
                     trace_window=(8, 1))

            for suffix in ("trace", "mem", "hex", "status.json"):
                self.assertEqual(
                    (Path(archive_only) / f"disk.{suffix}").read_bytes(),
                    (Path(combined) / f"disk.{suffix}").read_bytes())
            self.assertEqual(
                (Path(combined) / "disk.window.jsonl").read_bytes(),
                (Path(explored) / "disk.window.jsonl").read_bytes())
            (row,) = read_rows(Path(combined) / "disk.window.jsonl")
            self.assertEqual(row["instruction_bytes"], "cf")
            self.assertEqual(row["retirement_index"], 8)
            accesses = row["data_accesses"]
            self.assertEqual(
                [(item["kind"], item["address"], item["size"])
                 for item in accesses[:5]],
                [("write", "0x000007fe", 2),
                 ("write", "0x000007fc", 2),
                 ("write", "0x000007fa", 2),
                 ("read", "0x00000020", 2),
                 ("read", "0x00000022", 2)])
            self.assertTrue(all(item["order"] == index
                                for index, item in enumerate(accesses)))
            archived_accesses = [line.split() for line in
                                 (Path(combined) / "disk.mem").read_text().splitlines()]
            self.assertTrue(any(int(item[0], 16) == 8 for item in archived_accesses))
            self.assertFalse(any(int(item[0], 16) == 7 and
                                 int(item[2], 16) in (0x7fa, 0x7fc, 0x7fe)
                                 for item in archived_accesses))

    def test_archive_without_window_removes_stale_window_file(self):
        rom = synthetic_rom(bytes.fromhex("eb fe"))
        with tempfile.TemporaryDirectory() as directory:
            stale = Path(directory) / "disk.window.jsonl"
            stale.write_text("old capture\n")
            generate(rom, "disk", 0, None, instruction_budget=4,
                     output_dir=directory, drive=object(), record_reference=True)
            self.assertFalse(stale.exists())

    def test_recording_memory_does_not_grow_with_retirement_count(self):
        rom = synthetic_rom(bytes.fromhex("eb fe"))

        def peak_for_budget(budget):
            with tempfile.TemporaryDirectory() as directory:
                tracemalloc.start()
                generate(
                    rom, "disk", 0, None, instruction_budget=budget,
                    output_dir=directory, drive=object(), record_reference=True,
                    trace_window=(budget // 2, 3))
                _, peak = tracemalloc.get_traced_memory()
                tracemalloc.stop()
                return peak

        short_peak = peak_for_budget(64)
        long_peak = peak_for_budget(30_000)
        self.assertLessEqual(long_peak, short_peak + 3 * 1024 * 1024)

    def test_combined_cli_options_are_accepted_and_mutually_exclusive_modes_stay_invalid(self):
        rom = b"synthetic BIOS"
        vga = b"synthetic VGA"
        disk = bytearray(41820 * 512)
        disk[510:512] = b"\x55\xaa"
        contents = {"bios.bin": rom, "vga.bin": vga, "disk.img": bytes(disk)}
        hashes = {
            rom: oracle.ROM_HASH,
            vga: "157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37",
        }

        def digest(data):
            return SimpleNamespace(hexdigest=lambda: hashes[data])

        with tempfile.TemporaryDirectory() as output, \
                patch.object(Path, "read_bytes", autospec=True,
                             side_effect=lambda path: contents[path.name]), \
                patch.object(oracle.hashlib, "sha256", side_effect=digest), \
                patch.object(oracle, "generate", return_value={"ok": True}) as run, \
                contextlib.redirect_stdout(io.StringIO()):
            result = oracle.main([
                "bios.bin", "vga.bin", "disk.img", "--record-reference",
                "--window-start", "1423349", "--window-count", "32",
                "--budget", "1501890", "--output-dir", output])
            self.assertEqual(result, {"ok": True})
            kwargs = run.call_args.kwargs
            self.assertTrue(kwargs["record_reference"])
            self.assertFalse(kwargs["explore"])
            self.assertEqual(kwargs["trace_window"], (1423349, 32))
            self.assertEqual(kwargs["instruction_budget"], 1501890)

        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit) as error:
                oracle.main(["bios.bin", "--window-start", "0", "--window-count", "1"])
        self.assertEqual(error.exception.code, 2)

        with contextlib.redirect_stderr(io.StringIO()):
            with self.assertRaises(SystemExit) as error:
                oracle.main([
                    "bios.bin", "vga.bin", "disk.img", "--explore",
                    "--record-reference", "--window-start", "0",
                    "--window-count", "1"])
        self.assertEqual(error.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
