#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Extended-mode check: BIOS v4.03 mode sets for each monitor type against the
EGA Wonder Operation Manual (Edition 2.3, January 1988).

usage: check_modes.py ROM.bin

For each monitor setting, rom_run.py boots the ROM and sets every BIOS mode
listed below. The mode table the ROM selects (ATI 18h/19h) gives the
geometry, CRTC timing, misc output and sequencer values. Expected values come
from the manual:

* App. A Table A-2 monitor switches 5-7, read as 3C2h input bits 0-2 with
  bit 0 = SW5 and OFF = 1 (ASSUMPTION A10).
* App. E mode list: 23h/27h 132x25, 33h/37h 132x44, 51h 640x480, 52h 752x410,
  53h 800x560, 54h 800x600, 58h 640x462 text; 11h/12h 640x480;
  "**" modes run on MultiSync monitors only.
* Table 1: 132 columns on MultiSync, EGA, TTL mono and RGB; 752x410 on the
  25 kHz monitor, which does not list 132 columns. Section 2.8: 132x25 colour.
* App. F sync rates: EGA 21.8 kHz / 60 Hz, RGB 15.75 kHz / 60 Hz,
  TTL mono 18.432 kHz / 50 Hz.

Dot clocks are not documented. The rates use ASSUMPTION A11: misc clock
select 0 = 14.318 MHz, 1 = 48.771 MHz oscillator, 3 = 54.000 MHz oscillator
(the ROM writes 3 as misc 1 plus ATI 01h bit 6); sequencer register 1 bit 7
divides by 2, otherwise by 3 (clock 0: undivided). A11 was fitted on mode 23h
for the EGA and RGB monitors; every other rate row is an out-of-sample check.
Vertical lines are counted twice when CRTC 17h bit 2 is set (IBM EGA:
vertical counter clocked every second horizontal retrace).
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MODES = ["3", "7", "11", "12", "23", "27", "33", "37", "51", "52", "53", "54", "58"]
# Table A-2 switches 5,6,7 (True = ON) -> 3C2h bits 0-2 with OFF = 1
TABLE_A2 = {"MultiSync": (1, 0, 1), "EGA": (1, 0, 0), "RGB": (1, 1, 0),
            "TTL mono": (0, 1, 0), "25 kHz": (0, 0, 1)}


def monitor_value(sw):
    return sum((0 if on else 1) << i for i, on in enumerate(sw))


def timing(rom, ptr):
    t = rom[ptr:ptr + 64]
    c = t[10:35]
    dots = 8 if t[5] & 1 else 9
    sel = (t[9] >> 2) & 3
    clk = {0: 14.31818, 1: 48.771 / (2 if t[5] & 0x80 else 3),
           3: 54.0 / (2 if t[5] & 0x80 else 3)}.get(sel)
    vscale = 2 if c[0x17] & 0x04 else 1
    vde = ((c[0x12] | (c[7] >> 1 & 1) << 8) + 1) * vscale
    vt = ((c[6] | (c[7] & 1) << 8 | (c[7] >> 5 & 1) << 9) + 2) * vscale
    h = clk * 1e3 / ((c[0] + 2) * dots) if clk else None
    return {"cols": t[0], "rows": t[1] + 1, "char": t[2], "crtc_cols": c[1] + 1,
            "lines": vde, "h_khz": h, "v_hz": h * 1e3 / vt if h else None,
            "misc": t[9], "seq1": t[5]}


def run_monitor(rom_path, mon):
    args = [sys.executable, os.path.join(HERE, "rom_run.py"), rom_path, "--dips", "9",
            "--monitor", str(mon)] + sum([["--mode", m] for m in MODES], [])
    r = subprocess.run(args, capture_output=True, text=True)
    state = {}
    for line in r.stdout.splitlines():
        p = line.split()
        if p[0] == "mode" and p[2] == "DAT" and p[3] == "712":
            i, v = (int(x) for x in line.split("(")[1].split(")")[0].split(","))
            state.setdefault(p[1], {})[i] = v
    return state


