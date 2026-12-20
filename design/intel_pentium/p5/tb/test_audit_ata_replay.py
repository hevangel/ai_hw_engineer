"""Synthetic archive tests for the streaming ATA replay auditor.

Run from design/intel_pentium/p5 with:
    python3 -m unittest discover -s tb -p 'test_audit_ata_replay.py' -v
"""
import json
import tempfile
import tracemalloc
import unittest
from pathlib import Path
from unittest.mock import patch

from audit_ata_replay import ArchiveFormatError, analyze_archive, main


def _row(pc, opcode=0x90, *, event=0, port=0, value=0, size=0, cumulative=0):
    values = [pc, opcode, pc + 1, 0x18, pc & 0xffff, 0, 0x202,
              event, port, value, 0, 0, 0x1000, cumulative,
              0, 0xffff, size]
    return " ".join(f"{value:x}" for value in values) + "\n"


def _mem(owner, write, address, size, value):
    return " ".join(f"{field:x}" for field in
                    (owner, write, address, size, value)) + "\n"


class ArchiveBuilder:
    def __init__(self):
        self.rows = []
        self.memory = []

    def step(self, *, opcode=0x90, event=0, port=0, value=0, size=0,
             accesses=(), pc=None, after=None):
        index = len(self.rows)
        self.rows.append({"pc": 0x1000 + index if pc is None else pc,
                          "after": None if after is None else after,
                          "opcode": opcode,
                          "event": event, "port": port, "value": value,
                          "size": size, "accesses": list(accesses)})
        for access in accesses:
            self.memory.append((index, *access))

    def out(self, port, value):
        self.step(event=2, port=port, value=value, size=1)

    def taskfile(self, *, count, sector, cylinder=0, head=0):
        for port, value in ((0x1f2, count), (0x1f3, sector),
                            (0x1f4, cylinder & 0xff),
                            (0x1f5, cylinder >> 8), (0x1f6, head)):
            self.out(port, value)

    def read_command(self, *, count, sector, cylinder=0, head=0):
        self.taskfile(count=count, sector=sector, cylinder=cylinder, head=head)
        self.out(0x1f7, 0x20)

    def rep_words(self, count, *, start=0x2000):
        accesses = [(1, start + 2 * offset, 2, offset & 0xffff)
                    for offset in range(count)]
        self.step(opcode=0xf3, accesses=accesses)

    def write(self, directory, *, terminal_pc=None):
        directory = Path(directory)
        total = 0
        lines = []
        accesses_by_owner = {}
        for owner, write, address, size, value in self.memory:
            accesses_by_owner.setdefault(owner, []).append((write, address, size, value))
        for index, row in enumerate(self.rows):
            total += len(accesses_by_owner.get(index, ()))
            after_pc = row["pc"] + 1 if row["after"] is None else row["after"]
            lines.append(_row(row["pc"], row["opcode"], event=row["event"],
                              port=row["port"], value=row["value"],
                              size=row["size"], cumulative=total))
            fields = lines[-1].split()
            fields[2] = f"{after_pc:x}"
            lines[-1] = " ".join(fields) + "\n"
        last_after = (self.rows[-1]["pc"] + 1 if self.rows[-1]["after"] is None
                      else self.rows[-1]["after"])
        stop = last_after if terminal_pc is None else terminal_pc
        (directory / "disk.trace").write_text(
            f"{len(self.rows)} {stop:x} 90\n" + "".join(lines))
        (directory / "disk.mem").write_text("".join(
            _mem(owner, write, address, size, value)
            for owner, write, address, size, value in self.memory))


