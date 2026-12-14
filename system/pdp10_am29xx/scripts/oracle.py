#!/usr/bin/env python3
"""Run a PDP-10 image on the RTL and on SIMH's KA10 and compare.

Compares, instruction by instruction, the SIMH history columns PC, AC
(the AC before execution), EA, FLAGS and IR, then the final PC, flags,
the 16 accumulators and every memory word in the checked ranges.

The image is "addr word" octal pairs plus "start ADDR" (see tb/sim_main.cpp).
A .s source is assembled first with scripts/pdp10asm.py.

Usage: SIMH_PDP10=<pdp10-ka> python3 scripts/oracle.py FILE [--max N]
           [--check LO-HI] [--sw N] [--memk K] [--quiet] [--readin TAPE]
           [--lpt] [--dt TAPE] [--dp DISK] [--as ADDR --acond C] [--cont N]

--readin TAPE starts both machines with the console READ IN key from the
paper tape TAPE (SIMH "boot ptr", which runs to the HALT) instead of
depositing the image; the image then only names the ranges to check. The
paper-tape punch output of the two runs must be identical.

--dp DISK mounts a copy of the RP03 pack image DISK (SIMH disk format) on
RP10 unit 0 of each machine; the two packs must be identical afterwards.

--as ADDR --acond C set the console address switches and the address
condition switches (SIMH's AS and ACOND registers); --cont N continues both
machines after each of the first N stops (an address stop or a HALT).

--memk K runs both machines with K thousand words of core (16-256, a
multiple of 16; default 256), so references above it are non-existent.
"""
import os
import shutil
import re
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent
SIM = Path(os.environ.get("PDP10_OBJ", SYSTEM / "work/obj")) / "Vpdp10_am29xx"
SIMH = os.environ.get("SIMH_PDP10", "pdp10-ka")

# SIMH history FLAGS column: FLAGS << 5 | mem_prot << 4 | push_ovf << 3 |
# clk_flg << 2 | nxm << 1. The clock flag runs on SIMH's own timer, so it
# and the two bits the RTL does not trace are masked off.
FLAG_MASK = ~0o27 & 0o777777
MEMK = 256


def load_image(path):
    words = {}
    start = 0
    for line in Path(path).read_text().splitlines():
        f = line.split()
        if not f:
            continue
        if f[0] == "start":
            start = int(f[1], 8)
        else:
            words[int(f[0], 8)] = int(f[1], 8)
    return words, start


def ranges_of(words, extra):
    """Address ranges to compare: every image word's 64-word block, plus extras."""
    blocks = sorted({a & ~0o77 for a in words if a >= 0o20})
    out = [(0o20, 0o77)] if blocks and blocks[0] > 0o20 else []
    for b in blocks:
        if out and b <= out[-1][1] + 1:
            out[-1] = (out[-1][0], max(out[-1][1], b + 0o77))
        else:
            out.append((max(b, 0o20), b + 0o77))
    return out + extra


LPT = False
DT = None          # DECtape image mounted on unit 0 (a copy per machine)
DP = None          # RP03 disk pack on RP10 unit 0 (a copy per machine)
AS = None          # (address switches, address condition switches)
CONT = 0           # stops to continue from