def main():
    rom_path = sys.argv[1]
    rom = open(rom_path, "rb").read()
    fails = []

    def check(ok, what):
        print(("PASS " if ok else "FAIL ") + what)
        if not ok:
            fails.append(what)

    res = {}
    for name, sw in TABLE_A2.items():
        mon = monitor_value(sw)
        st = run_monitor(rom_path, mon)
        res[name] = {}
        for m in MODES:
            d = st.get(m, {})
            ptr = d.get(0x18, 0) << 8 | d.get(0x19, 0)
            res[name][m] = dict(timing(rom, ptr), ptr=ptr, ati0b=d.get(0x0B, 0))
        g = {m: res[name][m] for m in ("23", "33", "52", "53")}
        print(f"     {name} (3C2h bits 0-2 = {mon}): " + "  ".join(
            f"{m}h {v['cols']}x{v['rows']} {v['cols'] * 8}x{v['lines']}" for m, v in g.items()))
        check(all((v["ati0b"] >> 5) == mon for v in res[name].values()),
              f"{name}: ATI 0Bh bits 5-7 = {mon} after every mode set")
        check(all(v["cols"] == v["crtc_cols"] for v in res[name].values()),
              f"{name}: every selected table's column count equals CRTC 01h + 1")

    ms = res["MultiSync"]

    def geom(m, cols, w, h, rows=None):
        v = ms[m]
        ok = v["cols"] == cols and v["cols"] * 8 == w and h - v["char"] < v["lines"] <= h + 2
        if rows:
            ok = ok and v["rows"] == rows
        check(ok, f"MultiSync {m}h = {w}x{h}" + (f", {cols}x{rows}" if rows else "") +
              f" (got {v['cols'] * 8}x{v['lines']}, {v['cols']}x{v['rows']})")

    geom("23", 132, 1056, 350, 25)
    geom("33", 132, 1056, 352, 44)
    geom("11", 80, 640, 480)
    geom("12", 80, 640, 480)
    geom("51", 80, 640, 480, 34)
    geom("52", 94, 752, 410, 29)
    geom("53", 100, 800, 560, 40)
    geom("54", 100, 800, 600, 42)
    geom("58", 80, 640, 462, 33)
    check(ms["27"]["cols"] == 132 and ms["37"]["rows"] == 44, "MultiSync 27h/37h: mono 132x25 / 132x44")
    for name in ("EGA", "TTL mono"):
        r = res[name]
        check(r["23"]["cols"] == 132 and r["23"]["rows"] == 25 and r["33"]["rows"] == 44,
              f"{name}: 132x25 and 132x44 available")
        check(all(r[m]["cols"] != 100 for m in ("53", "54")),
              f"{name}: 800-pixel modes (MultiSync only) not set up")
    r = res["RGB"]
    check(r["23"]["cols"] == 132 and r["23"]["rows"] == 25 and r["23"]["lines"] <= 200,
          "RGB: 132x25 colour on a 200-line display")
    r = res["25 kHz"]
    check(r["52"]["cols"] == 94 and 406 <= r["52"]["lines"] <= 410, "25 kHz: 752x410 available")
    check(r["23"]["cols"] != 132, "25 kHz: no 132 columns (not listed in Table 1)")

    def rate(name, modes, hk, vhz, tol_h=0.01, tol_v=1.0):
        for m in modes:
            v = res[name][m]
            ok = v["h_khz"] and abs(v["h_khz"] - hk) <= hk * tol_h and abs(v["v_hz"] - vhz) <= tol_v
            check(ok, f"{name} {m}h: {v['h_khz']:.2f} kHz / {v['v_hz']:.1f} Hz vs manual "
                      f"{hk} kHz / {vhz} Hz")

    rate("EGA", ["3", "23", "33"], 21.8, 60)
    rate("RGB", ["23", "27"], 15.75, 60)
    rate("TTL mono", ["7", "23", "33"], 18.432, 50)
    v = res["25 kHz"]["52"]
    check(abs(v["h_khz"] - 25) <= 1.25, f"25 kHz 52h: {v['h_khz']:.2f} kHz (nominal 25 kHz, +-5%)")
    check(all(15 <= ms[m]["h_khz"] <= 31.5 for m in MODES),
          "MultiSync: every mode within 15-31.5 kHz (DOS Days: MultiSync range of the time)")

    print(f"{'FAIL' if fails else 'PASS'}: extended modes vs manual ({len(fails)} failures)")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
