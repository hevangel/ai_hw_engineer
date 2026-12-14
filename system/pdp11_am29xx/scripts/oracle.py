#!/usr/bin/env python3
"""Run a PDP-11 program on the RTL and on SIMH's PDP-11/20 and compare.

Compares, instruction by instruction, SIMH's history columns PC, SP and PSW
(the state at each instruction fetch), then R0-R7, the PSW and every memory
word in the checked ranges at the end.

The input is an image ("addr word" octal pairs plus "start ADDR", see
tb/sim_main.cpp) or a .s source, assembled first with scripts/pdp11asm.py.
Both machines start with all memory and registers zero and PSW 0.

Usage: SIMH_PDP11=<pdp11> python3 scripts/oracle.py FILE [--max N]
           [--check LO-HI] [--sw N] [--tape FILE] [--punch] [--lpt] [--dt FILE]...
           [--kt11] [--kj11] [--eis] [--fis] [--quiet]

--tape mounts a file in the PC11 paper-tape reader of both machines;
--lpt loads paper in both LP11 printers and compares what they print;
--punch fits tape to both punches and compares what they punch;
--dt mounts a DECtape image (16-bit format) on TC11 unit 0, the next on
unit 1: each machine gets its own copy, and the copies must be identical
afterwards.
--kt11 runs the RTL's 11/40 build (the 11/40 instructions, the KT11-D,
128K bytes of memory) against SIMH as an 11/40 without EIS with 128K
bytes; programs must avoid the A2 difference and keep the kernel stack out
of the yellow zone (A22).
--eis adds the KE11-E EIS to the 11/40 build and SIMH's 11/40.
--fis adds the KE11-F FIS as well (it needs the EIS) on both.
--kj11 adds the KJ11-A stack limit register to the 11/40 build and runs
SIMH as an 11/45, the model whose STKLIM register SIMH implements: programs
must use only what the two share (kernel mode, management off, no EIS),
stay out of the 11/45's red zone (below the limit + 340) and use only the
stack references on which A22 and SIMH's rule agree (pushes by -(SP),
JSR and traps).
"""
import os
import re
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent
SIM = SYSTEM / "work/obj/Vpdp11_am29xx"
SIMH = os.environ.get("SIMH_PDP11", "pdp11")
HIST_MAX = 262144          # SIMH's largest instruction history
KT11 = False               # --kt11: KT11-D, 11/40 oracle, 128K bytes
KT11_MEMK = 128
EIS = False                # --eis: the KE11-E on the 11/40 build, SIMH 11/40 with EIS
FIS = False                # --fis: the KE11-F as well (with the EIS)
KJ11 = False               # --kj11: also the KJ11-A, SIMH's 11/45 as oracle
LPT = False                # --lpt: compare the LP11 output


def load_image(path):
    words = {}
    start = 0o200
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
    """Address ranges to compare: each image word's 64-word block, plus extras."""
    blocks = sorted({a & ~0o177 for a in words})
    out = []
    for b in blocks:
        if out and b <= out[-1][1] + 2:
            out[-1] = (out[-1][0], max(out[-1][1], b + 0o176))
        else:
            out.append((b, b + 0o176))
    return out + extra


def run_rtl(img, work, maxi, sw, tape=None, punch=False, dts=()):
    trace, mem, regf = work / "rtl.trace", work / "rtl.mem", work / "rtl.reg"
    out = subprocess.run([str(SIM), "--image", str(img), "--trace", str(trace),
                          "--memout", str(mem), "--regout", str(regf), "--sw", f"{sw:o}",
                          "--max-insts", str(maxi), "--max-micro", str(maxi * 200 + 10000)]
                         + ([("--kj11" if KJ11 else "--kt11"), "--memk", str(KT11_MEMK)] if KT11 else [])
                         + (["--fis"] if FIS else ["--eis"] if EIS else [])
                         + (["--tape", str(tape)] if tape else [])
                         + (["--punch", str(work / "rtl.ptp")] if punch else [])
                         + (["--lpt", str(work / "rtl.lpt")] if LPT else [])
                         + [x for u, f in enumerate(dts) for x in ("--dt", str(u), str(f))],
                         capture_output=True, text=True, timeout=1200).stdout
    rows = []
    for line in trace.read_text().splitlines():
        pc, sp, psw, _ir = (int(x, 8) for x in line.split())
        rows.append((pc, sp, psw))
    regs = {}
    for line in regf.read_text().splitlines():
        k, v = line.split()
        regs[k] = int(v, 8)
    memory = {}
    for line in mem.read_text().splitlines():
        a, w = line.split()
        memory[int(a, 8)] = int(w, 8)
    return rows[:maxi], regs, memory, out.strip()


