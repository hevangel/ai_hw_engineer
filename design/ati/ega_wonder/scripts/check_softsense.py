#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""SoftSense regression: ATI GSDEMO1.COM (1986) through EGA Wonder BIOS v4.03.

usage: check_softsense.py ROM.bin GSDEMO1.COM [LOG [SMS.COM]]

Runs rom_run.py --trap (BIOS init, INT 19h boot, mode 3, then GSDEMO1 on the
60 Hz colour path) and checks what the BIOS NMI handler does with the CGA
writes it is handed. Expected values come from outside the run:

* the ROM's own mode parameter tables (read from ROM.bin by offset), and
* IBM CGA semantics: mode register 0Ah = BIOS mode 4 (320x200 graphics,
  colour, video on), 2Dh = BIOS mode 2 (80x25 text, burst off, blink);
  colour select 30h = palette 1 (cyan/magenta/white) intensified,
  background 0, which the EGA BIOS mode-4 palette encodes as 13h/15h/17h.

With SMS.COM (ATI's EGA Wonder mode switcher v2.07) it also runs
`SMS ENAB` and `SMS DISAB` before GSDEMO1, with the hardware trap rule.
Expected from the EGA Wonder manual (App. A, SW8): with enhanced features
disabled the card is "identical to the IBM EGA", so GSDEMO1's CGA CRTC
values must reach the EGA CRTC unchanged and nothing is trapped.

The trap stub inside rom_run.py is an assumption (spec 5.8/5.9): a pass
shows the ROM, the stub and CGA semantics agree, not that the gate array
works this way.
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TABLES = {2: 0x0694, 3: 0x06D4, 4: 0x0254}     # 64-byte EGA parameter tables


def parse(log):
    traps = []
    cur = None
    for line in open(log):
        if not line.startswith("prog "):
            continue
        p = line.split()
        kind, port = p[1], int(p[2])
        if kind == "TRAP":
            cur = {"port": port, "value": int(p[3].strip("(,")), "ati": {}, "crtc": [],
                   "attr": {}}
            traps.append(cur)
        elif cur is None or kind == "NMI":
            continue
        elif kind == "DAT":
            i, v = int(p[3].strip("(,")), int(p[4].strip(")"))
            if port == 0x2C8:
                cur["ati"][i] = v
            elif port == 0x3D4:
                cur["crtc"].append((i, v))
        elif kind == "ATTR":
            cur["attr"][int(p[3].strip("(,"))] = int(p[4].strip(")"))
    return traps


def main():
    rom_path, prog = sys.argv[1], sys.argv[2]
    log = sys.argv[3] if len(sys.argv) > 3 else "softsense.log"
    rom = open(rom_path, "rb").read()
    cmd = [sys.executable, os.path.join(HERE, "rom_run.py"), rom_path, "--dips", "9",
           "--mode", "3", "--com", prog, "--trap", "--keys", r"\r\r\r\r\r\r",
           "--max", "60000000"]
    with open(log, "w") as f:
        r = subprocess.run(cmd, stdout=f, stderr=subprocess.PIPE, text=True)
    print(r.stderr.strip())
    traps = parse(log)
    fails = []

    def check(ok, what):
        print(("PASS " if ok else "FAIL ") + what)
        if not ok:
            fails.append(what)

    check(len(traps) == 76, f"76 trapped CGA writes (got {len(traps)})")
    check("prog: int 21h AH=00" in r.stderr, "GSDEMO1 runs to its normal exit")

    # 1. every trapped CRTC data write becomes the current mode's EGA value
    mode, index, n = 3, None, 0
    for t in traps:
        mode = t["ati"].get(0x1A, mode)
        if t["port"] == 0x3D4:
            index = t["value"]
        elif t["port"] == 0x3D5 and index is not None and index < 0x10:
            want = rom[TABLES[mode] + 0x0A + index]
            got = [v for i, v in t["crtc"] if i == index]
            if got != [want]:
                fails.append(f"CRTC {index:02X} in mode {mode}: wrote {got}, table {want:02X}")
            n += 1
    check(n == 32 and not any(f.startswith("CRTC") for f in fails),
          f"{n} trapped 6845 data writes replaced by the mode table value")

    # 2. mode register 0Ah -> full BIOS mode 4 set
    t = next((t for t in traps if t["port"] == 0x3D8 and t["value"] == 0x0A), None)
    check(t is not None and t["ati"].get(0x1A) == 4, "3D8h=0Ah selects BIOS mode 4 (ATI 1Ah)")
    if t:
        ptr = (t["ati"].get(0x18, 0) << 8) | t["ati"].get(0x19, 0)
        check(ptr == TABLES[4], f"ATI 18h/19h = {ptr:04X}h, the mode 4 table")
        crtc = dict(t["crtc"])
        bad = [i for i in range(0x19) if i not in (0x0A, 0x0B)
               and crtc.get(i) != rom[TABLES[4] + 0x0A + i]]
        check(not bad, "CRTC 00h-18h (cursor shape excluded) loaded from the mode 4 table")

    # 3. colour select 30h -> palette 1 intensified, black background
    t = next((t for t in traps if t["port"] == 0x3D9 and t["value"] == 0x30), None)
    a = t["attr"] if t else {}
    check([a.get(i) for i in (0, 1, 2, 3, 0x11)] == [0x00, 0x13, 0x15, 0x17, 0x00],
          "3D9h=30h -> attribute 0-3 = 00 13 15 17, overscan 00")

    # 4. mode register 2Dh from mode 4 -> BIOS mode 2
    t = next((t for t in traps if t["port"] == 0x3D8 and t["value"] == 0x2D
              and 0x1A in t["ati"]), None)
    check(t is not None and t["ati"][0x1A] == 2, "3D8h=2Dh switches mode 4 -> BIOS mode 2")

    # 5. SMS ENAB / DISAB, then GSDEMO1 (hardware trap rule)
    if len(sys.argv) > 4:
        sms = sys.argv[4]
        cga = [0x70, 0x50, 0x58, 0x0A, 0x40, 0x06, 0x32, 0x38, 0x02, 0x03, 0x06, 0x07]
        for kw in ("enab", "disab"):
            clog = f"{log}.{kw}"
            cmd = [sys.executable, os.path.join(HERE, "rom_run.py"), rom_path, "--dips", "9",
                   "--mode", "3", "--com", sms, f"--arg={kw}", "--arg=-nonresident",
                   "--then", prog, "--trap", "--trap-rule", "hw",
                   "--keys", r"\r\r\r\r\r\r", "--max", "80000000"]
            with open(clog, "w") as f:
                rr = subprocess.run(cmd, stdout=f, stderr=subprocess.PIPE, text=True)
            ev = [l.split() for l in open(clog) if l.startswith("prog1 ")]
            ntrap = sum(1 for p in ev if p[1] == "TRAP")
            direct = [int(p[4].strip(")")) for p in ev if p[1] == "DAT" and p[2] == "980"
                      and p[3].strip("(,").isdigit() and int(p[3].strip("(,")) < 12
                      and not p[-1].startswith("c000:")]
            spur = sum(1 for p in ev if p[1] == "SPURIOUS")
            ok_exit = "prog1: int 21h AH=00" in rr.stderr
            if kw == "enab":
                check(ok_exit and ntrap == 76 and not direct and not spur,
                      f"SMS ENAB then GSDEMO1: 76 traps, no direct CRTC writes (got {ntrap}, "
                      f"{len(direct)})")
            else:
                check(ok_exit and ntrap == 0 and direct[:12] == cga and not spur,
                      f"SMS DISAB then GSDEMO1: no traps, CGA CRTC values reach the EGA "
                      f"unchanged (got {ntrap} traps, {' '.join('%02X' % v for v in direct[:12])})")

    print(f"{'FAIL' if fails else 'PASS'}: SoftSense GSDEMO1 regression ({len(fails)} failures)")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
