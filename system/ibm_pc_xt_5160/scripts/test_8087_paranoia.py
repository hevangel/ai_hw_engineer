#!/usr/bin/env python3
"""Step 2: Run Kahan's Paranoia (16-bit 8086 + hardware 8087) on stock 256 KiB XT 5160."""
import json
import os
import shutil
from pathlib import Path

from inject_fat12 import Fat12Image, build_floppy_180k
from xt_console import ROOT, Console


def main():
    exe_path = ROOT / "work/PARANOIA.EXE"
    if not exe_path.exists():
        raise FileNotFoundError(f"Missing {exe_path}; compile paranoia.c first")

    keys_txt = b"\r\n" * 120
    floppy_bytes = build_floppy_180k(
        ROOT / "work/reference/pcdos200.img",
        {"PARANOIA.EXE": exe_path.read_bytes(), "KEYS.TXT": keys_txt},
    )
    floppy_path = ROOT / "work/paranoia-a.img"
    floppy_path.write_bytes(floppy_bytes)

    private = ROOT / "work/test-paranoia-hd.img"
    shutil.copyfile(ROOT / "work/harddisk.img", private)

    os.environ.pop("IBM_XT_640K", None)
    os.environ["IBM_XT_DISK"] = str(private)
    ckpt = ROOT / "work/pre_hd_256k.save"
    if ckpt.exists():
        os.environ["IBM_XT_RESUME"] = str(ckpt)
    else:
        os.environ.pop("IBM_XT_RESUME", None)

    c = Console("paranoia_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 200_000_000, "XT 256K boot to DOS")
        equipment = c.cmd("PEEK 1040 2")["data"]
        assert equipment[0] & 2, f"8087 equipment bit missing: {equipment}"
        ram_kb = c.cmd("PEEK 1043 2")["data"]
        assert ram_kb == [0, 1], f"Expected stock 256 KiB [0, 1], got {ram_kb}"

        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and t.rstrip().endswith("C>"), label="DOS C prompt")

        c.cmd(f"MOUNT 0 {floppy_path}")
        before_fpu = c.state["fpuCommands"]
        before_cycles = c.state["cycles"]

        c.type("a:paranoia < a:keys.txt > c:\\paranoia.out\r")
        text = c.wait(
            lambda s, t, h: s["keysQueued"] == 0 and s["cycles"] > before_cycles + 2_000_000 and t.rstrip().endswith("C>"),
            180_000_000,
            "PARANOIA.EXE execution",
        )
        c.cmd("EJECT 0")
        saved_hd = ROOT / "work/verified-paranoia-hd.img"
        c.cmd(f"HDSAVE {saved_hd}")

        fat = Fat12Image(bytearray(saved_hd.read_bytes()))
        out_bytes = fat.read_file("PARANOIA.OUT")
        out_path = ROOT / "work/PARANOIA.OUT"
        out_path.write_bytes(out_bytes)
        out_text = out_bytes.decode("ascii", errors="replace")

        delta_fpu = c.state["fpuCommands"] - before_fpu
        delta_cycles = c.state["cycles"] - before_cycles

        print("=== PARANOIA.OUT ===")
        print(out_text)
        print("====================")
        assert delta_fpu >= 10_000, f"Expected >=10,000 FPU commands, got {delta_fpu}"
        assert "Milestone" in out_text or "END OF TEST" in out_text, "PARANOIA.OUT incomplete"

        results = {
            "ram_kb_bda": ram_kb,
            "paranoia_cycles": delta_cycles,
            "paranoia_fpu_commands": delta_fpu,
            "total_cycles": c.state["cycles"],
            "total_fpu_commands": c.state["fpuCommands"],
            "screen": text,
        }
        (ROOT / "work/paranoia_results.json").write_text(json.dumps(results, indent=2))
        print(f"PASS Step 2 Paranoia: {delta_fpu} FPU commands in {delta_cycles} cycles")
    finally:
        c.close()


if __name__ == "__main__":
    main()
