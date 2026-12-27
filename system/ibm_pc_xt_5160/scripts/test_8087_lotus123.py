#!/usr/bin/env python3
"""Step 4a: Run Lotus 1-2-3 Release 2.3 on 640 KiB XT 5160 + 8087."""
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from create_disk import files as fat12_floppy_files
from create_disk_dos330 import main as build_dos330_hd
from inject_fat12 import clone_and_inject
from xt_console import ROOT, Console, screen


def at_prompt(t: str) -> bool:
    s = t.rstrip()
    return s.endswith("C>") or s.endswith("C:\\>") or s.endswith("A>") or s.endswith("A:\\>")


def wait_stable(c: Console, max_cycles: int = 25_000_000, quiet_cycles: int = 2_000_000) -> str:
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


def extract_floppy_map(img_path: Path) -> dict[str, bytes]:
    out = {}
    for raw_name, _entry, payload in fat12_floppy_files(img_path.read_bytes()):
        stem = raw_name[:8].decode("ascii").rstrip()
        ext = raw_name[8:11].decode("ascii").rstrip()
        fname = f"{stem}.{ext}" if ext else stem
        out[fname.upper()] = payload
    return out


def is_initialized_exe(exe_bytes: bytes) -> bool:
    return len(exe_bytes) > 0x1A89 and any(exe_bytes[0x1A2B:0x1A89])


