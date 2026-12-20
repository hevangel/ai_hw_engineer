#!/usr/bin/env python3
"""Cold-boot XT 5160 with IBM_XT_640K=1, verify 640 KiB + 8087 BDA, and save checkpoint."""
import os
import shutil
from pathlib import Path

from xt_console import ROOT, Console


def main():
    private = ROOT / "work/boot-640k-hd.img"
    shutil.copyfile(ROOT / "work/harddisk.img", private)
    ckpt = ROOT / "work/pre_hd_640k.save"

    os.environ["IBM_XT_640K"] = "1"
    os.environ["IBM_XT_DISK"] = str(private)
    os.environ["IBM_XT_CHECKPOINT"] = str(ckpt)
    os.environ.pop("IBM_XT_RESUME", None)

    c = Console("boot_640k_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 600_000_000, "XT 640K cold boot to DOS")
        equipment = c.cmd("PEEK 1040 2")["data"]
        assert equipment[0] & 2, f"8087 equipment bit missing: {equipment}"
        ram_kb = c.cmd("PEEK 1043 2")["data"]
        assert ram_kb == [128, 2], f"Expected 640 KiB [128, 2] (0x0280), got {ram_kb}"
        print(f"PASS 640K cold boot at {c.state['cycles']} clocks; BDA RAM={ram_kb} (640 KiB), checkpoint={ckpt}")
    finally:
        c.close()


if __name__ == "__main__":
    main()
