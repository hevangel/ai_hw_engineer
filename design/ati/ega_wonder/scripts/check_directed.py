#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Directed SoftSense tests: small machine-code .COM programs run through
EGA Wonder BIOS v4.03 with the hardware trap rule (rom_run.py --trap-rule hw).

usage: check_directed.py ROM.bin WORKDIR

Expected values come from outside the ROM:
* IBM PC BIOS CGA mode-register values, mode 0-6: 2Ch 28h 2Dh 29h 2Ah 2Eh 1Eh.
* 8-bit ISA bus: OUT DX,AX reaches an 8-bit card as two byte cycles, AL to
  DX then AH to DX+1, inside one instruction, so both bytes are in the FIFO
  before the NMI. For 3D8h/3D9h this must give the same result as two byte
  OUTs. For 3D4h it does not: the NMI loop (4BFA) re-classifies the second
  entry of each pair by value (4C82: a 6845 value <= 18h is taken as an index
  write). The check compares the run with that static prediction.
* IBM CGA: mode-register bit 2 (colour burst off) changes only the composite
  output in text modes, so modes 0/1 and 2/3 look the same on an RGB/EGA
  monitor; an emulator need not switch between them. In 320x200 graphics the
  bit selects a different palette, so 4 -> 5 must switch.
* Hercules: 3B8h bit 1 (graphics) has no effect unless 3BFh bit 0 ("allow
  graphics") is set; 3B8h bit 3 is video enable.
* The ROM's own mode parameter tables, read from ROM.bin.
Each test also requires that the ROM never triggers a trap itself (no
SPURIOUS events under the hardware rule).
"""
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TABLES = {3: 0x06D4}                 # mode 3 parameter table in ROM v4.03
IBM_CGA_MODE_REG = [0x2C, 0x28, 0x2D, 0x29, 0x2A, 0x2E, 0x1E]


def out8(port, val):
    return bytes([0xBA, port & 0xFF, port >> 8, 0xB0, val, 0xEE])


def out16(port, ax):
    return bytes([0xBA, port & 0xFF, port >> 8, 0xB8, ax & 0xFF, ax >> 8, 0xEF])


END = b"\xcd\x20"


def run(rom, workdir, name, code, boot_mode="3"):
    com = os.path.join(workdir, name + ".com")
    log = os.path.join(workdir, name + ".log")
    with open(com, "wb") as f:
        f.write(code + END)
    cmd = [sys.executable, os.path.join(HERE, "rom_run.py"), rom, "--dips", "9",
           "--mode", boot_mode, "--com", com, "--trap", "--trap-rule", "hw",
           "--max", "80000000"]
    with open(log, "w") as f:
        r = subprocess.run(cmd, stdout=f, stderr=subprocess.PIPE, text=True)
    events = [l.split() for l in open(log) if l.startswith("prog ")]
    return events, r.stderr


def traps(events):
    """Per trap: port, value, ATI writes, CRTC writes (base, index, value)."""
    out = []
    for p in events:
        kind, port = p[1], int(p[2])
        if kind == "TRAP":
            out.append({"port": port, "value": int(p[3].strip("(,")), "ati": {}, "crtc": []})
        elif out and kind == "DAT":
            i, v = int(p[3].strip("(,")), int(p[4].strip(")"))
            if port == 0x2C8:
                out[-1]["ati"][i] = v
            elif port in (0x3D4, 0x3B4):
                out[-1]["crtc"].append((port, i, v))
    return out


VISIBLE = {0x3C4, 0x3CE, 0x3D4, 0x3B4}


def card_writes(events):
    """EGA register writes (sequencer, graphics, CRTC, attribute, misc output).

    ATI register traffic and the AT NMI re-enable (ports 61h/70h) are left
    out: their count depends on how many NMIs are taken, not on the result.
    """
    out = []
    for p in events:
        kind, port = p[1], int(p[2])
        if (kind == "DAT" and port in VISIBLE) or kind == "ATTR" or \
                (kind == "OUT" and port == 0x3C2):
            out.append(" ".join(p[1:-1]))
    return out


def main():
    rom_path, work = sys.argv[1], sys.argv[2]
    os.makedirs(work, exist_ok=True)
    rom = open(rom_path, "rb").read()
    fails = []

    def check(ok, what):
        print(("PASS " if ok else "FAIL ") + what)
        if not ok:
            fails.append(what)

    def no_spurious(ev, name):
        check(not any(p[1] == "SPURIOUS" for p in ev), f"{name}: ROM never traps itself")

    # 1. IBM CGA mode-register values select BIOS modes 0-6, then back to 3
    seq = IBM_CGA_MODE_REG + [0x29]
    ev, err = run(rom_path, work, "cga_modes", b"".join(out8(0x3D8, v) for v in seq))
    no_spurious(ev, "cga_modes")
    got = []
    mode = 3
    for t in traps(ev):
        mode = t["ati"].get(0x1A, mode)
        got.append(mode)
    want = [0, 0, 2, 2, 4, 5, 6, 3]   # 0/1 and 2/3 are RGB-identical (see top)
    print(f"     3D8h writes {' '.join('%02X' % v for v in seq)} -> BIOS modes {got}")
    check(got == want, f"IBM CGA mode-register values give BIOS modes {want}")
    check(len(got) == len(seq), f"all {len(seq)} mode-register writes trapped and handled")

    # 2. 6845 word OUT == byte pair (CRTC 01h timing, 0Eh/0Fh cursor address)
    pairs = [(0x01, 0x50), (0x0E, 0x12), (0x0F, 0x34), (0x0A, 0x06)]
    ev_w, _ = run(rom_path, work, "crtc_word",
                  b"".join(out16(0x3D4, v << 8 | i) for i, v in pairs))
    ev_b, _ = run(rom_path, work, "crtc_byte",
                  b"".join(out8(0x3D4, i) + out8(0x3D5, v) for i, v in pairs))
    no_spurious(ev_w, "crtc_word")
    crtc_w = [(i, v) for t in traps(ev_w) for _, i, v in t["crtc"]]
    crtc_b = [(i, v) for t in traps(ev_b) for _, i, v in t["crtc"]]
    predicted = [(i, v) for i, v in crtc_b if dict(pairs)[i] > 0x18]   # 4C82 rule
    print("     word OUT CRTC writes:", " ".join(f"{i:02X}={v:02X}" for i, v in crtc_w),
          "| predicted from 4C82:", " ".join(f"{i:02X}={v:02X}" for i, v in predicted))
    check(crtc_w == predicted, "word OUT to 3D4h: data <= 18h is lost (second FIFO entry "
                               "re-classified as an index), data > 18h is replayed")
    crtc = [(i, v) for t in traps(ev_b) for _, i, v in t["crtc"]]
    t3 = rom[TABLES[3]:TABLES[3] + 64]
    want = [(0x01, t3[0x0A + 0x01]), (0x0E, 0x12), (0x0F, 0x34), (0x0A, t3[0x0A + 0x0A])]
    print("     EGA CRTC writes:", " ".join(f"{i:02X}={v:02X}" for i, v in crtc))
    check(crtc == want, "timing/cursor-shape registers come from the mode 3 table, "
                        "cursor address 0Eh/0Fh passes through")
    check(len([t for t in traps(ev_w)]) == 8, "each word OUT is trapped as two FIFO entries")

    # 3. Mode register word OUT: 3D8h then 3D9h in one OUT DX,AX
    ev_w, _ = run(rom_path, work, "mode_word", out16(0x3D8, 0x30 << 8 | 0x0A))
    ev_b, _ = run(rom_path, work, "mode_byte", out8(0x3D8, 0x0A) + out8(0x3D9, 0x30))
    no_spurious(ev_w, "mode_word")
    check(card_writes(ev_w) == card_writes(ev_b),
          "word OUT 3D8h/3D9h gives the same card writes as two byte OUTs")

    # 4. Hercules graphics sequence from mono text (Hercules GB102 programming)
    herc_gfx = [0x35, 0x2D, 0x2E, 0x07, 0x5B, 0x02, 0x57, 0x57, 0x02, 0x03, 0x00, 0x00]
    herc_txt = [0x61, 0x50, 0x52, 0x0F, 0x19, 0x06, 0x19, 0x19, 0x02, 0x0D, 0x0B, 0x0C]
    # 4a. without "allow graphics" the graphics bit must be ignored
    ev, _ = run(rom_path, work, "herc_locked", out8(0x3B8, 0x0A), boot_mode="7")
    no_spurious(ev, "herc_locked")
    t = next((t for t in traps(ev) if t["port"] == 0x3B8), None)
    check(t is not None and t["ati"].get(0x1A, 7) == 7,
          "Hercules 3B8h=0Ah without 3BFh bit 0 stays in BIOS mode 7")
    # 4b. full sequence: allow graphics, graphics CRTC, video on, back to text
    code = out8(0x3BF, 0x03) + out8(0x3B8, 0x02)
    code += b"".join(out8(0x3B4, i) + out8(0x3B5, v) for i, v in enumerate(herc_gfx))
    code += out8(0x3B8, 0x0A) + out8(0x3B8, 0x20)
    code += b"".join(out8(0x3B4, i) + out8(0x3B5, v) for i, v in enumerate(herc_txt))
    code += out8(0x3B8, 0x28)
    ev, err = run(rom_path, work, "hercules", code, boot_mode="7")
    no_spurious(ev, "hercules")
    ts = traps(ev)
    modes = [(f"{t['port']:03X}={t['value']:02X}", t["ati"].get(0x1A)) for t in ts
             if t["port"] == 0x3B8]
    print("     3B8h writes -> ATI 1Ah:", modes)
    g = next((t for t in ts if t["port"] == 0x3B8 and t["value"] == 0x0A), None)
    t3bf = next((t for t in ts if t["port"] == 0x3BF), None)
    check(t3bf is not None and t3bf["ati"].get(0x03, 0) & 0x03 == 0x03,
          "3BFh=03h is stored in ATI 03h bits 0-1")
    check(g is not None and g["ati"].get(0x1A, 7) != 7,
          "Hercules 3B8h=0Ah (graphics, video on) leaves BIOS text mode 7")
    check(all(t["ati"].get(0x1A) is None for t in ts
              if t["port"] == 0x3B8 and not t["value"] & 0x08),
          "3B8h writes with video off (02h, 20h) do not switch modes")
    if g:
        ptr = (g["ati"].get(0x18, 0) << 8) | g["ati"].get(0x19, 0)
        tb = rom[ptr:ptr + 64]
        print(f"     BIOS mode {g['ati'].get(0x1A, 0):02X}h, table {ptr:04X}h: {tb[0]} cols, "
              f"{tb[1] + 1} rows, char {tb[2]}, CRTC {tb[10:22].hex(' ')}")
        crtc = {i: v for _, i, v in g["crtc"]}
        check(ptr and all(crtc.get(i) == tb[0x0A + i] for i in range(0x0A)),
              "graphics-mode CRTC 00h-09h loaded from that table")
    tx = next((t for t in ts if t["port"] == 0x3B8 and t["value"] == 0x28), None)
    check(tx is not None and tx["ati"].get(0x1A) == 7, "Hercules 3B8h=28h returns to BIOS mode 7")

    print(f"{'FAIL' if fails else 'PASS'}: directed SoftSense tests ({len(fails)} failures)")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