def ensure_initialized_disk1(d01: Path, init_floppy: Path, ckpt: Path, dos330_hd: Path) -> None:
    if init_floppy.exists() and init_floppy.stat().st_size == 368640:
        d1_files = extract_floppy_map(init_floppy)
        if "123.EXE" in d1_files and is_initialized_exe(d1_files["123.EXE"]):
            print("Reusing pre-initialized Lotus 1-2-3 Release 2.3 Disk 1:", init_floppy)
            return

    shutil.copyfile(d01, init_floppy)
    phase1_hd = ROOT / "work/test-lotus23-init-hd.img"
    clone_and_inject(dos330_hd, phase1_hd, {})

    os.environ["IBM_XT_640K"] = "1"
    os.environ["IBM_XT_DISK"] = str(phase1_hd)
    os.environ["IBM_XT_RESUME"] = str(ckpt)

    c = Console("lotus123_init_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 100_000_000, "Phase1 resume to PC DOS 3.30")
        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="Phase1 DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="Phase1 DOS C prompt")

        c.cmd(f"MOUNT 0 {init_floppy}")
        c.type("a:\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="Phase1 switch to A:")

        start_inst = c.state["cycles"]
        c.type("install\r")
        scr = c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and s["cycles"] > start_inst + 5_000_000
            and "Loading Install" not in t
            and any(k in t for k in ("Press", "Your name", "Welcome", "1-2-3", "ERROR", "Error")),
            180_000_000,
            "INSTALL startup screen",
        )
        scr = wait_stable(c, 20_000_000, 2_000_000)

        for step in range(12):
            print(f"=== INSTALL SCREEN {step} (mediaWrites={c.state['mediaWrites']}) ===")
            print(scr.rstrip())
            if (
                "hard-disk drive" in scr.lower()
                or "letter of your" in scr.lower()
                or "program directory" in scr.lower()
                or c.state["mediaWrites"] > 0
            ):
                # Wait briefly for any trailing floppy sector writes to flush
                scr = wait_stable(c, 20_000_000, 3_000_000)
                print(f"=== INSTALL RECORDED (mediaWrites={c.state['mediaWrites']}) ===")
                break

            if "Please Wait" in scr:
                for i in range(180):
                    c.cmd("RUN 1000000")
                    cur = screen(c.state)
                    if (i + 1) % 10 == 0:
                        print(
                            f"INSTALL Please Wait {c.state['cycles']} "
                            f"{c.state['cs']:04x}:{c.state['ip']:04x} "
                            f"MR={c.state['mediaReads']} MW={c.state['mediaWrites']}"
                        )
                    if (
                        "Please Wait" not in cur
                        or "hard-disk" in cur.lower()
                        or "letter of your" in cur.lower()
                        or "directory" in cur.lower()
                    ):
                        scr = wait_stable(c, 15_000_000, 2_000_000)
                        break
                else:
                    raise RuntimeError(
                        f"INSTALL stayed on Please Wait past 180M cycles "
                        f"(MR={c.state['mediaReads']} MW={c.state['mediaWrites']}):\n{screen(c.state)}"
                    )
                continue

            prev_scr = scr
            if "Your name:" in scr and "XT Builder" not in scr:
                c.type("XT Builder\r")
                scr = wait_stable(c, 20_000_000, 2_000_000)
                if "AI HW Engineer" not in scr:
                    c.type("AI HW Engineer\r")
                    scr = wait_stable(c, 20_000_000, 2_000_000)
            elif "XT Builder" in scr and "AI HW Engineer" in scr and ("correct" in scr.lower() or "confirm" in scr.lower()):
                c.type("\r")
                scr = c.wait(lambda s, t, h: s["keysQueued"] == 0 and t != prev_scr, 90_000_000, "INSTALL confirm")
                scr = wait_stable(c, 30_000_000, 2_000_000)
                if "XT Builder" in scr and "correct" in scr.lower():
                    c.type("y")
                    scr = c.wait(lambda s, t, h: s["keysQueued"] == 0 and t != prev_scr, 90_000_000, "INSTALL confirm Y")
                    scr = wait_stable(c, 30_000_000, 2_000_000)
            else:
                c.type("\r")
                scr = c.wait(lambda s, t, h: s["keysQueued"] == 0 and t != prev_scr, 90_000_000, f"INSTALL step {step}")
                scr = wait_stable(c, 20_000_000, 2_000_000)
        else:
            raise RuntimeError(f"INSTALL did not reach hard-disk prompt after 12 screens:\n{scr}")

        c.cmd(f"SAVE 0 {init_floppy}")
        d1_files = extract_floppy_map(init_floppy)
        assert is_initialized_exe(d1_files["123.EXE"]), (
            f"123.EXE in {init_floppy} was not initialized; mediaWrites={c.state['mediaWrites']}"
        )
        print("Initialized 123.EXE verified in", init_floppy)
    finally:
        c.close()


def main():
    ckpt = ROOT / "work/pre_hd_640k.save"
    if not ckpt.exists():
        raise FileNotFoundError(f"Missing {ckpt}; run boot_640k_checkpoint.py first")

    dl_dir = ROOT / "work/downloads/lotus123_23"
    d01 = dl_dir / "d01.img"
    d02 = dl_dir / "d02.img"
    if not d01.exists() or not d02.exists():
        raise FileNotFoundError(f"Missing Lotus 1-2-3 2.3 disk images in {dl_dir}")

    dos330_hd = ROOT / "work/harddisk-dos330.img"
    if not dos330_hd.exists():
        build_dos330_hd()

    init_floppy = ROOT / "work/lotus23-d1-init.img"
    ensure_initialized_disk1(d01, init_floppy, ckpt, dos330_hd)

    d1_files = extract_floppy_map(init_floppy)
    d2_files = extract_floppy_map(d02)

    files_map = {}
    for fname in ("123.EXE", "123.SET", "123.LLD", "SERIAL.DAT"):
        files_map[f"123/{fname}"] = d1_files[fname]

    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        zip_path = tmp_path / "123.zip"
        extract_dir = tmp_path / "out"
        extract_dir.mkdir()
        zip_path.write_bytes(d2_files["123.ZIP"])
        subprocess.run(["unzip", "-o", str(zip_path), "-d", str(extract_dir)], check=True)
        for p in extract_dir.iterdir():
            if p.is_file():
                files_map[f"123/{p.name.upper()}"] = p.read_bytes()

    private = ROOT / "work/test-lotus123-hd.img"
    clone_and_inject(dos330_hd, private, files_map)

    os.environ["IBM_XT_640K"] = "1"
    os.environ["IBM_XT_DISK"] = str(private)
    os.environ["IBM_XT_RESUME"] = str(ckpt)

    c = Console("lotus123_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 100_000_000, "XT 640K resume to PC DOS 3.30")
        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="DOS C prompt")

        c.type("cd \\123\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="CD 123")

        before_fpu = c.state["fpuCommands"]
        before_123 = c.state["cycles"]
        c.type("123\r")
        scr0 = c.wait(
            lambda s, t, h: s["keysQueued"] == 0
            and s["cycles"] > before_123 + 3_000_000
            and ("READY" in t or "cannot start" in t.lower() or "User Name:" in t or at_prompt(t)),
            120_000_000,
            "Lotus 1-2-3 Release 2.3 launch",
        )
        print("=== LOTUS 1-2-3 LAUNCH ===")
        print(scr0.rstrip())

        if "READY" not in scr0 and "cannot start" not in scr0.lower() and not at_prompt(scr0):
            try:
                scr0 = c.wait(
                    lambda s, t, h: s["keysQueued"] == 0
                    and ("READY" in t or "cannot start" in t.lower() or at_prompt(t)),
                    60_000_000,
                    "Lotus 1-2-3 auto-READY",
                )
            except RuntimeError:
                c.send_scan("ENTER")
                scr0 = c.wait(
                    lambda s, t, h: s["keysQueued"] == 0
                    and ("READY" in t or "cannot start" in t.lower() or at_prompt(t)),
                    60_000_000,
                    "Lotus 1-2-3 ENTER-to-READY",
                )
        scr0 = wait_stable(c, 15_000_000, 1_500_000)
        print("=== LOTUS 1-2-3 READY ===")
        print(scr0.rstrip())

        assert "READY" in scr0, f"Lotus 1-2-3 2.3 did not reach READY:\n{scr0}"

        formulas = [
            "@sqrt(169)",
            "@pi",
            "@sin(@pi/6)",
            "@exp(1)",
            "@ln(10)",
            "@atan(1)*4",
            "@sum(a1..a6)",
        ]
        fpu_at_ready = c.state["fpuCommands"]
        for expr in formulas:
            c.type(expr + "\r")
            wait_stable(c, 10_000_000, 1_000_000)
            c.send_scan("DOWN")
            wait_stable(c, 5_000_000, 1_000_000)

        final_scr = wait_stable(c, 10_000_000, 2_000_000)
        delta_fpu = c.state["fpuCommands"] - before_fpu
        calc_fpu = c.state["fpuCommands"] - fpu_at_ready
        print("=== LOTUS 1-2-3 WORKSHEET ===")
        print(final_scr.rstrip())
        print(f"fpuCommands total_delta={delta_fpu}, calc_delta={calc_fpu}")

        for expected in ("13", "3.141592", "0.5", "2.718281", "2.302585", "24.80405"):
            assert expected in final_scr, f"Missing expected value {expected!r} in:\n{final_scr}"
        assert final_scr.count("3.141592") >= 2, f"Expected both @pi and @atan(1)*4 to show 3.141592:\n{final_scr}"
        assert calc_fpu > 0, f"Expected FPU commands during formula eval, got {calc_fpu}"

        (ROOT / "work/lotus123_results.json").write_text(
            json.dumps(
                {
                    "release": "2.3",
                    "before_fpu": before_fpu,
                    "after_fpu": c.state["fpuCommands"],
                    "calc_fpu": calc_fpu,
                    "cycles": c.state["cycles"],
                    "screen": final_scr,
                },
                indent=2,
            )
        )
        print("PASS Step 4a Lotus 1-2-3 Release 2.3")
    finally:
        c.close()


if __name__ == "__main__":
    main()