def run_simh(words, start, work, maxi, sw, ranges, tape=None, punch=False, dts=()):
    cmd = work / "simh.cmd"
    # The RTL always has the KE11-A at 177300; so does SIMH here.
    if KJ11:
        # SIMH's 11/40 has only the fixed limit; its 11/45 has the stack
        # limit register at 177774 (STKLIM) with the same yellow zone.
        # STOP_TRAPS bit 0 would stop SIMH at a red-zone trap.
        lines = ["set cpu 11/45", f"set cpu {KT11_MEMK}K", "dep cpu stop_traps 0"]
    elif KT11:
        # The 11/40 with the KT11-D, without the KE11-E EIS option.
        lines = ["set cpu 11/40", f"set cpu {KT11_MEMK}K", "set cpu eis" if EIS else "set cpu noeis",
                 "set cpu fis" if FIS else "set cpu nofis"]
    else:
        lines = ["set cpu 11/20", "set ke enabled"]
    lines.append(f"set cpu history={min(maxi + 10, HIST_MAX)}")
    if tape:
        # End of tape sets ERR; SIMH's default also stops the simulator.
        lines += ["set ptr enabled", f"attach ptr {Path(tape).resolve()}", "dep ptr stop_ioe 0"]
    if dts:
        lines += ["set tc enabled"] + [f"attach tc{u} {Path(f).resolve()}" for u, f in enumerate(dts)]
    if punch:
        (work / "simh.ptp").unlink(missing_ok=True)
        lines += ["set ptp enabled", f"attach ptp {(work / 'simh.ptp').resolve()}"]
    if LPT:
        (work / "simh.lpt").unlink(missing_ok=True)
        lines += ["set lpt enabled", f"attach lpt {(work / 'simh.lpt').resolve()}"]
    for a in sorted(words):
        if words[a]:
            lines.append(f"dep {a:o} {words[a]:o}")
    lines += [f"dep sr {sw:o}", "dep psw 0", f"dep pc {start:o}", f"step {maxi}",
              "show cpu history", "ex r0-r5", "ex sp", "ex pc", "ex psw"]
    for lo, hi in ranges:
        lines.append(f"ex {lo:o}-{hi:o}")
    lines.append("quit")
    cmd.write_text("\n".join(lines) + "\n")
    out = subprocess.run([SIMH, str(cmd)], capture_output=True, text=True, timeout=1200,
                         stdin=subprocess.DEVNULL).stdout
    rows, regs, memory = [], {}, {}
    last = 0
    for line in out.splitlines():
        m = re.match(r"^([0-7]+): thru ([0-7]+): same as above", line)
        if m:
            for a in range(int(m.group(1), 8), int(m.group(2), 8) + 1, 2):
                memory[a] = last
            continue
        m = re.match(r"^([0-7]{6}) ([0-7]{6}) ([0-7]{6})\|", line)
        if m:
            rows.append(tuple(int(x, 8) for x in m.groups()))
            continue
        m = re.match(r"^(R[0-5]|SP|PC|PSW):\s+([0-7]+)", line)
        if m:
            k = {"SP": "R6", "PC": "R7"}.get(m.group(1), m.group(1))
            regs[k] = int(m.group(2), 8)
            continue
        m = re.match(r"^([0-7]+):\s+([0-7]+)", line)
        if m:
            last = int(m.group(2), 8)
            memory[int(m.group(1), 8)] = last
    return rows, regs, memory, out


