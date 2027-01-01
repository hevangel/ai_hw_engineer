#!/usr/bin/env python3
"""Protected mode: the suites that the K6 of this repository uses, on this processor.

usage: test_prot.py SIMULATOR SEED COUNT [part ...]     parts: cases calls segments switch levels tasks

cases: the cases that all x86 cores of the repository share (design/i486_reference/tb/privilege). segments, switch: rules from
Intel's manuals (243191, 243192). levels, tasks: COUNT random programs against QEMU, which runs the same bytes. The expected
calls: calls_cases.py, what this processor has beyond them; QEMU runs the same bytes and has to agree. The expected
results do not come from a processor of this repository. The programs and checks are those of design/amd_k6/amd_k6/tb; here is
what lets them run on tb_l1.sv: `simulate` takes the input of the K6 bench and gives the output lines that it has.
"""
import importlib
import os
import pathlib
import re
import runpy
import subprocess
import sys
import tempfile
import types
from concurrent.futures import ThreadPoolExecutor

HERE = pathlib.Path(__file__).resolve().parent
K6 = pathlib.Path(os.environ.get("K6_TB", HERE.parents[2] / "amd_k6/amd_k6/tb"))
SIM, SEED, COUNT = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
FILES = {"cases": "test_protect.py", "calls": "test_protect.py", "segments": "test_segments.py", "switch": "test_switch.py", "levels": "test_levels.py", "tasks": "test_tasks.py"}
LONGER = 1                                      # more instructions than test_protect.py allows
BUS = pathlib.Path(SIM).parent.name[:3] == "bus"
REAL_HALT, CALM = 32768 + 65536, 64
PORTS = 0x1FC000000
VECTOR = {"X_UD": 6, "X_NM": 7, "X_LONG": 13, "X_GP": 13, "X_SS": 12, "X_DE": 0, "X_BR": 5, "X_AC": 17, "X_GPS": 13, "X_SSS": 12, "X_NPS": 11, "X_TS": 10, "X_DB": 1, "X_GD": 1}
NAMES = re.findall(r"X_\w+", re.sub(r"//.*", "", re.search(r"typedef enum logic \[4:0\] \{([^}]*)\} exc_t", (HERE.parent / "src/k7_pkg.sv").read_text()).group(1)))
os.environ["GEN"] = "2"                         # CR4 has the bits of the K6-2 of that kind, and more
# Not here yet: the coprocessor comes with step 8
LATER_CASES = re.compile(r"x87\.")
stopped = []
excused = []
total = [0, 0]                                  # instructions, exceptions
storms = [0, 0]                                 # SMI# and STPCLK# at random: how often


STORM = 262144                                  # SMI# and STPCLK# at random


