#!/usr/bin/env python3
"""Step 3b: Run NSSI 0.60.47 on 640 KiB XT 5160 + 8087."""
import json
import os
from pathlib import Path

from create_disk_dos330 import main as build_dos330_hd
from inject_fat12 import Fat12Image, clone_and_inject
from xt_console import ROOT, Console


def at_prompt(t: str) -> bool:
    s = t.rstrip()
    return s.endswith("C>") or s.endswith("C:\\>")


def main():
    ckpt = ROOT / "work/pre_hd_640k.save"
    if not ckpt.exists():
        raise FileNotFoundError(f"Missing {ckpt}; run boot_640k_checkpoint.py first")

    nssi_exe = ROOT / "work/downloads/nssi/extracted/nssi060/NSSI.EXE"
    if not nssi_exe.exists():
        raise FileNotFoundError(f"Missing {nssi_exe}")

    dos330_hd = ROOT / "work/harddisk-dos330.img"
    if not dos330_hd.exists():
        build_dos330_hd()

    private = ROOT / "work/test-nssi-hd.img"
    clone_and_inject(dos330_hd, private, {"NSSI/NSSI.EXE": nssi_exe.read_bytes()})

    os.environ["IBM_XT_640K"] = "1"
    os.environ["IBM_XT_DISK"] = str(private)
    os.environ["IBM_XT_RESUME"] = str(ckpt)

    c = Console("nssi_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 100_000_000, "XT 640K resume to PC DOS 3.30")
        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="DOS C prompt")

        c.type("cd \\nssi\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="CD NSSI")

        before_fpu = c.state["fpuCommands"]
        before_cycles = c.state["cycles"]
        c.type("nssi /av- /ar /rpt=c:\\nssi.txt /exit\r")
        scr = c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and s["cycles"] > before_cycles + 2_000_000
            and at_prompt(t),
            300_000_000,
            "NSSI /av- /ar /rpt=c:\\nssi.txt /exit",
        )
        print("=== NSSI SCREEN ===")
        print(scr.rstrip())
        delta_fpu = c.state["fpuCommands"] - before_fpu
        delta_cycles = c.state["cycles"] - before_cycles
        print(f"fpuCommands delta={delta_fpu} in {delta_cycles} cycles")

        saved_hd = ROOT / "work/verified-nssi-hd.img"
        c.cmd(f"HDSAVE {saved_hd}")
        fat = Fat12Image(bytearray(saved_hd.read_bytes()))
        try:
            report_bytes = fat.read_file("NSSI.TXT")
            report_text = report_bytes.decode("cp437", errors="replace")
            report_source = "NSSI.TXT"
        except FileNotFoundError:
            report_text = scr
            report_bytes = report_text.encode("utf-8")
            report_source = "console"
        (ROOT / "work/NSSI_REPORT.TXT").write_text(report_text)

        print(f"=== NSSI ({report_source} excerpts) ===")
        for ln in report_text.splitlines():
            if any(k in ln for k in ("Processor", "CPU", "FPU", "Coprocessor", "Co-processor", "808", "Speed", "Memory", "DOS", "Video", "CGA", "Benchmark", "Dhrystone", "Whetstone")):
                print(ln)

        assert "8087" in report_text, f"8087 not found in NSSI output:\n{report_text[:2000]}"
        assert "640 KB" in report_text, f"640 KB not found in NSSI output:\n{report_text[:2000]}"
        assert delta_fpu > 0, f"Expected FPU commands > 0, got {delta_fpu}"

        (ROOT / "work/nssi_results.json").write_text(
            json.dumps(
                {
                    "before_fpu": before_fpu,
                    "after_fpu": c.state["fpuCommands"],
                    "delta_fpu": delta_fpu,
                    "cycles": delta_cycles,
                    "report_source": report_source,
                    "report_bytes": len(report_bytes),
                },
                indent=2,
            )
        )
        print("PASS Step 3b NSSI 0.60.47")
    finally:
        c.close()


if __name__ == "__main__":
    main()