def run_rtl(img, work, maxi, sw, tape=None):
    trace = work / "rtl.trace"
    mem = work / "rtl.mem"
    src = ["--readin", "--tape", str(tape), "--punch", str(work / "rtl.ptp")] if tape \
        else ["--image", str(img)]
    if LPT:
        src += ["--lpt", str(work / "rtl.lpt")]
    if DT:
        shutil.copyfile(DT, work / "rtl.dt")
        src += ["--dt", f"0:{work / 'rtl.dt'}"]
    if DP:
        shutil.copyfile(DP, work / "rtl.dp")
        src += ["--dp", f"0:{work / 'rtl.dp'}"]
    if AS:
        src += ["--as", f"{AS[0]:o}", "--acond", f"{AS[1]:o}"]
    if CONT:
        src += ["--cont", str(CONT)]
    out = subprocess.run([str(SIM)] + src + ["--trace", str(trace),
                          "--memout", str(mem), "--sw", f"{sw:o}", "--memk", str(MEMK),
                          "--max-micro", str(maxi * 400 + 10000 +
                                             (60000 * tape.stat().st_size // 6 if tape else 0))],
                         capture_output=True, text=True, timeout=1200).stdout
    rows = []
    for line in trace.read_text().splitlines():
        f = line.split()
        if f[0] == "B":
            rows.append(("B", int(f[1], 8), int(f[2], 8), int(f[3], 8), int(f[4], 8), None))
        else:
            rows.append(("I", int(f[1], 8), int(f[2], 8), int(f[3], 8), int(f[4], 8),
                         int(f[5], 8)))
    m = re.search(r"pc=(\d+) flags=(\d+)", out)
    final = {"PC": int(m.group(1), 8), "FLAGS": int(m.group(2), 8)}
    memory = {}
    for line in mem.read_text().splitlines():
        a, w = line.split()
        memory[int(a, 8)] = int(w, 8)
    return rows, final, memory, out.strip()


def run_simh(words, start, work, maxi, sw, ranges, tape=None):
    cmd = work / "simh.cmd"
    lines = [f"set cpu {MEMK}K", f"set cpu history={min(maxi + 10, 500000)}",
             f"dep 0-{MEMK * 1024 - 1:o} 0"]
    for a in sorted(words):
        lines.append(f"dep {a:o} {words[a]:o}")
    lines.append(f"dep sw {sw:o}")
    if LPT:
        (work / "simh.lpt").unlink(missing_ok=True)
        lines.append(f"attach lpt {work / 'simh.lpt'}")
    if DT:
        shutil.copyfile(DT, work / "simh.dt")
        lines.append(f"attach dt0 {work / 'simh.dt'}")
    if DP:
        shutil.copyfile(DP, work / "simh.dp")
        lines.append(f"attach dpa0 {work / 'simh.dp'}")
    if tape:
        punch = work / "simh.ptp"
        punch.unlink(missing_ok=True)
        lines.append(f"attach ptr {tape}")
        lines.append(f"attach ptp {punch}")
        lines.append("boot ptr")
        lines.append("detach ptp")
    else:
        lines.append(f"dep pc {start:o}")
        if AS:
            lines.append(f"dep as {AS[0]:o}")
            lines.append(f"dep acond {AS[1]:o}")
        for _ in range(CONT + 1):
            lines.append(f"step {maxi}")
    if LPT:
        lines.append("detach lpt")
    if DT:
        lines.append("detach dt0")
    if DP:
        lines.append("detach dpa0")
    lines.append("show cpu history")
    lines.append("ex pc")
    lines.append("ex flags")
    lines.append("ex 0-17")
    for lo, hi in ranges:
        lines.append(f"ex {lo:o}-{hi:o}")
    lines.append("quit")
    cmd.write_text("\n".join(lines) + "\n")
    out = subprocess.run([SIMH, str(cmd)], capture_output=True, text=True, timeout=1200,
                         stdin=subprocess.DEVNULL).stdout
    rows = []
    regs = {}
    memory = {}
    last = None
    for line in out.splitlines():
        m = re.match(r"^([0-7]{6})   ([0-7]{12})  ([0-7]{6})     [0-7]+  [0-7]+  "
                     r"([0-7]{6})  ?([0-7]{12})?", line)
        if m:
            pc, ac, ea, fl, ir = m.groups()
            rows.append(("I" if ir else "B", int(pc, 8), int(ac, 8), int(ea, 8), int(fl, 8),
                         int(ir, 8) if ir else None))
            continue
        m = re.match(r"^([0-7]+): thru ([0-7]+): same as above", line)
        if m:
            for a in range(int(m.group(1), 8), int(m.group(2), 8) + 1):
                memory[a] = last
            continue
        m = re.match(r"^(PC|FLAGS):\s+([0-7]+)", line)
        if m:
            regs[m.group(1)] = int(m.group(2), 8)
            continue
        m = re.match(r"^([0-7]+):\s+([0-7]+)", line)
        if m:
            last = int(m.group(2), 8)
            memory[int(m.group(1), 8)] = last
    return rows, regs, memory, out


def fmt(row):
    k, pc, ac, ea, fl, ir = row
    s = f"{k} pc={pc:06o} ac={ac:012o} ea={ea:06o} fl={fl:06o}"
    return s + (f" ir={ir:012o}" if ir is not None else "")


def compare(img, maxi=20000, sw=0, extra=None, quiet=False, tape=None):
    # One directory per run so parallel sweeps do not share files.
    work = SYSTEM / "work" / "oracle" / str(os.getpid())
    work.mkdir(parents=True, exist_ok=True)
    words, start = load_image(img)
    ranges = ranges_of(words, extra or [])
    if tape:
        tape = Path(tape).resolve()
    rrows, rfinal, rmem, rout = run_rtl(img, work, maxi, sw, tape)
    srows, sregs, smem, sout = run_simh(words, start, work, maxi, sw, ranges, tape)
    errors = []
    n = min(len(rrows), len(srows))
    for i in range(n):
        r, s = rrows[i], srows[i]
        rr = list(r)
        ss = list(s)
        rr[4] &= FLAG_MASK
        ss[4] &= FLAG_MASK
        if ss[5] is not None and (ss[5] >> 27) == 0o263:      # POPJ: SIMH logs the stack address
            rr[3] = ss[3]
        if rr != ss:
            errors.append(f"step {i}: rtl {fmt(r)}\n{' ' * (8 + len(str(i)))}simh {fmt(s)}")
            if i > 0:
                errors.append(f"  previous: {fmt(srows[i - 1])}")
            break
    if not errors and tape:
        rp = (work / "rtl.ptp").read_bytes() if (work / "rtl.ptp").exists() else b""
        sp = (work / "simh.ptp").read_bytes() if (work / "simh.ptp").exists() else b""
        if rp != sp:
            errors.append(f"punch differs: rtl {len(rp)} frames {rp[:40]!r}, simh {len(sp)} frames {sp[:40]!r}")
    if not errors and LPT:
        rp = (work / "rtl.lpt").read_bytes() if (work / "rtl.lpt").exists() else b""
        sp = (work / "simh.lpt").read_bytes() if (work / "simh.lpt").exists() else b""
        if rp != sp:
            k = next((j for j in range(min(len(rp), len(sp))) if rp[j] != sp[j]),
                     min(len(rp), len(sp)))
            errors.append(f"printer output differs at byte {k}: rtl {rp[k:k+40]!r} "
                          f"simh {sp[k:k+40]!r} (lengths {len(rp)}/{len(sp)})")
    if not errors and DT:
        rp = (work / "rtl.dt").read_bytes()
        sp = (work / "simh.dt").read_bytes()
        if rp != sp:
            k = next((j for j in range(min(len(rp), len(sp))) if rp[j] != sp[j]),
                     min(len(rp), len(sp)))
            errors.append(f"DECtape image differs at byte {k} (block {k // 1024}, "
                          f"word {(k % 1024) // 8}; lengths {len(rp)}/{len(sp)})")
    if not errors and DP:
        rp = (work / "rtl.dp").read_bytes()
        sp = (work / "simh.dp").read_bytes()
        if rp != sp:
            k = next((j for j in range(min(len(rp), len(sp))) if rp[j] != sp[j]),
                     min(len(rp), len(sp)))
            errors.append(f"disk pack differs at byte {k} (sector {k // 1024}, "
                          f"word {(k % 1024) // 8}; lengths {len(rp)}/{len(sp)})")
    if not errors and len(rrows) != len(srows):
        errors.append(f"trace length rtl={len(rrows)} simh={len(srows)}")
    if not errors:
        if rfinal["PC"] != sregs.get("PC"):
            errors.append(f"final PC rtl={rfinal['PC']:06o} simh={sregs.get('PC', 0):06o}")
        if rfinal["FLAGS"] != sregs.get("FLAGS"):
            errors.append(f"final FLAGS rtl={rfinal['FLAGS']:05o} simh={sregs.get('FLAGS', 0):05o}")
        for a in sorted(smem):
            if smem[a] != rmem.get(a, 0):
                errors.append(f"mem {a:06o} rtl={rmem.get(a, 0):012o} simh={smem[a]:012o}")
                if len(errors) > 10:
                    break
    if not quiet:
        print(f"{img}: {len(rrows)} instructions; {rout}")
    return errors


def main(argv):
    img = Path(argv[1])
    maxi = 20000
    sw = 0
    extra = []
    quiet = False
    tape = None
    i = 2
    while i < len(argv):
        if argv[i] == "--max":
            maxi = int(argv[i + 1]); i += 2
        elif argv[i] == "--sw":
            sw = int(argv[i + 1], 8); i += 2
        elif argv[i] == "--check":
            lo, hi = argv[i + 1].split("-"); extra.append((int(lo, 8), int(hi, 8))); i += 2
        elif argv[i] == "--memk":
            global MEMK
            MEMK = int(argv[i + 1]); i += 2
        elif argv[i] == "--readin":
            tape = argv[i + 1]; i += 2
        elif argv[i] == "--lpt":
            global LPT
            LPT = True; i += 1
        elif argv[i] == "--dt":
            global DT
            DT = Path(argv[i + 1]).resolve(); i += 2
        elif argv[i] == "--dp":
            global DP
            DP = Path(argv[i + 1]).resolve(); i += 2
        elif argv[i] == "--as":
            global AS
            if i + 3 >= len(argv) or argv[i + 2] != "--acond":
                raise SystemExit("--as ADDR --acond C")
            AS = (int(argv[i + 1], 8), int(argv[i + 3], 8)); i += 4
        elif argv[i] == "--cont":
            global CONT
            CONT = int(argv[i + 1]); i += 2
        elif argv[i] == "--quiet":
            quiet = True; i += 1
        else:
            raise SystemExit(f"unknown option {argv[i]}")
    if img.suffix == ".s":
        out = SYSTEM / "work" / f"{img.stem}.{os.getpid()}.img"
        subprocess.run([sys.executable, str(SYSTEM / "scripts/pdp10asm.py"), str(img), str(out)],
                       check=True)
        img = out
    errors = compare(img, maxi, sw, extra, quiet, tape)
    shutil.rmtree(SYSTEM / "work" / "oracle" / str(os.getpid()), ignore_errors=True)
    if errors:
        print("FAIL")
        print("\n".join(errors))
        return 1
    print("PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
