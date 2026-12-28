#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""ATI's DOS utilities on the 28800 RTL card (checks of the 18800's check_dos.py).

usage: check_dos.py WORK_DIR   (after get_inputs.py, get_tools.py, build_cosim.sh)
"""
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
W = os.path.join(HERE, "..", "..", "vga_wonder", "scripts")
sys.path.insert(0, HERE)
sys.path.append(W)
import cosim_plus as cp  # noqa: E402
import dos  # noqa: E402

spec = importlib.util.spec_from_file_location("check_dos_18800", os.path.join(W, "check_dos.py"))
base = importlib.util.module_from_spec(spec)
spec.loader.exec_module(base)


class DosCard(dos.Dos, cp.PlusCard):
    pass


def main():
    work = os.path.abspath(sys.argv[1])
    cp.PlusCard = DosCard                        # cosim_plus.boot builds this class

    def boot():
        return cp.boot(work, "bios.lo32")[1]

    # 105h (1024x768x256) is not offered: the Charger BIOS has no mode 64h
    base.run(boot, os.path.join(work, "inputs", "tools"),
             ((0x100, 640, 400), (0x101, 640, 480), (0x103, 800, 600)))
    base.finish()


if __name__ == "__main__":
    main()