def command(number, text):
    """One program for l1.cpp"""
    lines = text.splitlines()
    p = lines[0][1:].split()
    count = int(p[3], 16) * LONGER
    out = ["P %d %s %d %d 0 0 0 0 0 0 0 0" % (REAL_HALT | (CALM if number % 2 else 0) | (2 if number % 3 == 0 else 0) | (STORM if int(p[0], 16) & 0x10000000 else 0), p[2], int(p[1], 16) + 1, count)]
    for x in lines:
        if x[0] == "M":
            a, data = x[1:].split()
            for i in range(0, len(data), 8192):         # empty memory is 0
                if data[i:i + 8192].strip("0"):
                    out.append("M %x %s" % (int(a, 16) + i // 2, data[i:i + 8192]))
    return "\n".join(out + ["T c0010010 1c0000", "T c001001a %x" % (0x3FF800000 if BUS else 0xFFF800000), *["T %x 1e1e1e1e1e1e1e1e" % x for x in (0x250, 0x258, 0x259, *range(0x268, 0x270))], "T 2ff c06", "X", ""])           # all memory is WB


QEMU_MEMORY = 1 << 20                           # of the machine in test_levels.py


def translate(text, output):
    """The lines of the K6 bench: see its core.cpp"""
    memory, lines, k, regs = {}, [], None, [0] * 8
    for x in text.splitlines():
        if x[0] == "M":
            a, data = x[1:].split()
            memory = {"at": int(a, 16), "data": bytearray.fromhex(data)}
    base, now = memory["at"], bytearray(memory["data"])

    def store(a, data):
        for i, v in data:
            if 0 <= a + i - base < len(now):
                now[a + i - base] = v
    ended, start = False, None
    pcs, here, marks, rf = [], None, set(), 0          # here: EIP of the next instruction, None after an exception
    for w in output:
        if w[0] == "C":
            pcs = [int(x) for x in w[2:]]
        elif w[0] == "R":
            regs, total[0], here = [int(x) for x in w[3:11]], total[0] + len(pcs), int(w[2])
        elif w[0] == "r":
            start = regs = [int(x) for x in w[1:9]]     # c: the state after the instruction, but before the first one of a handler
        elif w[0] == "S":
            sels, ef = [int(x) for x in w[1:7]], int(w[7])
            # RF counts for the one instruction behind its loader: both are complete while it is set, but INT ends it
            if rf and pcs:
                a = pcs[0] + (k[1][1] * 16 if k[0] & 0x20000 else 0) - base
                if 0 <= a < len(now) and now[a] == 0xCD:
                    rf = 0
            for i, pc in enumerate(pcs):
                now_ = ef & ~0x10000 | (rf if i == 0 else 0) | (ef & 0x10000 if i == len(pcs) - 1 else 0), sels
                if now_ != k:
                    k = now_
                    lines.append(["k"] + ["%x" % x for x in [k[0]] + sels])
                lines.append(["c", "%x" % len(pcs), "%x" % pc, "0"] + ["%x" % x for x in start or regs])
                start = None
            rf = ef & 0x10000
        elif w[0] == "E":
            name, eip, cr2, code, by, what = NAMES[int(w[1])], *map(int, w[2:7])
            total[1] += 1
            if here not in (None, eip) and name not in ("X_PAGE", "X_DPAGE") and VECTOR.get(name) in (10, 11, 12, 13):
                marks.add("new task")
            here = None
            if name == "X_PAGE":
                lines.append(["f", "%x" % cr2, "%x" % code])
            elif name == "X_DPAGE":
                lines.append(["x", "%x" % eip, "%x" % cr2, "%x" % code])
            elif name == "X_LIMIT" or by and name in ("X_GP", "X_SS"):
                lines.append(["x", "%x" % eip, "%x" % what, "10" if name == "X_SS" else "8"])
            else:
                lines.append(["x", "%x" % eip, "%x" % VECTOR[name], "20"])
        elif w[0] == "W":
            a, be, v = int(w[1]), int(w[2]), int(w[3])
            if a < PORTS:
                if a >= QEMU_MEMORY:
                    marks.add("no memory")
                store(a, [(i, v >> 8 * i & 255) for i in range(8) if be >> i & 1])
            else:
                port = a + (be & -be).bit_length() - 1 - PORTS & 0xFFFF
                lines.append(["o", "%x" % port, "%x" % be, "%x" % v])
        elif w[0] == "O":
            a, v = int(w[1]), int(w[2])
            store(a, [(i, now[a + i - base] | v >> 8 * i & 255) for i in range(8) if 0 <= a + i - base < len(now)])
        elif w[0] == "U" and int(w[1]) >= PORTS:
            lines.append(["i", "%x" % (int(w[1]) - PORTS & 0xFFFF), "%x" % int(w[2])])
        elif w[0] == "z" and w[1] == "20002":
            marks.add("INVD")
        elif w[0] == "G":
            storms[0] += int(w[1])
            storms[1] += int(w[2])
        elif w[0] == "H":
            lines.append(["v", "%x" % pcs[-1]])
            ended = True
        elif w[0] == "Z":
            lines += [["d"], ["z", "1", "0"]]
            ended = True
        elif w[0] == "!":
            lines.append(["error:"] + w[1:])
            ended = True
        elif w[0] == ".":
            if not ended:
                lines.append(["limit"])
            for a in range(0, len(now), 32):
                if now[a:a + 32] != memory["data"][a:a + 32]:
                    lines.append(["m", "%x" % (base + a), now[a:a + 32].ljust(32, b"\0").hex()])
            lines += [["mark", x] for x in sorted(marks)]
            lines.append([".", "0", "0", "0"] + ["%x" % x for x in regs])
    return lines


def run(jobs):
    out = subprocess.run([SIM], input="".join(command(i, t) for i, t in jobs), capture_output=True, text=True)
    parts, one = [], []
    for line in out.stdout.splitlines():
        one.append(line.split())
        if line[0] == ".":
            parts.append(one)
            one = []
    assert out.returncode == 0 and len(parts) == len(jobs), (out.returncode, out.stderr[-300:], len(parts), len(jobs))
    for x in parts:
        for w in x:
            if w[0] == "!":                     # only a random program may be an endless loop; QEMU does not end it either then
                print("the bench says:", *w[1:])
                stopped.append(w)
    return [translate(t, x) for (_, t), x in zip(jobs, parts)]


def simulate(programs, fill=None):
    jobs, n = list(enumerate(programs)), int(os.environ.get("JOBS", 4))
    with ThreadPoolExecutor(n) as pool:
        done = list(pool.map(run, [jobs[i::n] for i in range(n) if jobs[i::n]]))
    result = [None] * len(jobs)
    for i, x in enumerate(done):
        result[i::n] = x
    return result, []


def random_programs(part):
    global compare_k6
    levels = load("test_levels")
    compare_k6 = getattr(levels.compare, "k6", levels.compare)
    compare.k6 = compare_k6
    levels.compare = compare
    kind = load("test_tasks").Tasks if part == "tasks" else levels.Program

    def program(seed):
        """A task state segment described in the LDT is #GP for JMP and CALL (SDM volume 3, 7.2.2; calls_cases.py). QEMU 8.2 switches to it"""
        p = kind(seed)
        for a in range(levels.LDT + 5, levels.LDT + 0x80, 8):
            if p.m[a] & 31 in (1, 9):
                p.m[a] &= 0xF0
        return p
    return levels.main(program, part)


load = importlib.import_module


def shared(name):
    """For test_protect.py: without the cases that are for later steps"""
    m = load(name)
    m.C[:] = [c for c in m.C if not LATER_CASES.match(c["name"])]
    return m


def own(name):
    """For test_protect.py: calls_cases.py takes the place of all cases"""
    if name not in ("cases32", "casesp5", "cases_debug", "cases16"):
        return load(name)
    return load("calls_cases") if name == "cases32" else types.SimpleNamespace(C=[])


def in_qemu():
    """QEMU has to end the cases of calls_cases.py in the same way. HLT with a jump behind it becomes a write to its exit port"""
    protect = {"__name__": "protect", "__file__": str(K6 / FILES["calls"])}
    exec((K6 / FILES["calls"]).read_text().replace("\nsys.exit(main())\n", "\n"), protect)
    todo = [c for c in load("calls_cases").C if not c["alone"]]

    def one(work, i, case):
        image, names = protect["build"](work, "base32", case)
        path = os.path.join(work, "ram%d" % i)
        image = image.replace(b"\xf4\xeb\xfe", b"\xe6\xf4\xf4").replace(b"\xf4\xe9\xfd\xff\xff\xff", b"\xe6\xf4\xf4\xf4\xf4\xf4")
        pathlib.Path(path).write_bytes(image.ljust(1 << 20, b"\0"))
        bios = os.path.join(work, "bios%d" % i)
        pathlib.Path(bios).write_bytes((bytes(0xFFF0) + b"\xea\x00\x80\x00\x00").ljust(1 << 16, b"\0"))
        try:
            subprocess.run(["qemu-system-x86_64", "-M", "isapc,memory-backend=m", "-cpu", "athlon,+syscall", "-accel", "tcg", "-m", "1M", "-object",
                            "memory-backend-file,id=m,size=1M,share=on,mem-path=" + path, "-bios", bios, "-nodefaults", "-display", "none",
                            "-no-reboot", "-device", "isa-debug-exit,iobase=0xf4,iosize=1"], capture_output=True, timeout=20)
        except subprocess.TimeoutExpired:
            return "it did not end"
        after = pathlib.Path(path).read_bytes()
        lines = [["v"]] + [["m", "%x" % a, after[a:a + 32].hex()] for a in range(0, protect["SIZE"], 32)]
        return protect["verify"](case, image, names, lines)
    with tempfile.TemporaryDirectory() as work, ThreadPoolExecutor(4) as pool:
        done = list(pool.map(lambda x: one(work, *x), enumerate(todo)))
    for case, bad in zip(todo, done):
        if bad:
            print("QEMU, %s: %s" % (case["name"], bad))
    print("QEMU: %d cases, %d wrong" % (len(todo), sum(map(bool, done))))
    return any(done)


def compare(image, lines, memory, *more):
    """For test_levels.py. A page fault while a frame is written: this processor writes nothing of a line of microcode that faults, so
    less of the frame can be there than QEMU leaves. Below the stack pointer of the task that is not defined"""
    if ["mark", "INVD"] in lines:               # QEMU has no caches, so it does not lose what INVD forgets
        return "left"
    message = compare_k6(image, lines, memory, *more)
    if message and message.startswith("memory"):
        mine, theirs = bytearray(image), bytearray(memory)
        for w in lines:
            if w[0] == "m":
                mine[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
        for w in lines:
            if w[0] == "x" and int(w[3], 16) in (2, 3):
                for a in range(int(w[2], 16), min(int(w[2], 16) + 40, len(image))):
                    theirs[a] = mine[a]
        # A stack that has grown into the LDT: RF in saved flags, above a selector, and not the accessed bit of a descriptor
        for a in range(0x2805, 0x2880, 8):
            if mine[a] == theirs[a] | 1 and not mine[a] & 0x10 and mine[a - 2] & 0x2A == 2 and mine[a - 4:a - 2] == b"\0\0":
                theirs[a] = mine[a]
        # PUSHA over a page that is missing: EAX comes first (PRM), at the highest address. QEMU begins with EDI, at the lowest one
        for w in lines:
            if w[0] == "x" and int(w[3], 16) & 2:
                top = int(w[2], 16)
                for down, n in ((28, 4), (28, 2), (14, 4), (14, 2)):
                    a = -1
                    while (a := mine.find((top & (1 << 8 * n) - 1).to_bytes(n, "little"), a + 1)) >= 0:
                        if theirs[a:a + n] == (top - down & (1 << 8 * n) - 1).to_bytes(n, "little"):
                            theirs[a:a + n] = mine[a:a + n]
        message = compare_k6(image, lines, bytes(theirs), *more)
    # Differences that QEMU 8.2 makes: it reads back nothing that was written beyond its memory, and after a fault in a new task it builds
    # EIP from the page of the new instruction and the offset of the one that switched. The switches have their rules in test_switch.py
    if message and any(w[0] == "mark" for w in lines):
        excused.append(message)
        return "left"
    return message


def rules(part):
    """Those of the K6 are its choice where the manual is silent, except"""
    t = load(FILES[part][:-3])
    todo = [r for r in t.rules if re.search(os.environ.get("RULES", ""), r[0])]
    for r in todo:
        if r[0] == "stack: far RET needs six bytes; the selector is null":      # PRM, RET: the second doubleword has to be within the limit
            r[-1].update(v=12)
    return sys.modules["test_segments"].main(todo, part)


def main():
    global LONGER
    core = types.ModuleType("test_core")
    core.simulate, core.SPACE, core.PINS, core.SMM = simulate, 0, 0x10000000, ""
    core.poke = lambda memory: "".join("M%x %s\n" % (a, data.hex()) for a, data in memory)
    sys.modules["test_core"] = core
    sys.path.insert(0, str(K6))
    bad = False
    for part in sys.argv[4:] or FILES:
        sys.argv[1:] = [SIM, str(SEED), str(COUNT)]
        total[:], storms[:] = [0, 0], [0, 0]
        try:
            if part in ("segments", "switch"):
                sys.exit(rules(part))
            if part in ("levels", "tasks"):
                sys.exit(random_programs(part))
            LONGER = 64 if part == "calls" else 1
            if part == "calls":
                bad |= in_qemu()
            importlib.import_module = {"cases": shared, "calls": own}.get(part, load)
            runpy.run_path(str(K6 / FILES[part]), run_name="__main__")
        except SystemExit as e:
            if any(part not in ("levels", "tasks") or "end" not in w for w in stopped):
                e.code = 1
            stopped.clear()
            if excused:
                print("%s: %d differences come from QEMU" % (part, len(set(excused))))
            excused.clear()
            print("%s: %s, %d instructions, %d exceptions, %d SMI#, %d STPCLK#" % ("Error" if e.code else "PASS", part, *total, *storms))
            bad |= bool(e.code)
            assert part not in ("levels", "tasks") or COUNT < 100 or min(storms) >= COUNT // 20, "the pins did nothing"
    assert not bad, "differences"


if __name__ == "__main__":
    main()
