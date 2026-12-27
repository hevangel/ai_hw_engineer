#!/usr/bin/env python3
"""Paper-tape bootstrap on the RTL with DEC's own loaders, through the ASR-33's
low-speed reader and through the high-speed reader.

For each reader: the RIM loader for that reader (PDP-8 Users Handbook, 1966)
is placed at 7756-7775 as an operator would toggle it in. It reads DEC's
binary loader tape (DEC-08-LBAA-PM, 5/10/67, RIM format). The binary loader
is then started at 7777 and reads the first section of the FOCAL, 1969 tape
(DEC-08-AJAE-PD) and halts with AC 0 (checksum good). Low-speed frames
reach the processor through the keyboard interface (device 03, KCC/KSF/KRS/
KRB); high-speed frames go through the reader (device 01, RFC/RSF/RRB).
Memory below the loaders (0000-7577) must equal SIMH's after it loads the
same section with its own loader, and the two RTL loads must agree.
Both tapes come from Cam Farnell's collection (see run_focal.py).
"""
import hashlib, os, re, subprocess, sys, zipfile
from pathlib import Path

SYSTEM = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SYSTEM / "scripts"))
import run_focal  # noqa: E402  (tape fetch and checksums)

WORK = SYSTEM / "work" / "loaders"
TB = SYSTEM / "work" / "obj_tb_top" / "Vtb_top"
RIM_LOW = [0o6032, 0o6031, 0o5357, 0o6036, 0o7106, 0o7006, 0o7510, 0o5357,
           0o7006, 0o6031, 0o5367, 0o6034, 0o7420, 0o3776, 0o3376, 0o5356]
RIM_HIGH = [0o6014, 0o6011, 0o5357, 0o6016, 0o7106, 0o7006, 0o7510, 0o5374,
            0o7006, 0o6011, 0o5367, 0o6016, 0o7420, 0o3776, 0o3376, 0o5357]


def strip_label(d: bytes) -> bytes:
    return d[d.index(b"\x1a") + 1:] if b"\x1a" in d[:200] else d


def write_hex(path: Path, mem):
    path.write_text("".join(f"{w:03x}\n" for w in mem))


def read_hex(path: Path):
    out = []
    for line in path.read_text().split():
        if line.startswith("@") or line.startswith("//"):
            continue
        out.append(int(line, 16) if all(c in "0123456789abcdefABCDEF" for c in line) else 0)
    return (out + [0] * 4096)[:4096]


def run(tag, prog, start, sw, tape_arg, tape, extra=()):
    hexf, memf, tp = WORK / f"{tag}.hex", WORK / f"{tag}.mem", WORK / f"{tag}.tape"
    write_hex(hexf, prog)
    tp.write_bytes(tape)
    r = subprocess.run([str(TB), f"+prog={hexf}", f"+start={start}", f"+sw={sw}", f"+{tape_arg}={tp}",
                        "+maxcyc=150000000", f"+memout={memf}", f"+tty={WORK / (tag + '.tty')}",
                        f"+ptp={WORK / (tag + '.ptp')}", *extra],
                       capture_output=True, text=True, timeout=3600)
    st = re.search(r"HALTSTATE ac=(\d+) l=(\d+)", r.stdout)
    pc = re.search(r"LAST rows=\d+ pc=(\d+)", r.stdout)
    return read_hex(memf), (int(st.group(1)) if st else -1), (int(pc.group(1)) if pc else -1), r.stdout


def main() -> int:
    WORK.mkdir(parents=True, exist_ok=True)
    run_focal.WORK.mkdir(parents=True, exist_ok=True)
    run_focal.fetch_tape()
    z = zipfile.ZipFile(run_focal.WORK / "camspt.zip")
    binl = strip_label(z.read("0085.PT"))
    focal = strip_label(z.read("0062.PT"))
    print(f"binary loader tape 0085.PT sha256 {hashlib.sha256(z.read('0085.PT')).hexdigest()}")
    ok = True
    results = {}
    for name, rim, arg, sw in (("low", RIM_LOW, "lsr", 0o4000), ("high", RIM_HIGH, "ptr", 0)):
        mem = [0] * 4096
        mem[0o7756:0o7776] = rim
        # RIM never halts: stop once the tape has been read.
        extra = ("+kbdone=200000",) if arg == "lsr" else ()
        m1, _, _, out1 = run(f"{name}_rim", mem, 0o7756, sw, arg, binl, extra)
        if arg == "ptr" and "watchdog" in out1:
            pass
        m2, ac, lastpc, out2 = run(f"{name}_bin", m1, 0o7777, sw, arg, focal)
        halted = "watchdog" not in out2
        good = halted and ac == 0
        print(f"{name}-speed reader: RIM loaded the binary loader, binary loader "
              f"{'halted' if halted else 'did not halt'} after pc {lastpc:o} with AC {ac:o}: "
              f"{'PASS' if good else 'FAIL'}")
        ok &= good
        results[name] = m2
    low, high = results["low"], results["high"]
    same = low[:0o7600] == high[:0o7600]
    print(f"low- and high-speed loads agree below 7600: {'PASS' if same else 'FAIL'}")
    ok &= same
    simh = os.environ.get("SIMH_PDP8")
    if simh:
        (WORK / "focal1.bin").write_bytes(focal)
        (WORK / "load.simh").write_text(f"load {WORK / 'focal1.bin'}\ne 0-7577\nexit\n")
        out = subprocess.run([simh, str(WORK / "load.simh")], capture_output=True, text=True, timeout=120).stdout
        sm = [0] * 0o7600
        cur = None
        for m in re.finditer(r"^(\d+):\s+(\d+)\s*$|^(\d+):\s+thru\s+(\d+):\s+same as above", out, re.M):
            if m.group(1):
                a, v = int(m.group(1), 8), int(m.group(2), 8)
                sm[a] = v; cur = v
            else:
                for a in range(int(m.group(3), 8), int(m.group(4), 8) + 1):
                    sm[a] = cur
        diffs = [a for a in range(0o7600) if sm[a] != low[a]]
        nz = sum(1 for v in sm if v)
        print(f"RTL memory 0000-7577 vs SIMH load: {'PASS' if not diffs else 'FAIL'} "
              f"({nz} nonzero words; {len(diffs)} differ{'; first %o' % diffs[0] if diffs else ''})")
        ok &= not diffs and nz > 1000
    print("PASS: DEC loaders through both readers" if ok else "FAIL: loader test")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
