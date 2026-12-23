"""PIT channel 0 counter latch and readback in the --timer oracle.

Run from design/intel_pentium/p5 with:
    python3 -m unittest discover -s tb -p 'test_oracle_timer.py' -v

Quake's Sys_FloatTime latches channel 0 (OUT 43h,00h) and reads the count
LSB then MSB from port 40h. Intel 8254 data sheet (order 231164): the
Counter Latch Command freezes the count until both bytes are read; an
unlatched read returns the live count. The oracle's timing assumption is
8 retirements per PIT input clock, so ceil(countdown / 8) clocks remain,
where countdown starts at divisor * 8 on the retirement that writes the MSB
and drops by one before each later retirement. In mode 2 that is the count.
"""
import tempfile
import unittest
from pathlib import Path

from oracle import generate


def count_at(row, programmed, divisor=0x1000):
    countdown = divisor * 8 - (row - programmed)
    return -(-countdown // 8) & 0xffff


class PitReadbackTests(unittest.TestCase):
    def test_latched_and_live_counts(self):
        code = bytes.fromhex("b0 34 e6 43 b0 00 e6 40 b0 10 e6 40") + b"\x90" * 16 + \
            bytes.fromhex("b0 00 e6 43") + b"\x90" * 20 + \
            bytes.fromhex("e4 40 88 c4 e4 40 e4 40 e4 40 f4")
        rom = bytearray(0x10000)
        rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
        rom[0x100:0x100 + len(code)] = code
        with tempfile.TemporaryDirectory() as tmp:
            generate(bytes(rom), "pit", 0, 0xf0100 + len(code) - 1, timer=True,
                     instruction_budget=1000, output_dir=Path(tmp))
            rows = [[int(v, 16) for v in line.split()] for line in
                    (Path(tmp) / "pit.trace").read_text().splitlines()[1:]]
        outs = [(i, row[8], row[9]) for i, row in enumerate(rows) if row[7] == 2]
        self.assertEqual([(port, value) for _, port, value in outs],
                         [(0x43, 0x34), (0x40, 0x00), (0x40, 0x10), (0x43, 0x00)])
        programmed, latched_at = outs[2][0], outs[3][0]
        reads = [(i, row[9]) for i, row in enumerate(rows) if row[7] == 1 and row[8] == 0x40]
        self.assertEqual(len(reads), 4)
        latched = count_at(latched_at, programmed)
        self.assertEqual(latched, 0x0ffe)
        # The latched pair ignores the 20 retirements since the latch.
        self.assertEqual([value for _, value in reads[:2]], [latched & 0xff, latched >> 8])
        # Unlatched: each read sees the live count of its own retirement.
        (lsb_row, lsb), (msb_row, msb) = reads[2:]
        self.assertEqual(lsb, count_at(lsb_row, programmed) & 0xff)
        self.assertEqual(msb, count_at(msb_row, programmed) >> 8)
        self.assertNotEqual(count_at(lsb_row, programmed), latched)


if __name__ == "__main__":
    unittest.main()
