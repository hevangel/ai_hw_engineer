#!/usr/bin/env python3
"""Step 3a: Run CheckIt 3.0 on 640 KiB XT 5160 + 8087."""
import json
import os
import shutil
from pathlib import Path

from inject_fat12 import clone_and_inject
from xt_console import ROOT, Console, screen


def wait_stable(c: Console, max_cycles: int = 20_000_000, quiet_cycles: int = 2_000_000) -> str:
    last = screen(c.state)
    stable = 0
    end = c.state["cycles"] + max_cycles
    while c.state["cycles"] < end:
        c.cmd("RUN 1000000")
        cur = screen(c.state)
        if cur != last:
            last = cur
            stable = 0
        else:
            stable += 1_000_000
            if stable >= quiet_cycles:
                return cur
    return last


def all_cpu_npu_passed(text: str) -> bool:
    required = (
        "Allgemeine Funktionen der CPU",
        "CPU (Interrupt)",
        "NPU (Mathematische Funktionen)",
        "NPU (Trigonometrische Funktionen)",
        "NPU (Vergleichende Funktionen)",
    )
    lines = text.splitlines()
    for item in required:
        if not any(item in ln and "Positiv" in ln for ln in lines):
            return False
    return True


def main():
    ckpt = ROOT / "work/pre_hd_640k.save"
    if not ckpt.exists():
        raise FileNotFoundError(f"Missing {ckpt}; run boot_640k_checkpoint.py first")

    src_dir = ROOT / "work/downloads/checkit30/extracted"
    files_map = {}
    for fname in ("checkit.exe", "checkit.ovl", "checkit.hlp", "msherc.com"):
        p = src_dir / fname
        if p.exists():
            files_map[f"CHECKIT/{fname.upper()}"] = p.read_bytes()

    private = ROOT / "work/test-checkit-hd.img"
    clone_and_inject(ROOT / "work/harddisk.img", private, files_map)

    os.environ["IBM_XT_640K"] = "1"
    os.environ["IBM_XT_DISK"] = str(private)
    os.environ["IBM_XT_RESUME"] = str(ckpt)

    c = Console("checkit_trace.log")
    screens = []
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 100_000_000, "XT 640K resume to DOS")
        ram_kb = c.cmd("PEEK 1043 2")["data"]
        assert ram_kb == [128, 2], f"Expected 640 KiB [128, 2], got {ram_kb}"

        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and t.rstrip().endswith("C>"), label="DOS C prompt")

        c.type("cd \\checkit\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and t.rstrip().endswith("C>"), label="CD CHECKIT")

        before_fpu = c.state["fpuCommands"]
        before_cycles = c.state["cycles"]
        c.type("checkit\r")
        c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and s["cycles"] > before_cycles + 1_000_000
            and (
                not t.startswith("Current date is")
                or t.rstrip().endswith("C>")
                or "CheckIt" in t
            ),
            90_000_000,
            "CHECKIT launch",
        )
        scr0 = wait_stable(c, 30_000_000, 3_000_000)
        screens.append(("launch", scr0, c.state["fpuCommands"]))
        print("=== SCREEN 0 (launch) ===")
        print(scr0.rstrip())
        print("fpuCommands:", c.state["fpuCommands"])

        # 1) Wait for initial splash or config screen
        scr0 = wait_stable(c, 30_000_000, 3_000_000)
        screens.append(("launch", scr0, c.state["fpuCommands"]))
        print("=== SCREEN 0 (launch) ===")
        print(scr0.rstrip())
        print("fpuCommands:", c.state["fpuCommands"])

        # Press Enter to dismiss splash if needed, wait for Config screen ("Mathematischer Koprozessor")
        if "Mathematischer Koprozessor" not in scr0:
            c.send_scan("ENTER")
            scr1 = c.wait(
                lambda s, t, h: s["keysQueued"] == 0 and ("Mathematischer Koprozessor" in t or "Konfiguration" in t),
                40_000_000,
                "CheckIt config detection",
            )
            scr1 = wait_stable(c, 20_000_000, 2_000_000)
        else:
            scr1 = scr0
        screens.append(("config_detect", scr1, c.state["fpuCommands"]))
        print("=== SCREEN 1 (config detect) ===")
        print(scr1.rstrip())
        print("fpuCommands:", c.state["fpuCommands"])
        assert "8087" in scr1 and "Mathematischer Koprozessor" in scr1, f"8087 not detected:\n{scr1}"

        # Dismiss "Weiter mit beliebiger Taste" -> main menu
        c.send_scan("ENTER")
        c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and "Weiter mit" not in t
            and sum(1 for ln in t.splitlines() if ln.strip()) >= 5,
            40_000_000,
            "CheckIt main menu",
        )
        scr2 = wait_stable(c, 20_000_000, 2_000_000)
        screens.append(("main_menu", scr2, c.state["fpuCommands"]))
        print("=== SCREEN 2 (main menu) ===")
        print(scr2.rstrip())
        print("fpuCommands:", c.state["fpuCommands"])

        # Open first menu item (Systemdaten -> Konfiguration)
        c.send_scan("ENTER")
        scr3 = wait_stable(c, 30_000_000, 3_000_000)
        screens.append(("sysinfo_config", scr3, c.state["fpuCommands"]))
        print("=== SCREEN 3 (SysInfo Konfiguration) ===")
        print(scr3.rstrip())
        assert "Koprozessor: 8087" in scr3 and "640K" in scr3, f"Unexpected config:\n{scr3}"

        # Dismiss "Weiter mit beliebiger Taste" -> back to Systemdaten dropdown
        c.send_scan("ENTER")
        wait_stable(c, 15_000_000, 2_000_000)

        # Move Right from Systemdaten dropdown to Tests dropdown
        c.send_scan("RIGHT")
        scr4 = wait_stable(c, 15_000_000, 2_000_000)
        screens.append(("tests_menu", scr4, c.state["fpuCommands"]))
        print("=== SCREEN 4 (Tests menu) ===")
        print(scr4.rstrip())

        # Move Down 3 times in Tests menu to "Hauptplatine" (System Board: CPU + 8087)
        for _ in range(3):
            c.send_scan("DOWN")
        scr4b = wait_stable(c, 10_000_000, 1_500_000)
        screens.append(("tests_hauptplatine_hl", scr4b, c.state["fpuCommands"]))
        print("=== SCREEN 4b (Hauptplatine highlighted) ===")
        print(scr4b.rstrip())

        before_test_fpu = c.state["fpuCommands"]
        before_test_cycles = c.state["cycles"]
        c.send_scan("ENTER")
        scr6 = c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and s["cycles"] > before_test_cycles + 10_000_000
            and "Test der Hauptplatine" in t
            and (
                all_cpu_npu_passed(t)
                or "Weiter mit" in t
                or ("ESC - Unterbrechen" in h and "ESC - Unterbrechen" not in t)
            ),
            200_000_000,
            "Hauptplatine CPU+NPU test completion",
        )
        screens.append(("hauptplatine_result", scr6, c.state["fpuCommands"]))
        print("=== SCREEN 6 (Hauptplatine result) ===")
        print(scr6.rstrip())
        print("fpuCommands:", c.state["fpuCommands"], "delta:", c.state["fpuCommands"] - before_test_fpu)
        assert "Fehler" not in scr6, f"CheckIt Hauptplatine failure:\n{scr6}"
        assert all_cpu_npu_passed(scr6), f"CheckIt CPU/NPU did not all pass:\n{scr6}"
        (ROOT / "work/checkit_results.json").write_text(
            json.dumps(
                {
                    "before_fpu": before_fpu,
                    "after_fpu": c.state["fpuCommands"],
                    "hauptplatine_fpu": c.state["fpuCommands"] - before_test_fpu,
                    "cycles": c.state["cycles"],
                    "config_screen": scr3,
                    "hauptplatine_screen": scr6,
                },
                indent=2,
            )
        )
        print("PASS Step 3a CheckIt 3.0 CPU + 8087 tests")

        (ROOT / "work/checkit_probe.json").write_text(
            json.dumps(
                {
                    "before_fpu": before_fpu,
                    "after_fpu": c.state["fpuCommands"],
                    "cycles": c.state["cycles"],
                    "screens": [{"tag": t, "fpu": f, "text": s} for t, s, f in screens],
                },
                indent=2,
            )
        )
    finally:
        c.close()


if __name__ == "__main__":
    main()
