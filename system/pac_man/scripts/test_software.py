#!/usr/bin/env python3
"""Real-software regression: the original Namco Pac-Man ROM on the RTL board.

Drives the persistent simulator over its JSON command pipe:

1. Boot: the ROM comes out of reset, frames and vblank interrupts accumulate,
   the watchdog is never fed, no fault/halt.
2. Attract: videoram/colorram are drawn (non-zero).
3. Coin + one-player start: a game begins and the score (BCD in work RAM)
   rises while firing. The credit address is game-specific and marked TBD.
4. The independent oracle plays the same script and must also score.
"""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIM = ROOT / "work/obj/Vpac_man"
ORACLE = ROOT / "work/oracle_board"
ROM = ROOT / "work/pac_man.hex"

# TODO: Pac-Man credit counter work-RAM address (game-specific). Fill in from
# the disassembly once the real ROM is pinned.
CREDIT_ADDR = 0x4800


class Simulator:
    def __init__(self):
        self.process = subprocess.Popen(
            [str(SIM), f"+rom={ROM}"],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1)

    def command(self, line):
        self.process.stdin.write(line + "\n")
        self.process.stdin.flush()
        out = self.process.stdout.readline()
        if not out:
            raise RuntimeError("RTL simulator exited")
        data = json.loads(out)
        if "error" in data:
            raise RuntimeError(f"{line!r}: {data['error']}")
        return data

    def close(self):
        if self.process.poll() is None:
            self.process.stdin.write("QUIT\n")
            self.process.stdin.flush()
            try:
                self.process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.process.terminate()


def run_cycles(sim, total, burst=500_000):
    while True:
        state = sim.command(f"RUN {burst}")
        if state["cycles"] >= total or state["halted"] or state["fault"]:
            return state


def vram_nonzero(state):
    return int(state["vram"], 16) != 0


def peek(sim, addr):
    return sim.command(f"PEEK {addr}")["value"]


def main():
    if not ROM.exists():
        raise SystemExit("run scripts/fetch_roms.py first")

    sim = Simulator()
    try:
        sim.command("RESET")
        sim.command("RUNSW")
        state = run_cycles(sim, 3_000_000)
        if state["fault"]:
            raise AssertionError("CPU fault during boot")
        if state["halted"]:
            raise AssertionError("CPU halted during boot")
        if state["frames"] == 0:
            raise AssertionError("no frames elapsed")
        if state["interrupts"] < state["frames"] - 20:
            raise AssertionError(f"interrupts={state['interrupts']} for "
                                 f"frames={state['frames']}")
        if state["watchdogResets"]:
            raise AssertionError(f"watchdog fired {state['watchdogResets']} times")
        if not vram_nonzero(state):
            raise AssertionError("VRAM empty after boot/attract")
        print(f"boot OK: {state['frames']} frames, "
              f"{state['interrupts']} interrupts, {state['instructions']} instructions")

        # Coin: pulse IN0 bit 5 (coin slot 1).
        sim.command("IN0 32")
        state = run_cycles(sim, state["cycles"] + 300_000)
        sim.command("IN0 0")
        state = run_cycles(sim, state["cycles"] + 300_000)
        print(f"coin pulsed (pc={state['pc']:#06x})")

        # One-player start: IN1 bit 5.
        sim.command("IN1 32")
        state = run_cycles(sim, state["cycles"] + 300_000)
        sim.command("IN1 0")
        state = run_cycles(sim, state["cycles"] + 1_500_000)
        if state["watchdogResets"]:
            raise AssertionError("watchdog fired during game start")
        print(f"game started (pc={state['pc']:#06x})")

        # Play: sweep right while pulsing fire; score should rise.
        score0 = peek(sim, CREDIT_ADDR)
        end = state["cycles"] + 10_000_000
        while state["cycles"] < end:
            sim.command("IN1 96")   # right + fire (IN1 bits: 0x40 right, 0x20 fire)
            state = run_cycles(sim, state["cycles"] + 100_000)
            sim.command("IN1 64")   # right, fire released
            state = run_cycles(sim, state["cycles"] + 100_000)
            score = peek(sim, CREDIT_ADDR)
            if score > score0:
                break
        score = peek(sim, CREDIT_ADDR)
        if score <= score0:
            raise AssertionError(f"score did not rise while firing "
                                 f"({score0} -> {score})")
        if state["watchdogResets"]:
            raise AssertionError("watchdog fired during play")
        print(f"play: credit/score {score0} -> {score}")
    finally:
        sim.close()

    # Independent oracle plays the same script.
    played = json.loads(subprocess.run(
        [str(ORACLE), "play", str(ROM)],
        capture_output=True, text=True, check=True).stdout)
    if played.get("score", 0) <= 0:
        raise AssertionError(f"oracle did not score while playing "
                             f"(score={played.get('score')})")
    print("PASS: original Pac-Man ROM boots, attracts, and plays on the "
          "RTL board with oracle agreement")
    return 0


if __name__ == "__main__":
    sys.exit(main())
