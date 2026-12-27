#!/usr/bin/env python3
"""Software regression against MAME as an independent full-machine oracle.

1. The diagnostic cartridge: screen, VRAM and work RAM exact at checkpoints
   covering every VDP mode, sprite size and flag, VRAM read-back, joypads and
   PAUSE; the two tones it leaves playing match MAME's audio output.
2. Three freely licensed Mojon Twins games with a scripted joypad: every
   checkpoint screen is pixel-exact with a MAME frame within a few frames
   (the CPU timing model is instruction-level, not cycle-exact).
"""
import cmath
import json
import math
import sys
import tempfile
import wave
from pathlib import Path

import oracle

ROMS = oracle.SYSTEM / "work/roms"
SKEW = 4                # frames of timing tolerance for moving gameplay
VRAM_LIMIT = 64         # differing VRAM bytes tolerated in gameplay
failures = []


def check(ok, message):
    if not ok:
        failures.append(message)
        print("FAIL:", message)


def magnitude(samples, rate, freq):
    """Single-bin DFT magnitude of the signal with its mean removed."""
    mean = sum(samples) / len(samples)
    step = cmath.exp(-2j * math.pi * freq / rate)
    phase, total = 1 + 0j, 0j
    for sample in samples:
        total += (sample - mean) * phase
        phase *= step
    return abs(total) / len(samples)


def peak(samples, rate, low, high):
    return max(range(low, high), key=lambda f: magnitude(samples, rate, f))


def diagnostic():
    cart = ROMS / "diagnostic.sg"
    checks = [30, 60, 90, 150, 210, 240, 270, 330, 345, 390, 450, 480, 540, 570, 600]
    pads = {520: 1 | 16, 540: 64, 545: 0, 570: 6}
    rtl = oracle.run_rtl(cart, checks, pads)
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / "mame.wav"
        mame = oracle.run_mame(cart, checks, pads, wav=wav)
        with wave.open(str(wav)) as handle:
            rate, channels = handle.getframerate(), handle.getnchannels()
            frames = handle.readframes(handle.getnframes())
    pages = []
    for frame, (screen, vram, ram) in oracle.compare(rtl, mame).items():
        check((screen, vram, ram) == (0, 0, 0),
              f"diagnostic frame {frame}: {screen} pixels, {vram} VRAM, {ram} RAM bytes differ")
        pages.append(rtl[frame][2][0])
    check(sorted(set(pages)) == list(range(1, 12)), f"diagnostic pages seen: {sorted(set(pages))}")
    last = rtl[600][2]
    check(last[4] == 1, f"PAUSE raised {last[4]} NMIs, expected 1")
    check(tuple(last[5:7]) == (0xF9, 0xFF), f"joypad ports read {last[5]:02x} {last[6]:02x}")
    print(f"diagnostic: {len(checks)} checkpoints, {len(set(pages))} pages compared")

    # Audio: one second after frame 480 in each simulator.
    step = 2 * channels
    mame_audio = [int.from_bytes(frames[i:i + 2], "little", signed=True)
                  for i in range(8 * rate * step, 9 * rate * step, step)]
    sim = oracle.Rtl(cart)
    sim.command("FRAMES 480")
    sim.command("AUDIO")
    sim.command("FRAMES 60")
    rtl_audio = list(bytes.fromhex(sim.command("AUDIO")["audio"]))
    sim.close()
    rtl_rate = 10_738_635 / 240
    ratios = []
    for name, samples, sample_rate in (("RTL", rtl_audio, rtl_rate), ("MAME", mame_audio, rate)):
        low, high = peak(samples, sample_rate, 380, 500), peak(samples, sample_rate, 740, 860)
        ratios.append(20 * math.log10(magnitude(samples, sample_rate, high)
                                      / magnitude(samples, sample_rate, low)))
        print(f"  {name} audio: tones at {low} Hz and {high} Hz, {ratios[-1]:.1f} dB apart")
        check(abs(low - 440) <= 3 and abs(high - 799) <= 3, f"{name} tone frequencies {low}, {high}")
    check(abs(ratios[0] - ratios[1]) <= 1.0, f"tone level difference {ratios}")


GAMES = {
    # name: (checkpoints, {frame: joypad mask})
    "cheril_perils": ([120, 480, 720, 900, 1200], {500: 16, 510: 0, 780: 8, 840: 24, 860: 8, 1000: 4}),
    "super_uwol": ([120, 480, 720, 900, 1200], {500: 16, 510: 0, 780: 8, 840: 24, 860: 8, 1000: 4}),
    "jet_paco": ([120, 480, 720, 900, 1200], {500: 16, 510: 0, 780: 8, 840: 24, 860: 8, 1000: 4}),
}


def games():
    for name, (checks, pads) in GAMES.items():
        cart = ROMS / f"{name}.sg"
        rtl = oracle.run_rtl(cart, checks, pads)
        window = [f + d for f in checks for d in range(-SKEW, SKEW + 1)]
        mame = oracle.run_mame(cart, window, pads)
        for frame in checks:
            screen, vram, _ = rtl[frame]
            scores = [(oracle.screen_mismatches(screen, mame[frame + d][0]),
                       sum(a != b for a, b in zip(vram, mame[frame + d][1])), abs(d), d)
                      for d in range(-SKEW, SKEW + 1)]
            pixels, bytes_off, _, skew = min(scores)
            check(pixels == 0, f"{name} frame {frame}: {pixels} pixels differ at best")
            check(bytes_off <= VRAM_LIMIT, f"{name} frame {frame}: {bytes_off} VRAM bytes differ")
            print(f"{name} frame {frame}: screen {pixels}, VRAM {bytes_off}, MAME skew {skew:+d}")
        check(len({rtl[f][0] for f in checks}) >= 3, f"{name}: screen did not progress")


def main():
    diagnostic()
    games()
    if failures:
        sys.exit(f"{len(failures)} failure(s)")
    print("PASS: SG-1000 software regression")


if __name__ == "__main__":
    main()