def compare(img, maxi=20000, sw=0, extra=None, quiet=False, tape=None, punch=False, dts=()):
    work = SYSTEM / "work" / "oracle" / str(os.getpid())
    work.mkdir(parents=True, exist_ok=True)
    words, start = load_image(img)
    ranges = ranges_of(words, extra or [])
    rdts, sdts = [work / f"rtl{u}.dt" for u in range(len(dts))], [work / f"simh{u}.dt" for u in range(len(dts))]
    for f, r, s_ in zip(dts, rdts, sdts):
        data = Path(f).read_bytes()
        r.write_bytes(data)
        s_.write_bytes(data)
    rrows, rregs, rmem, rout = run_rtl(img, work, maxi, sw, tape, punch, rdts)
    srows, sregs, smem, sout = run_simh(words, start, work, maxi, sw, ranges, tape, punch, sdts)
    errors = []
    tail = ""
    if len(srows) == HIST_MAX and len(rrows) > HIST_MAX:
        # A run longer than SIMH's history: compare the final state and the
        # last HIST_MAX instructions.
        tail = f" (last {HIST_MAX} compared)"
        rrows_all = len(rrows)
        rrows = rrows[-HIST_MAX:]
    for i in range(min(len(rrows), len(srows))):
        if rrows[i] != srows[i]:
            ctx = "".join(f"\n   ok   {srows[j][0]:06o} {srows[j][1]:06o} {srows[j][2]:03o}"
                          for j in range(max(0, i - 4), i))
            errors.append(f"inst {i}: rtl pc={rrows[i][0]:06o} sp={rrows[i][1]:06o} "
                          f"psw={rrows[i][2]:03o}  simh pc={srows[i][0]:06o} "
                          f"sp={srows[i][1]:06o} psw={srows[i][2]:03o}{ctx}")
            break
    if len(rrows) != len(srows):
        errors.append(f"instruction count: rtl {len(rrows)} simh {len(srows)}")
    if not errors:
        for k in [f"R{i}" for i in range(8)] + ["PSW"]:
            if rregs.get(k) != sregs.get(k):
                errors.append(f"{k}: rtl {rregs.get(k, 0):06o} simh {sregs.get(k, -1):06o}")
        for a in sorted(smem):
            if a < (KT11_MEMK * 1024 if KT11 else 0o160000) and rmem.get(a, 0) != smem[a]:
                errors.append(f"mem {a:06o}: rtl {rmem.get(a, 0):06o} simh {smem[a]:06o}")
                if len(errors) > 12:
                    break
    if LPT:
        rp, sp = (work / "rtl.lpt").read_bytes(), (work / "simh.lpt").read_bytes()
        if rp != sp or not rp:
            errors.append(f"printer output: rtl {len(rp)} bytes, simh {len(sp)} bytes, differ")
    if punch:
        rp, sp = (work / "rtl.ptp").read_bytes(), (work / "simh.ptp").read_bytes()
        if rp != sp:
            errors.append(f"punch output: rtl {len(rp)} bytes, simh {len(sp)} bytes, differ")
        if os.environ.get("ORACLE_PUNCH_OUT"):
            Path(os.environ["ORACLE_PUNCH_OUT"]).write_bytes(rp)
    for u, (r, s_) in enumerate(zip(rdts, sdts)):
        rb, sb = r.read_bytes(), s_.read_bytes()
        if rb != sb:
            k = next((i for i in range(min(len(rb), len(sb))) if rb[i] != sb[i]), min(len(rb), len(sb)))
            errors.append(f"DECtape {u}: rtl {len(rb)} bytes, simh {len(sb)} bytes, first difference "
                          f"at word {k // 2} (block {k // 512}, word {(k // 2) % 256})")
    if not quiet:
        for e in errors[:14]:
            print(e)
    status = "PASS" if not errors else "FAIL"
    n = rrows_all if tail else len(rrows)
    print(f"{status} {img}: {n} instructions{tail}, {len(smem)} words checked")
    return not errors


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        sys.exit(2)
    path = Path(args[0])
    maxi, sw, extra, quiet, tape, punch, dts = 20000, 0, [], False, None, False, []
    i = 1
    while i < len(args):
        if args[i] == "--max":
            maxi = int(args[i + 1]); i += 2
        elif args[i] == "--sw":
            sw = int(args[i + 1], 8); i += 2
        elif args[i] == "--check":
            lo, hi = args[i + 1].split("-")
            extra.append((int(lo, 8), int(hi, 8))); i += 2
        elif args[i] == "--tape":
            tape = args[i + 1]; i += 2
        elif args[i] == "--dt":
            dts.append(args[i + 1]); i += 2
        elif args[i] == "--lpt":
            global LPT
            LPT = True; i += 1
        elif args[i] == "--punch":
            punch = True; i += 1
        elif args[i] == "--kt11":
            global KT11
            KT11 = True; i += 1
        elif args[i] == "--eis":
            global EIS
            KT11 = EIS = True; i += 1
        elif args[i] == "--fis":
            global FIS
            KT11 = EIS = FIS = True; i += 1
        elif args[i] == "--kj11":
            global KJ11
            KT11 = KJ11 = True; i += 1
        elif args[i] == "--quiet":
            quiet = True; i += 1
        else:
            print(f"unknown option {args[i]}"); sys.exit(2)
    if path.suffix == ".s":
        img = SYSTEM / "work" / "oracle" / (path.stem + ".img")
        img.parent.mkdir(parents=True, exist_ok=True)
        subprocess.run([sys.executable, str(SYSTEM / "scripts/pdp11asm.py"), str(path),
                        str(img)], check=True)
        path = img
    sys.exit(0 if compare(path, maxi, sw, extra, quiet, tape, punch, dts) else 1)


if __name__ == "__main__":
    main()
