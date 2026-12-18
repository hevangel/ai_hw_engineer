#!/usr/bin/env python3
"""End-to-end regression for the SIM8-01 model.

Boots the bootstrap loader monitor (A0860-A0862), drives the documented
DATA ENTRY session through the TTY, feeds a paper tape image through the
ASR-33 reader, and verifies the loaded RAM bank content. The history of
the TTY (printer output) is returned as evidence.
"""
import subprocess
import sys
import time
import json
from pathlib import Path

system = Path(__file__).resolve().parents[1]
simulator = system / "build/obj_host/Vsim8_01"
monitor = system / "build/monitor_a0862.hex"
tape = system / "build/a0802_ramtest.tape"
expected_bin = system / "build/a0802_ramtest.hex"


def read_hex(path):
    return [int(v, 16) for v in Path(path).read_text().split()]


def main() -> int:
    if not simulator.exists():
        print("build host simulator first: scripts/run_host.sh")
        return 2
    p = subprocess.Popen([str(simulator), f"+rom={monitor}"],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    buf = ""

    def cmd(c):
        nonlocal buf
        p.stdin.write((c + "\n").encode())
        p.stdin.flush()
        buf += p.stdout.readline().decode()

    def wait_output(sub, timeout=30):
        nonlocal buf
        deadline = time.time() + timeout
        while time.time() < deadline:
            cmd("RUN 2000")
            if sub in buf:
                return True
            if "halted" not in buf:
                # monitor is waiting: blocked at an HLT, we need the start char
                pass
        return False

    cmd("RESET")
    cmd("JAM 5 1")          # RST through interrupt port -> monitor starts
    cmd("JAM 0 0")          # keep NOP on the interrupt jam bus
    # wait for the monitor to reach its first STOPPED state (HLT in TAPE)
    for _ in range(200):
        st = json.loads(buf.strip().splitlines()[-1])
        if st.get("halted"):
            break
        cmd("RUN 2000")
    # wake the monitor with the front-panel interrupt button (documented
    # alternative start), then feed the carriage return frame.
    cmd("EXT 1")
    cmd("RUN 200")
    cmd("EXT 0")
    cmd("TTYIN 13")
    # drain until the '>' prompt appears
    if not wait_output(">"):
        print("no monitor prompt; buffer so far:\n", buf[-4000:])
        p.kill()
        return 1
    print("[ok] monitor prompt printed")

    cmd("TTYIN 84")         # 'T' data entry
    # system echoes "B" -> type bank 0
    if not wait_output("B"):
        print("no bank prompt; buffer:\n", buf[-2000:])
    cmd("TTYIN 48")         # '0' bank
    # system prompts 'A' -> initial address
    if not wait_output("A"):
        print("no address prompt; buffer:\n", buf[-2000:])
    for ch in "000":
        cmd(f"TTYIN {ord(ch)}")
    for ch in "255":
        cmd(f"TTYIN {ord(ch)}")

    # start the tape reader feed
    cmd(f"TAPEFILE {tape}")
    cmd("TAPEPACE 1")
    # run until the tape is consumed (tapPos == tapLen) or timeout
    nchars = len(read_hex(tape))
    deadline = time.time() + 180
    done = False
    while time.time() < deadline:
        cmd("RUN 50000")
        try:
            last = json.loads(buf.strip().splitlines()[-1])
        except Exception:
            continue
        if last.get("tapPos", 0) >= nchars:
            done = True
            break
    if not done:
        print(f"[FAIL] tape not consumed: {last.get('tapPos')}/{nchars}")
        print("  buffer tail:", buf[-1500:])
        p.kill()
        return 1
    print(f"[ok] tape consumed ({last.get('tapPos')}/{nchars})")
    # verify RAM bank 0 content
    cmd("PAUSE")
    got = []
    for i in range(256):
        cmd(f"MEM {0x800 + i}")
        last = json.loads(buf.strip().splitlines()[-1])
        got.append(last.get("memByte", 0))
    exp = read_hex(expected_bin)[:256]
    if got == exp:
        print(f"[ok] RAM bank 0 verified (256 bytes)")
    else:
        mism = [i for i, (a, b) in enumerate(zip(got, exp)) if a != b]
        print(f"[FAIL] RAM mismatch at {len(mism)} bytes: {mism[:10]}")
        print("  got:", got[:16])
        print("  exp:", exp[:16])
        p.kill()
        return 1
    print("[ok] tape load finished")
    p.stdin.write("QUIT\n")
    p.stdin.flush()
    p.wait(timeout=3)
    return 0


if __name__ == "__main__":
    sys.exit(main())
