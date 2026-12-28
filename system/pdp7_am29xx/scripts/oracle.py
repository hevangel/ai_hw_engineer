#!/usr/bin/env python3
"""Run a PDP-7 test program on the RTL and on SIMH and compare.

Compares, instruction by instruction, the SIMH history columns
PC L AC MQ (state before each instruction), then the final PC/L/AC/MQ and
every word of memory.

Usage: SIMH_PDP7=<pdp7> python3 scripts/oracle.py tests/NAME.s [--sr N] [--max N] [--drm]
--drm attaches a Type 24 drum image (131,072 words, word n = n*1001+123
mod 2^18) to both machines and compares the images afterwards.
--lpt attaches a Type 647 printer file to both and compares the printout.
--dt attaches an empty DECtape image as unit 1 to both and compares the
images afterwards; --dtunits DIGITS attaches empty images on those drives
(e.g. 1035) and --dtlock DIGITS write-locks drives. A drive that runs off
the reel is detached in SIMH; its image (never written) must stay empty.
NAME may also be a memory image (NAME.img: "addr word" lines and "start ADDR").
"""
import os
import re
import struct
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent
SIM = SYSTEM / "work/obj/Vpdp7_am29xx"
SIMH = os.environ.get("SIMH_PDP7", "pdp7")


def run_rtl(img, work, sr, extra):
    trace = work / "rtl.trace"
    mem = work / "rtl.mem"
    out = subprocess.run([str(SIM), "--image", str(img), "--trace", str(trace),
                          "--memout", str(mem), "--sr", f"{sr:o}"] + extra,
                         capture_output=True, text=True, timeout=600).stdout
    rows = []
    for line in trace.read_text().splitlines():
        f = line.split()
        rows.append(tuple(int(x, 8) for x in f[:4]))
    m = re.search(r"pc=(\d+) l=(\d) ac=(\d+) mq=(\d+)", out)
    final = tuple(int(x, 8) for x in m.groups())
    memory = {}
    for line in mem.read_text().splitlines():
        a, w = line.split()
        memory[int(a, 8)] = int(w, 8)
    return rows, final, memory, out.strip()


def run_simh(script, work, sr, maxi, pre=""):
    cmd = work / "simh.cmd"
    post = ("det drm\n" if "attach drm" in pre else "") + \
        ("det lpt\n" if "attach lpt" in pre else "")
    for u in range(8):
        if f"attach dt{u} " in pre:
            post += f"echo DTBEGIN{u}\nex dt{u} 0-443777\necho DTEND\ndet dt{u}\n"
    # SIMH's first "step" starts the instruction clock at 16000 (its timer
    # calibration), "run" at 0 as the RTL: device timing tests (drum, printer)
    # run to their halt instead.
    go = "run" if post else f"step {maxi}"
    cmd.write_text(pre + script.read_text() +
                   f"dep sr {sr:o}\nset cpu history={max(64, min(maxi + 10, 65536))}\n{go}\n"
                   "show cpu history\nex pc\nex l\nex ac\nex mq\nex 0-77777\n" + post + "quit\n")
    out = subprocess.run([SIMH], stdin=open(cmd), capture_output=True, text=True,
                         timeout=600).stdout
    # A SIMH built without line editing prompts even on a pipe.
    out = out.replace("sim> ", "")
    rows = []
    regs = {}
    memory = {}
    last = 0
    tapes = {}
    # Each DECtape buffer (ex dtN) goes to its own map: SIMH's Type 550 write
    # path never marks the unit written, so its file is not flushed.
    while "DTBEGIN" in out:
        tape = {}
        out, rest = out.split("DTBEGIN", 1)
        tapes[int(rest[0])] = tape
        dtext, _, tail = rest[1:].partition("DTEND")
        out = out + tail
        tlast = 0
        for line in dtext.splitlines():
            m = re.match(r"^([0-7]+): thru ([0-7]+): same as above", line)
            if m:
                if tlast:
                    for a in range(int(m.group(1), 8), int(m.group(2), 8) + 1):
                        tape[a] = tlast
                continue
            m = re.match(r"^([0-7]+):\s+([0-7]+)", line)
            if m:
                tlast = int(m.group(2), 8)
                if tlast:
                    tape[int(m.group(1), 8)] = tlast
    for line in out.splitlines():
        m = re.match(r"^([0-7]+): thru ([0-7]+): same as above", line)
        if m:
            if last:
                for a in range(int(m.group(1), 8), int(m.group(2), 8) + 1):
                    memory[a] = last
            continue
        m = re.match(r"^([0-7]{6})  ([01]) ([0-7]{6})  ([0-7]{6})  ", line)
        if m:
            rows.append(tuple(int(x, 8) for x in m.groups()))
            continue
        m = re.match(r"^(PC|L|AC|MQ):\s+([0-7]+)", line)
        if m:
            regs[m.group(1)] = int(m.group(2), 8)
            continue
        m = re.match(r"^([0-7]+):\s+([0-7]+)", line)
        if m:
            last = int(m.group(2), 8)
            if last:
                memory[int(m.group(1), 8)] = last
    final = (regs["PC"], regs["L"], regs["AC"], regs["MQ"])
    memory["tapes"] = tapes
    return rows, final, memory, out


