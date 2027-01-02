#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Set each ATI mode with three 28800 BIOS images on the 18800 register stub.

usage: sweep_modes.py WORK_DIR   (after get_inputs.py)

This is a survey, not a check. The stub is design/ati/vga_wonder's: registers
read back what was written, and it models neither ROM paging nor 28800
memory sizing. A mode is listed when the BIOS records it as the current mode.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "vga_wonder", "scripts"))
import trace_rom as t  # noqa: E402

ROMS = {"Charger": "bios.lo32", "XL": "ATI_VGAWonder_XL.lo32",
        "XL Plus": "VGAWonder1024D_XL_Plus_VGABIOS_U19.lo32"}


def main():
    for name, file in ROMS.items():
        rom = open(os.path.join(sys.argv[1], "inputs", file), "rb").read()
        print(f"== {name} (revision byte {chr(rom[0x43])})")
        for mode in [0x23, 0x27, 0x33, 0x37] + list(range(0x50, 0x70)):
            why, c = t.run_mode(rom, mode, word=["4=1600", "8=5000"])
            if why != "ok":
                print(f"{mode:02X}h: {why}")
            elif c.mu.mem_read(0x449, 1)[0] == mode:
                g = lambda i: c.reg.get((0x3D4, i), 0)
                print(f"{mode:02X}h: hde {(g(1) + 1) * 8} vde {t.vertical(c)} "
                      f"ofs {g(0x13):02X} 17h {g(0x17):02X} "
                      + " ".join(f"{i:02X}={c.ati.get(i, 0):02X}" for i in (0xB0, 0xB6, 0xBE)))


if __name__ == "__main__":
    main()
