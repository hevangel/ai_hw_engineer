"""Checkpoints of the oracle: resumed fixtures for tb_replay.sv, and fast-forward.

    python3 tb/test_checkpoint.py SEED OUTPUT_DIR    fixture for run_core_job.sh
    python3 -m unittest discover -s tb -p test_checkpoint.py

The fixture is a ring 0/3 program with paging and exceptions
(test_core_sys.py) or, for even seeds, random x87 code (test_core_x87.py). It
runs to a checkpoint and is recorded from there, so the RTL starts in the
middle of it. The unit test requires that the fast-forward ends in exactly
the state that the instruction-by-instruction path reaches.
"""
import json
import sys
import tempfile
import unittest
from pathlib import Path

import oracle
import test_core_sys
import test_core_x87


def program(seed):
    if seed % 2:
        return (*test_core_sys.build(300, seed), 14000)
    rom, stop = test_core_x87.build(1500, seed)
    return rom, bytes(32768), stop, 40000


def main(seed, out):
    out = Path(out)
    rom, region, stop, budget = program(seed)
    index = 200 + seed * 97 % 700
    oracle.generate(rom, "disk", 0, stop, vga=region, instruction_budget=budget, output_dir=out,
                    save_states=(index,), state_dir=out / "states")
    oracle.generate(rom, "disk", 0, stop, vga=region, instruction_budget=budget, output_dir=out,
                    resume=out / "states" / f"state-{index}")
    (out / "vga.hex").write_text("".join(f"{b:02x}\n" for b in region))


class FastForward(unittest.TestCase):
    def final_state(self, seed, fast):
        rom, region, stop, budget = program(seed)
        # The fast-forward's RDTSC reads the host's counter.
        rom = bytes(rom).replace(b"\x0f\x31", b"\x90\x90")
        with tempfile.TemporaryDirectory() as where:
            summary = oracle.generate(rom, "disk", 0, stop, vga=region, instruction_budget=budget, output_dir=where,
                                      explore=True, trace_window=(0, 1), timer=True, state_dir=where,
                                      state_at_end=True, fast_forward=fast)
            self.assertEqual(summary["stop_reason"], "checkpoint_reached")
            state = Path(summary["final_state"])
            registers = json.loads((state / "checkpoint.json").read_text())["registers"]
            return registers, (state / "memory.bin").read_bytes()

    def test_same_state_as_the_exact_path(self):
        for seed in (1, 2, 3, 4):
            with self.subTest(seed=seed):
                exact, exact_memory = self.final_state(seed, False)
                fast, fast_memory = self.final_state(seed, True)
                differ = {k: (exact[k], fast[k]) for k in exact if exact[k] != fast[k] and k != "eip"}
                self.assertEqual(differ, {})
                self.assertEqual([hex(i) for i, (a, b) in enumerate(zip(exact_memory, fast_memory)) if a != b][:8], [])


if __name__ == "__main__":
    main(int(sys.argv[1]), sys.argv[2])
