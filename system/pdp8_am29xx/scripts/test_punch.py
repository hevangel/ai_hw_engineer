#!/usr/bin/env python3
"""ASR-33 low-speed punch: DEC's Binary Punch-Teletype program
(DEC-08-YX1A-PB, 10/1/69, Cam Farnell's tape 0083) punches a block of
memory through the teleprinter, and the punched tape is read back.

On the RTL: the RIM loader at 7756 reads DEC's binary loader (0085) through
the low-speed reader; the binary loader then reads the first section of
FOCAL, 1969 (0062) and the Binary Punch (0083). The Binary Punch is
started at 7465 as its label says. It punches leader and halts; at its
halts the operator keys the number of blocks, the starting address and the
final address (+swseq). Every byte the teleprinter sends is the punched tape.

The tape is then read back by the binary loader, through the low-speed
reader, into memory whose block has been cleared: the loader must halt
with AC 0 (checksum good) and the block must equal what was punched.
With SIMH_PDP8 the same programs run on SIMH (loaded with its BIN loader,
switches deposited at the same halts, teleprinter in 8-bit mode on a
telnet console) and the punched bytes must be identical.
"""
import os, re, socket, subprocess, sys, time, zipfile
from pathlib import Path

SYSTEM = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SYSTEM / "scripts"))
import run_focal  # noqa: E402
import test_loaders as tl  # noqa: E402

WORK = SYSTEM / "work" / "punch"
FIRST, LAST = 0o0200, 0o3777      # block punched: FOCAL's code
# The program punches leader, then halts for the number of blocks, the
# block's starting address and its final address (7465-7477), punches the
# block, checksum and trailer, and halts at 7526.
SWSEQ = [1, FIRST, LAST]


def simh_punch(focal: bytes, bpunch: bytes):
    port = 24000 + os.getpid() % 2000
    (WORK / "focal1.bin").write_bytes(focal)
    (WORK / "bpunch.bin").write_bytes(bpunch)
    cmds = [f"set cpu 4k", "set cpu noidle", f"set console telnet={port}", "set tto 8b",
            f"load {WORK / 'focal1.bin'}", f"load {WORK / 'bpunch.bin'}", "dep sr 1", "go 7465"]
    for v in SWSEQ:
        cmds += [f"dep sr {v:o}", "cont"]
    cmds += ["e pc", "exit"]
    ini = WORK / "punch.simh"
    ini.write_text("\n".join(cmds) + "\n")
    sim = subprocess.Popen([os.environ["SIMH_PDP8"], str(ini)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    for _ in range(100):
        try:
            sock = socket.create_connection(("127.0.0.1", port), timeout=5)
            break
        except OSError:
            time.sleep(0.1)
    else:
        sim.kill()
        raise RuntimeError("SIMH console did not open")
    sock.sendall(b"\xff\xfb\x00\xff\xfd\x00")    # binary mode both ways
    raw = bytearray()
    sock.settimeout(1.0)
    while True:
        try:
            d = sock.recv(65536)
        except socket.timeout:
            if sim.poll() is not None:
                break
            continue
        if not d:
            break
        raw += d
    sim.wait(timeout=60)
    out, i = bytearray(), 0
    while i < len(raw):              # strip telnet commands
        if raw[i] == 255 and i + 1 < len(raw):
            c = raw[i + 1]
            if c == 255:
                out.append(255); i += 2; continue
            i += 3 if c in (251, 252, 253, 254) else 2
            continue
        out.append(raw[i]); i += 1
    text = out.decode("latin-1")
    # SIMH's console banner precedes the machine's output.
    k = text.find("device\r\n\n")
    out = out[k + 9:] if k >= 0 else out
    # ... and its message when the console closes follows it.
    e = bytes(out).rfind(b"\r\nDisconnected from the PDP-8 simulator")
    out = out[:e] if e >= 0 else out
    return bytes(out), sim.stdout.read().decode("latin-1")


def main() -> int:
    WORK.mkdir(parents=True, exist_ok=True)
    tl.WORK = WORK
    run_focal.WORK.mkdir(parents=True, exist_ok=True)
    run_focal.fetch_tape()
    z = zipfile.ZipFile(run_focal.WORK / "camspt.zip")
    binl = tl.strip_label(z.read("0085.PT"))
    focal = tl.strip_label(z.read("0062.PT"))
    bpunch = tl.strip_label(z.read("0083.PT"))
    ok = True
    mem = [0] * 4096
    mem[0o7756:0o7776] = tl.RIM_LOW
    m1, _, _, _ = tl.run("rim", mem, 0o7756, 0o4000, "lsr", binl, ("+kbdone=200000",))
    m2, ac2, _, _ = tl.run("focal", m1, 0o7777, 0o4000, "lsr", focal)
    m3, ac3, _, _ = tl.run("bpunch", m2, 0o7777, 0o4000, "lsr", bpunch)
    ok &= ac2 == 0 and ac3 == 0
    sq = WORK / "swseq.hex"
    sq.write_text("".join(f"{v:03x}\n" for v in SWSEQ))
    m4, _, pc4, out4 = tl.run("punch", m3, 0o7465, 1, "lsr", b"", (f"+swseq={sq}",))
    tape = (WORK / "punch.tty").read_bytes()
    halts = out4.count("CONTINUE")
    good = "watchdog" not in out4 and halts == len(SWSEQ) and len(tape) > 0
    print(f"Binary Punch: {len(tape)} bytes punched, halted after pc {pc4:o} "
          f"({halts} operator halts): {'PASS' if good else 'FAIL'}")
    ok &= good
    # Read the tape back into a cleared block, from its leader as an
    # operator loads it: the program's first TLS punches one null ahead of
    # the leader, and DEC's binary loader takes a null before the leader as
    # data (it then halts with a checksum error, on SIMH as on the RTL).
    m5 = list(m1)
    m6, ac6, _, out6 = tl.run("readback", m5, 0o7777, 0o4000, "lsr", tape[tape.index(0o200):])
    same = m6[FIRST:LAST + 1] == m3[FIRST:LAST + 1]
    nz = sum(1 for v in m3[FIRST:LAST + 1] if v)
    good = "watchdog" not in out6 and ac6 == 0 and same and nz > 1000
    print(f"read back by the binary loader: AC {ac6:o}, block {FIRST:04o}-{LAST:04o} "
          f"({nz} nonzero words) {'identical' if same else 'differs'}: {'PASS' if good else 'FAIL'}")
    ok &= good
    if os.environ.get("SIMH_PDP8"):
        stape, log = simh_punch(focal, bpunch)
        pcs = re.findall(r"^PC:\s+([0-7]+)", log, re.M)
        pc = pcs[-1] if pcs else None
        # SIMH sends a teleprinter character when its output completes, and
        # the program halts right after its last TLS, so SIMH never sends the
        # last trailer frame; the RTL hands each frame to the punch at TLS,
        # as the ASR-33 starts punching then.
        same = stape == tape[:-1] and tape[-1] == 0o200
        print(f"punched tape vs SIMH: {'PASS' if same else 'FAIL'} (rtl {len(tape)} bytes, simh {len(stape)}{', identical but for the last trailer frame' if same else ''}"
              f"{'' if same else ', first difference at %d' % next((i for i in range(min(len(tape), len(stape))) if tape[i] != stape[i]), min(len(tape), len(stape)))}"
              f"; SIMH stopped at {pc or '?'})")
        ok &= same and pc == "07527"
    print("PASS: low-speed punch" if ok else "FAIL: low-speed punch")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
