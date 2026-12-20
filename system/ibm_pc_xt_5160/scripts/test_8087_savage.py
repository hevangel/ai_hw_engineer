#!/usr/bin/env python3
"""Step 1: Run 8087 detection, quirk checks, and Savage benchmark on stock 256 KiB XT 5160."""
import json
import os
import sys
from pathlib import Path

from inject_fat12 import clone_and_inject
from xt_console import ROOT, Console, screen


def main():
    com_path = ROOT / "work/SAVAGE87.COM"
    if not com_path.exists():
        raise FileNotFoundError(f"Missing {com_path}; run build.sh first")

    private = ROOT / "work/test-savage-hd.img"
    clone_and_inject(ROOT / "work/harddisk.img", private, {"SAVAGE87.COM": com_path.read_bytes()})

    os.environ.pop("IBM_XT_640K", None)
    os.environ.pop("IBM_XT_RESUME", None)
    os.environ["IBM_XT_DISK"] = str(private)

    c = Console("savage_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 200_000_000, "XT 256K cold boot to DOS")
        equipment = c.cmd("PEEK 1040 2")["data"]
        assert equipment[0] & 2, f"8087 equipment bit missing: {equipment}"
        ram_kb = c.cmd("PEEK 1043 2")["data"]
        assert ram_kb == [0, 1], f"Expected stock 256 KiB [0, 1], got {ram_kb}"

        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and t.rstrip().endswith("C>"), label="DOS C prompt")

        before_fpu = c.state["fpuCommands"]
        before_cycles = c.state["cycles"]
        c.type("savage87\r")
        text = c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and ("SAVAGE87 PASS" in t or "FAIL " in t)
            and (t.rstrip().endswith("C>") or "FAIL " in t),
            120_000_000,
            "SAVAGE87 execution",
        )
        print("--- CGA SCREEN ---")
        print(text.rstrip())
        print("------------------")
        assert "SAVAGE87 PASS" in text, f"SAVAGE87 failed:\n{text}"
        delta_fpu = c.state["fpuCommands"] - before_fpu
        delta_cycles = c.state["cycles"] - before_cycles
        assert delta_fpu >= 30_000, f"Expected >=30,000 FPU commands, got {delta_fpu}"

        results = {
            "ram_kb_bda": ram_kb,
            "equipment": equipment,
            "boot_cycles": before_cycles,
            "savage_cycles": delta_cycles,
            "savage_fpu_commands": delta_fpu,
            "total_cycles": c.state["cycles"],
            "total_fpu_commands": c.state["fpuCommands"],
            "screen": text,
        }
        (ROOT / "work/savage_results.json").write_text(json.dumps(results, indent=2))
        print(
            f"PASS Step 1 Savage: {delta_fpu} FPU commands in {delta_cycles} cycles "
            f"(total {c.state['cycles']})"
        )
    finally:
        c.close()


if __name__ == "__main__":
    main()
