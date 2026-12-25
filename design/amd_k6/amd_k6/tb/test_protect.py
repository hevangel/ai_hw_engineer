#!/usr/bin/env python3
"""The protection cases of design/i486_reference/tb/privilege on the K6.

usage: test_protect.py SIMULATOR [-v]

The cases, their environment and the expected results are shared by all x86 cores of this
repository; each names the section of Intel's manual that it comes from. The program starts in
real mode at 0:8000h. LATER lists what the K6 cannot do yet; those cases run, but do not count.
"""
import importlib
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
CASES = os.path.join(HERE, "../../../i486_reference/tb/privilege")
sys.path.insert(1, CASES)
sys.dont_write_bytecode = True
from test_core import poke, simulate                        # noqa: E402

SIZE = 0x13000
# Steps 5d (debug, model specific registers) and 6 (x87)
LATER = re.compile(r"^(dbg|x87\.|p5\.(rd|wr)|p5\.dr4-without|task\.dr7-)|(cpl3|v86\.iopl3)[.-]mov-(r-dr7|dr0-r)")
# Results in which the K6 differs from the processor that a case cites
DIFFERS = {"vme.popf-cannot-set-if": dict(m514=0xB0002)}    # specification A43: a fault saves RF = 1
verbose = "-v" in sys.argv


def build(work, base, case):
    path = os.path.join(work, base[0] + re.sub(r"[^\w.-]", "_", case["name"]))
    text = lambda name: open(os.path.join(CASES, name + ".s")).read()
    source = "".join(".set %s, 1\n" % s.upper() for s in ("paging", "notr") if case.get(s)) + text(base) + \
        "\ntest0:\n" + case["entry"] + "\n" + case["body"] + "\n.code32\n" + text(base + "_tail")
    for label in "task_b", "task_v":
        if not re.search(label + r"\s*[:=]", case["body"]):
            source += "\n.set %s, test0\n" % label
    with open(path + ".s", "w") as f:
        f.write(source)
    for command in (["as", "--32", path + ".s", "-o", path + ".o"],
                    ["ld", "-m", "elf_i386", "-Ttext=0", "-e", "0", path + ".o", "-o", path + ".elf"],
                    ["objcopy", "-O", "binary", "-j", ".text", path + ".elf", path + ".bin"]):
        subprocess.run(command, check=True, stderr=subprocess.DEVNULL if command[0] == "ld" else None)
    names = {}
    for line in subprocess.check_output(["nm", path + ".elf"], text=True).splitlines():
        value, _, name = line.split()
        names[name] = int(value, 16)
    with open(path + ".bin", "rb") as f:
        return f.read(), names


def program(image, ideal):
    return "P%x 1 8000 200 0 0 0\nR0 0 0 0 0 0 0 0 0\nS0 0 0 0 0 0 0 0 0 0 0 0\nX2 0 3FF\n" % (0x3000000 | ideal) + \
        poke([(0, image + bytes(SIZE - len(image)))]) + "E\n"


def verify(case, image, names, lines):
    memory = bytearray(image + bytes(SIZE - len(image)))
    for w in lines:
        if w[0] == "m" and int(w[1], 16) < SIZE:
            memory[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
    word = lambda a: int.from_bytes(memory[a:a + 4], "little")
    if any(w[0] == "z" and w[1:3] == ["1", "0"] for w in lines):
        end = "STOP"
    else:
        end = "HALT" if any(w[0] == "v" for w in lines) else "none"
    got = dict(end=end, vec=word(0x504) if word(0x500) else None, err=word(0x508), mark=word(0x53C) & 1,
               ivt=word(0x534) & 1, io=sum(w[0] in "io" for w in lines))
    bad = []
    for key, want in dict(dict(end="HALT"), **dict(case["exp"], **DIFFERS.get(case["name"], {}))).items():
        have = word(int(key[1:], 16)) if re.fullmatch("m[0-9a-f]+", key) else got[key]
        if isinstance(want, str) and want in names:
            want = names[want]
        if re.fullmatch("m5[45][0-9a-f]", key) and want in (0, 1) and "setz" in case["body"]:
            have &= 0xFF
        if have != want:
            bad.append("%s: want %s, got %s" % tuple(hex(x) if isinstance(x, int) else x for x in (key, want, have)))
    if bad:
        bad.append(str({k: hex(v) if isinstance(v, int) else v for k, v in got.items()}))
        if word(0x55C):
            bad.append("then %x(%x) at %x" % (word(0x554), word(0x558), word(0x55C)))
    return "; ".join(bad)


def main():
    cases = []
    for base, module in ("base32", "cases32"), ("base32", "casesp5"), ("base32", "cases_debug"), ("base16", "cases16"):
        cases += [(base, c) for c in importlib.import_module(module).C if c["only"] in (None, "486")]
    with tempfile.TemporaryDirectory() as work, ThreadPoolExecutor(4) as pool:
        built = list(pool.map(lambda c: build(work, *c), cases))
        texts = [program(image, ideal) for image, _ in built for ideal in (0x40, 0)]
        parts = [texts[i::4] for i in range(4)]
        done = [r[0] for r in pool.map(simulate, parts)]
    results = [None] * len(texts)
    for i, part in enumerate(done):
        results[i::4] = part
    wrong = later = 0
    for i, ((base, case), (image, names)) in enumerate(zip(cases, built)):
        bad = [b for b in (verify(case, image, names, r) for r in results[2 * i:2 * i + 2]) if b]
        if LATER.search(case["name"]):
            later += 1
            if verbose:
                print("LATER", base, case["name"], bad[:1])
            continue
        if bad:
            wrong += 1
            print("%s %s: %s <%s>" % (base, case["name"], bad[0], case["src"]))
    print("protection: %d cases, %d for later, %d wrong" % (len(cases) - later, later, wrong))
    print("FAIL" if wrong else "PASS")
    return bool(wrong)


sys.exit(main())