def main(argv):
    src = Path(argv[1])
    sr = 0
    maxi = 200000
    extra = []
    pre = ""
    drum = False
    printer = False
    dunits = ""
    dlock = 0
    i = 2
    while i < len(argv):
        if argv[i] == "--sr":
            sr = int(argv[i + 1], 8); i += 2
        elif argv[i] == "--max":
            maxi = int(argv[i + 1]); i += 2
        elif argv[i] == "--tape":
            tape = Path(argv[i + 1]).resolve()
            extra += ["--tape", str(tape)]
            pre += f"attach ptr {tape}\n"
            i += 2
        elif argv[i] == "--dt":
            dunits = "1"; i += 1
        elif argv[i] == "--dtunits":
            dunits = argv[i + 1]; i += 2
        elif argv[i] == "--dtlock":
            for c in argv[i + 1]:
                dlock |= 1 << int(c)
            i += 2
        elif argv[i] == "--lpt":
            printer = True; i += 1
        elif argv[i] == "--drm":
            drum = True; i += 1
        elif argv[i] == "--simh-pre":
            pre += argv[i + 1].replace(";", "\n") + "\n"; i += 2
        else:
            extra.append(argv[i]); i += 1
    work = SYSTEM / "work" / os.environ.get("ORACLE_WORK", src.stem)
    work.mkdir(parents=True, exist_ok=True)
    for f in ("rtl.ptp", "simh.ptp"):
        (work / f).unlink(missing_ok=True)
    extra += ["--punch", str(work / "rtl.ptp")]
    pre += f"attach ptp {work / 'simh.ptp'}\n"
    if drum:
        words = [(n * 0o1001 + 0o123) & 0o777777 for n in range(131072)]
        for f in ("rtl.drm", "simh.drm"):
            (work / f).write_bytes(struct.pack("<131072I", *words))
        extra += ["--drm", str(work / "rtl.drm")]
        pre += f"set drm enabled\nattach drm {work / 'simh.drm'}\n"
    for c in dunits:
        u = int(c)
        for f in (f"rtl{u}.dt", f"simh{u}.dt"):
            (work / f).unlink(missing_ok=True)
        extra += [f"--dt{u}", str(work / f"rtl{u}.dt")]
        if dlock >> u & 1:
            # SIMH attaches a locked drive read-only: the file must exist
            (work / f"simh{u}.dt").write_bytes(bytes(578 * 256 * 4))
            pre += f"set dt{u} locked\n"
        pre += f"attach dt{u} {work / f'simh{u}.dt'}\n"
    if dlock:
        extra += ["--dtwlk", f"{dlock:o}"]
    if printer:
        for f in ("rtl.lpt", "simh.lpt"):
            (work / f).unlink(missing_ok=True)
        extra += ["--lpt", str(work / "rtl.lpt")]
        pre += f"attach lpt {work / 'simh.lpt'}\n"
    img = work / "prog.img"
    sim_script = work / "prog.sim"
    if src.suffix == ".img":
        # A ready-made memory image ("addr word" lines plus "start ADDR").
        text = src.read_text()
        img.write_text(text)
        deps = []
        for line in text.splitlines():
            f = line.split("#")[0].split()
            if len(f) == 2 and f[0] == "start":
                deps.append(f"dep pc {int(f[1], 8):o}")
            elif len(f) == 2:
                deps.append(f"dep {int(f[0], 8):o} {int(f[1], 8):o}")
        sim_script.write_text("\n".join(deps) + "\n")
    else:
        subprocess.run([sys.executable, str(SYSTEM / "scripts/pdp7asm.py"), str(src),
                        str(img), str(sim_script)], check=True)
    r_rows, r_final, r_mem, r_out = run_rtl(img, work, sr, extra)
    s_rows, s_final, s_mem, s_out = run_simh(sim_script, work, sr, maxi, pre)
    s_tapes = s_mem.pop("tapes", {})
    ok = True
    if len(s_rows) == 65536 and len(r_rows) > 65536:
        # SIMH keeps the last 64K history entries: align the tails.
        r_rows = r_rows[len(r_rows) - 65536:]
    n = min(len(r_rows), len(s_rows))
    for k in range(n):
        if r_rows[k] != s_rows[k]:
            print(f"{src.stem}: instruction {k} differs")
            for j in range(max(0, k - 3), min(n, k + 2)):
                print(f"  rtl  {' '.join(f'{x:o}' for x in r_rows[j])}")
                print(f"  simh {' '.join(f'{x:o}' for x in s_rows[j])}")
            ok = False
            break
    if ok and len(r_rows) != len(s_rows):
        print(f"{src.stem}: length rtl={len(r_rows)} simh={len(s_rows)}")
        ok = False
    if src.suffix == ".s":
        # A test that labels its last HLT "end," must stop there: agreement
        # with SIMH on an error path is not a pass.
        sys.path.insert(0, str(SYSTEM / "scripts"))
        import pdp7asm
        syms = pdp7asm.assemble(src.read_text())[2]
        if "end" in syms and r_final[0] != (syms["end"] + 1) & 0o17777:
            print(f"{src.stem}: halted at {r_final[0] - 1:o}, not at end ({syms['end']:o})")
            ok = False
    if ok and r_final != s_final:
        print(f"{src.stem}: final state rtl={r_final} simh={s_final}")
        ok = False
    if ok:
        diff = [a for a in set(r_mem) | set(s_mem) if r_mem.get(a, 0) != s_mem.get(a, 0)]
        if diff:
            a = min(diff)
            print(f"{src.stem}: {len(diff)} memory words differ, first {a:o}: "
                  f"rtl {r_mem.get(a, 0):o} simh {s_mem.get(a, 0):o}")
            ok = False
    for c in dunits if ok else "":
        u = int(c)
        rt = (work / f"rtl{u}.dt").read_bytes()
        rw = {k: w for k, w in enumerate(struct.unpack(f"<{len(rt) // 4}I", rt)) if w}
        sw = s_tapes.get(u, {})     # empty if SIMH detached the drive
        diff = sorted(a for a in set(rw) | set(sw) if rw.get(a, 0) != sw.get(a, 0))
        if diff:
            print(f"{src.stem}: drive {u}: {len(diff)} tape words differ, first {diff[0]:o}: "
                  f"rtl {rw.get(diff[0], 0):o} simh {sw.get(diff[0], 0):o}")
            ok = False
        else:
            print(f"{src.stem}: drive {u}: tape images match ({len(rw)} nonzero words)")
    if ok and printer:
        rl = (work / "rtl.lpt").read_bytes()
        sl = (work / "simh.lpt").read_bytes() if (work / "simh.lpt").exists() else b""
        if rl != sl:
            print(f"{src.stem}: printout differs rtl={rl!r} simh={sl!r}")
            ok = False
        else:
            print(f"{src.stem}: printout matches ({len(rl)} bytes)")
    if ok and drum:
        rd = (work / "rtl.drm").read_bytes()
        sd = (work / "simh.drm").read_bytes()[:len(rd)]
        if rd != sd:
            k = next(j for j in range(0, len(rd), 4) if rd[j:j + 4] != sd[j:j + 4]) // 4
            print(f"{src.stem}: drum images differ, first word {k:o}")
            ok = False
        else:
            print(f"{src.stem}: drum images match")
    if ok:
        rp = (work / "rtl.ptp").read_bytes() if (work / "rtl.ptp").exists() else b""
        sp = (work / "simh.ptp").read_bytes() if (work / "simh.ptp").exists() else b""
        if rp != sp:
            print(f"{src.stem}: punch output differs rtl={rp.hex()} simh={sp.hex()}")
            ok = False
        elif rp:
            print(f"{src.stem}: punch output matches ({len(rp)} frames)")
    print(f"{src.stem}: {'PASS' if ok else 'FAIL'} ({len(r_rows)} instructions; {r_out})")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