class AuditAtaReplayTests(unittest.TestCase):
    def test_identify_multiple_chs_reads_track_boundary_and_totals(self):
        archive = ArchiveBuilder()
        archive.out(0x1f7, 0xec)
        archive.rep_words(256, start=0x3000)
        archive.read_command(count=2, sector=17)
        archive.rep_words(512, start=0x4000)
        archive.read_command(count=1, sector=2, head=1)
        archive.rep_words(256, start=0x5000)

        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            result = analyze_archive(directory, len(archive.rows))

        self.assertEqual(result["ata_command_count"], 3)
        self.assertEqual(result["identify_commands"], 1)
        self.assertEqual(result["chs_read_commands"], 2)
        self.assertEqual(result["requested_chs_sectors"], 3)
        self.assertEqual(result["requested_blocks_including_identify"], 4)
        self.assertEqual(result["expected_pio_words"], 1024)
        self.assertEqual(result["observed_pio_word_evidence"], 1024)
        first, second = result["commands"][1:]
        self.assertEqual(first["chs"], {"cylinder": 0, "head": 0, "sector": 17})
        self.assertEqual((first["start_lba"], first["sector_count"]), (16, 2))
        self.assertTrue(first["crosses_track"])
        self.assertEqual(second["chs"], {"cylinder": 0, "head": 1, "sector": 2})
        self.assertEqual((second["start_lba"], second["sector_count"]), (18, 1))
        self.assertEqual(first["status"], "complete")
        self.assertEqual(second["status"], "complete")
        self.assertEqual(first["observation"], "rep_word_write_candidate")
        self.assertIn("opcode byte following F3", result["transfer_observation_note"])

    def test_repeated_instruction_addresses_still_use_retirement_indices(self):
        archive = ArchiveBuilder()
        archive.step(pc=0x2000, after=0x2000)
        archive.step(pc=0x2000, after=0x2001, event=2,
                     port=0x1f7, value=0xec, size=1)
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            result = analyze_archive(directory, 2)
        self.assertEqual(result["commands"][0]["retirement_index"], 1)
        self.assertEqual(result["incomplete_commands_at_cutoff"][0]["command_index"], 0)

    def test_exclusive_cutoff_before_after_command_and_partial_transfer(self):
        archive = ArchiveBuilder()
        archive.step()
        archive.out(0x1f7, 0xec)
        archive.rep_words(3, start=0x6000)
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            before = analyze_archive(directory, 1)
            after = analyze_archive(directory, 2)
            partial = analyze_archive(directory, 3)

        self.assertEqual(before["ata_command_count"], 0)
        self.assertEqual(after["ata_command_count"], 1)
        self.assertEqual(after["expected_pio_words"], 256)
        self.assertEqual(after["observed_pio_word_evidence"], 0)
        self.assertEqual(after["incomplete_commands_at_cutoff"][0]["remaining_pio_words"], 256)
        self.assertEqual(partial["observed_pio_word_evidence"], 3)
        self.assertEqual(partial["unobserved_expected_pio_words"], 253)
        self.assertEqual(partial["incomplete_commands_at_cutoff"][0]["remaining_pio_words"], 253)

    def test_exact_port_and_single_memory_word_are_joined(self):
        archive = ArchiveBuilder()
        archive.out(0x1f7, 0xec)
        archive.step(opcode=0x6d, event=1, port=0x1f0, value=0xbeef, size=2,
                     accesses=[(1, 0x7000, 2, 0xbeef)])
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            result = analyze_archive(directory, 2)
        command = result["commands"][0]
        self.assertEqual(command["observed_pio_words"], 1)
        self.assertEqual(command["observation"], "exact_port_and_memory_match")
        self.assertEqual(command["transfer_evidence"]["exact_port_memory_words"], 1)
        self.assertEqual(command["transfer_evidence"]["run_count"], 1)

    def test_unrelated_ram_writes_are_not_counted_and_io_mismatch_fails(self):
        unrelated = ArchiveBuilder()
        unrelated.rep_words(3, start=0x7100)
        unrelated.out(0x1f7, 0xec)
        with tempfile.TemporaryDirectory() as directory:
            unrelated.write(directory)
            result = analyze_archive(directory, len(unrelated.rows))
        self.assertEqual(result["observed_pio_word_evidence"], 0)

        mismatch = ArchiveBuilder()
        mismatch.out(0x1f7, 0xec)
        mismatch.step(opcode=0x6d, event=1, port=0x1f0, value=0xbeef, size=2,
                      accesses=[(1, 0x7200, 2, 0x1234)])
        with tempfile.TemporaryDirectory() as directory:
            mismatch.write(directory)
            with self.assertRaisesRegex(ArchiveFormatError, "disagree"):
                analyze_archive(directory, len(mismatch.rows))

    def test_reset_aborts_an_incomplete_command_and_resets_task_file(self):
        archive = ArchiveBuilder()
        archive.out(0x1f1, 7)
        archive.taskfile(count=3, sector=5, cylinder=9, head=0xa2)
        archive.out(0x1f7, 0xec)
        archive.out(0x3f6, 4)
        archive.out(0x3f6, 0)
        archive.out(0x1f7, 0xec)
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            result = analyze_archive(directory, len(archive.rows))
        self.assertEqual(len(result["resets"]), 2)
        self.assertEqual(result["commands_aborted_by_reset"][0]["status"],
                         "aborted_by_reset")
        self.assertEqual(result["incomplete_commands_at_cutoff"][0]["command_index"], 1)
        self.assertEqual(result["commands"][1]["task_file"], [0, 7, 1, 1, 0, 0, 0xa2, 0])

    def test_bios_identify_with_lba_bit(self):
        archive = ArchiveBuilder()
        archive.out(0x1f6, 0xe0)
        archive.out(0x1f7, 0xec)
        archive.rep_words(256)
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            result = analyze_archive(directory, len(archive.rows))
        self.assertEqual(result["identify_commands"], 1)
        self.assertEqual(result["observed_pio_word_evidence"], 256)

    def test_invalid_commands_geometry_and_transfer_overrun_are_rejected(self):
        cases = []
        bad_command = ArchiveBuilder()
        bad_command.out(0x1f7, 0x30)
        cases.append((bad_command, "unsupported ATA command"))
        bad_geometry = ArchiveBuilder()
        bad_geometry.read_command(count=1, sector=18)
        cases.append((bad_geometry, "invalid CHS"))
        wrong_drive = ArchiveBuilder()
        wrong_drive.read_command(count=1, sector=1, head=0x10)
        cases.append((wrong_drive, "unsupported ATA drive selection"))
        lba = ArchiveBuilder()
        lba.read_command(count=1, sector=1, head=0xe0)
        cases.append((lba, "unsupported ATA drive selection"))
        slave = ArchiveBuilder()
        slave.out(0x1f6, 0xf0)
        slave.out(0x1f7, 0xec)
        cases.append((slave, "unsupported ATA drive selection"))
        overrun = ArchiveBuilder()
        overrun.out(0x1f7, 0xec)
        overrun.rep_words(257)
        cases.append((overrun, "exceeds ATA command"))
        replaced = ArchiveBuilder()
        replaced.out(0x1f7, 0xec)
        replaced.out(0x1f7, 0xec)
        cases.append((replaced, "before command 0 transferred"))

        for archive, error in cases:
            with self.subTest(error=error), tempfile.TemporaryDirectory() as directory:
                archive.write(directory)
                with self.assertRaisesRegex(ArchiveFormatError, error):
                    analyze_archive(directory, len(archive.rows))

    def test_truncated_trace_memory_and_out_of_range_prefix_are_rejected(self):
        archive = ArchiveBuilder()
        archive.step()
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            with self.assertRaisesRegex(ValueError, "source contains 1"):
                analyze_archive(directory, 2)
            trace = Path(directory) / "disk.trace"
            trace.write_text("1 1001 90\n")
            with self.assertRaisesRegex(ArchiveFormatError, "missing row 0"):
                analyze_archive(directory, 1)
            archive.write(directory)
            (Path(directory) / "disk.mem").write_text(_mem(1, 1, 0x200, 2, 0))
            with self.assertRaisesRegex(ArchiveFormatError, "outside trace"):
                analyze_archive(directory, 1)

    def test_json_cli_and_streaming_without_whole_file_reads(self):
        archive = ArchiveBuilder()
        for _ in range(20000):
            archive.step()
        with tempfile.TemporaryDirectory() as directory:
            archive.write(directory)
            with patch.object(Path, "read_text", side_effect=AssertionError("read_text")), \
                    patch.object(Path, "read_bytes", side_effect=AssertionError("read_bytes")):
                tracemalloc.start()
                result = analyze_archive(directory, 20000)
                _, peak = tracemalloc.get_traced_memory()
                tracemalloc.stop()
            self.assertEqual(result["ata_command_count"], 0)
            self.assertLess(peak, 1_500_000)

            printed = []
            with patch("builtins.print", side_effect=lambda value: printed.append(value)):
                main(["--archive", directory, "--retirements", "20000", "--format", "json"])
            decoded = json.loads(printed[0])
            self.assertEqual(decoded["retirements"], 20000)


if __name__ == "__main__":
    unittest.main()
