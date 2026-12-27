#!/usr/bin/env python3
"""Horizontal and vertical rates of the RTL card against published standards.

usage: check_timing.py ROM.bin LIBVGAW.so

The frequency comes from the card's clock-select and divider outputs through
vgadoc's 18800 crystal table (spec 5.3; an external input, not part of the
RTL); totals come from the CRTC values the ROM wrote. The expected rates are
the VGA, VESA 800x600 56 Hz and IBM 8514 interlaced 1024x768 standards.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cosim  # noqa: E402

CRYSTALS = {0: 50.175, 1: 56.644, 3: 44.900, 4: 44.900, 5: 50.175, 7: 36.000}
STANDARD = {0x03: ("VGA 720x400", 31.47, 70.1), 0x12: ("VGA 640x480", 31.47, 59.9),
            0x13: ("VGA 320x200", 31.47, 70.1), 0x54: ("VESA 800x600 56 Hz", 35.16, 56.2),
            0x61: ("640x400 70 Hz", 31.47, 70.1), 0x62: ("VGA 640x480", 31.47, 59.9),
            0x63: ("VESA 800x600 56 Hz", 35.16, 56.2),
            0x65: ("IBM 8514 1024x768 interlaced", 35.52, 86.96),
            0x67: ("IBM 8514 1024x768 interlaced", 35.52, 86.96)}


def main():
    rom = open(sys.argv[1], "rb").read()
    fails = []
    for mode, (name, khz, hz) in STANDARD.items():
        why, c = cosim.boot(rom, sys.argv[2], ["4=1600", "8=5000"])
        why = why if why != "ok" else c.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
        clock = c.lib.vgaw_clock(c.h)
        sel, div = (clock >> 2) & 7, (clock & 3) + 1
        r = lambda i: c.reg.get((0x3D4, i), 0)
        cell = 8 if c.reg.get((0x3C4, 1), 0) & 1 else 9
        if c.ati.get(0xB6, 0) & 0x18:
            cell = 16
        htotal = (r(0) + 5) * cell
        vtotal = (r(6) | (r(7) & 1) << 8 | (r(7) >> 5 & 1) << 9) + 2
        interlace = c.ati.get(0xB2, 0) & 1
        if r(0x17) & 4:
            vtotal *= 2
        fh = CRYSTALS[sel] / div / htotal * 1000
        fv = fh * 1000 / (vtotal / 2 if interlace else vtotal)
        ok = why == "ok" and abs(fh - khz) / khz < 0.02 and abs(fv - hz) / hz < 0.02
        print(f"{'PASS' if ok else 'FAIL'} mode {mode:02X}h clock {CRYSTALS[sel]}/{div} MHz: "
              f"{fh:.2f} kHz {fv:.2f} Hz (want {khz} / {hz}, {name})")
        if not ok:
            fails.append(mode)
    print(f"{'FAIL' if fails else 'PASS'}: {len(STANDARD) - len(fails)}/{len(STANDARD)} timing checks")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
