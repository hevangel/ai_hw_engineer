#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Ask each 28800 BIOS which modes it has, the way ATI's VVESA.COM does:
INT 10h AX=12mm BX=5506h BP=FFFFh returns ES:BP of mode mm's parameter table,
or leaves BP = FFFFh.

usage: query_modes.py WORK_DIR
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import trace28800 as s  # noqa: E402
from unicorn.x86_const import UC_X86_REG_BP  # noqa: E402

ROMS = {"Charger": "bios.lo32", "XL": "ATI_VGAWonder_XL.lo32",
        "XL Plus": "VGAWonder1024D_XL_Plus_VGABIOS_U19.lo32"}


def query(card, mode):
    code = bytes([0xB8, mode, 0x12, 0xBB, 0x06, 0x55, 0xBD, 0xFF, 0xFF, 0xCD, 0x10])
    why = card.call(code)
    bp = card.mu.reg_read(UC_X86_REG_BP)
    return why == "ok" and bp != 0xFFFF


def main():
    for name, file in ROMS.items():
        rom = open(os.path.join(sys.argv[1], "inputs", file), "rb").read()
        for mem in (256, 512, 1024):
            _, card = s.run_mode(rom, 3, mem)
            got = [f"{m:02X}" for m in range(0x14, 0x80) if query(card, m)]
            print(f"{name:8} {mem:4} KB: {' '.join(got)}")


if __name__ == "__main__":
    main()
