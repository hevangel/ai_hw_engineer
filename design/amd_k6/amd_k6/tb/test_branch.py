#!/usr/bin/env python3
"""Branch prediction: that it changes clocks only, and that it saves them.

usage: test_branch.py SIMULATOR SEED COUNT [part ...]     parts: random clocks forget cases

random: programs of loops, calls and returns (direct, indirect, recursive, deeper than the return stack, to
other places than the call), branches that depend on data, and stores into the code at branch targets, in 16- and
32-bit code, with and without paging, against Unicorn after every instruction. A third of the runs turn some
predictions around.

clocks: clocks and wrong predictions for each round of small loops, with memory that never waits.

forget: what has to empty the branch target cache. A jump is run, the code at its target changes in one of the
ways that do not go through a store of this processor, and the jump is run again.

cases: programs against Unicorn for what random ones hardly meet: a store to the target of a branch that follows
at once, a translation that changes while nothing else empties the target cache, a fetch that goes on into
another page behind its bytes, and a RET with 16 bits in 32-bit code.
"""
import os
import random
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_core as tc                                                  # noqa: E402

CODE, DATA = 0x4000, 0x9000


def assemble(work, text, bits, org=CODE):
    path = os.path.join(work, "p")
    with open(path + ".s", "w") as f:
        f.write(".code%d\n.text\n%s" % (bits, text))
    for command in (["as", "--32", path + ".s", "-o", path + ".o"],
                    ["ld", "-m", "elf_i386", "-Ttext=0x%x" % org, "-e", "0", path + ".o", "-o", path + ".elf"],
                    ["objcopy", "-O", "binary", "-j", ".text", path + ".elf", path + ".bin"]):
        run = subprocess.run(command, capture_output=True, text=True)
        assert run.returncode == 0, run.stderr
    with open(path + ".bin", "rb") as f:
        return f.read()


class Program:
    def __init__(self, rng, d):
        self.rng, self.d, self.n = rng, d, 0
        self.r = (lambda x: "e" + x) if d else (lambda x: x)
        self.w = 4 if d else 2
        self.functions = rng.randrange(2, 7)
        self.patch = []                             # labels of immediates that stores may change

    def label(self):
        self.n += 1
        return "L%d" % self.n

    def alu(self):
        rng, r = self.rng, self.r
        regs = [r(x) for x in ("ax", "dx", "bx", "si", "di")]
        a, b = rng.choice(regs), rng.choice(regs)
        k = rng.randrange(8)
        if k == 0:
            return "add %%%s, %%%s\n" % (a, b)
        if k == 1:
            return "xor $%d, %%%s\n" % (rng.randrange(128), a)
        if k == 2:
            return "inc %%%s\n" % a
        if k == 3:
            return "mov %d, %%%s\n" % (DATA + 4 * rng.randrange(64), a)
        if k == 4:
            return "add %%%s, %d\n" % (a, DATA + 4 * rng.randrange(64))
        if k == 5:
            at = self.label()
            self.patch.append(at)
            return "%s: mov $%d, %%al\nadd %%al, %%dl\n" % (at, rng.randrange(256))
        if k == 6:
            return "imul $%d, %%%s, %%%s\n" % (rng.randrange(1, 100), a, b)
        return "ror $%d, %%%s\n" % (rng.randrange(1, 15), a)

    def body(self, level, depth):
        """Code of function `level`, which may call functions above it."""
        rng, r = self.rng, self.r
        out = ""
        for _ in range(rng.randrange(1, 7)):
            k = rng.random()
            if k < .25:
                out += "".join(self.alu() for _ in range(rng.randrange(1, 5)))
            elif k < .40:                                       # a branch over something
                skip = self.label()
                out += "test $%d, %%%s\n%s %s\n%s%s:\n" % (1 << rng.randrange(8), rng.choice(["al", "dl", "bl"]),
                                                          rng.choice(["jz", "jnz", "js", "jp"]), skip, self.alu(), skip)
            elif k < .55 and depth < 2:                         # a loop
                top, kind = self.label(), rng.randrange(5)
                inner = self.body(level, depth + 1) if rng.random() < .4 else "".join(self.alu() for _ in range(rng.randrange(0, 3)))
                out += "push %%%s\nmov $%d, %%%s\n%s:\n%s" % (r("cx"), rng.randrange(1, 12), r("cx"), top, inner)
                short = len(inner) < 100
                if kind == 0 and short:
                    out += "loop %s\n" % top
                elif kind == 1 and short:
                    out += "test $%d, %%al\n%s %s\n" % (1 << rng.randrange(8), rng.choice(["loope", "loopne"]), top)
                else:
                    out += "dec %%%s\njnz %s\n" % (r("cx"), top)
                out += "pop %%%s\n" % r("cx")
                if rng.random() < .3:
                    out += "push %%%s\nxor %%%s, %%%s\n%s %s\ninc %%%s\n%s:\npop %%%s\n" % (
                        r("cx"), r("cx"), r("cx"), "jecxz" if self.d else "jcxz", top + "z", r("ax"), top + "z", r("cx"))
            elif k < .80 and level < self.functions - 1:        # a call
                to, kind, pop = rng.randrange(level + 1, self.functions), rng.randrange(6), 0
                if rng.random() < .25:
                    pop = self.w * rng.randrange(1, 3)
                    out += "".join("push %%%s\n" % r("ax") for _ in range(pop // self.w))
                if kind == 0:
                    out += "mov $F%d_%d, %%%s\ncall *%%%s\n" % (to, pop, r("di"), r("di"))
                elif kind == 1:
                    out += "call *T%d_%d\n" % (to, pop)
                else:
                    out += "call F%d_%d\n" % (to, pop)
                out += "inc %%%s\ninc %%%s\n" % (r("si"), r("si"))     # a function may skip these
            elif k < .86:                                       # recursion, also deeper than the return stack
                out += "movb $%d, %d\ncall R\n" % (rng.choice([1, 3, 15, 16, 17, 30, 40]), DATA + 0x200)
            elif k < .90:                                       # RET as a jump
                to = self.label()
                out += "mov $%s, %%%s\npush %%%s\nret\n%s:\n" % (to, r("bx"), r("bx"), to)
            elif k < .94 and self.patch:                        # a store into code
                out += "%s %s+1\n" % (rng.choice(["incb", "decb"]), rng.choice(self.patch))
            else:
                to = self.label()
                out += rng.choice(["jmp %s\n" % to, "mov $%s, %%%s\njmp *%%%s\n" % (to, r("di"), r("di"))]) + \
                    "".join(self.alu() for _ in range(rng.randrange(0, 3))) + "%s:\n" % to
        return out

    def text(self):
        rng, r = self.rng, self.r
        main = self.body(0, 0)
        if rng.random() < .6:                                   # all of it several times
            main = "movw $%d, %d\nagain:\n%sdecw %d\njz over\njmp again\nover:\n" % (rng.randrange(2, 6), DATA + 0x204, main, DATA + 0x204)
        out, used = main + "hlt\n", set()
        for f in range(1, self.functions):
            head = self.label()
            self.patch.append(head)
            body = "%s: mov $%d, %%al\nadd %%al, %%bl\n" % (head, rng.randrange(256)) + self.body(f, 1)
            # The caller of the function goes on behind the two instructions after its call. Its return
            # address lies above that into F
            if rng.random() < .3:
                body += "addl $2, 4(%esp)\n" if self.d else "mov %sp, %di\naddw $2, %ss:2(%di)\n"
            for pop in 0, self.w, 2 * self.w:
                out += "F%d_%d:\ncall B%d\n%s\n" % (f, pop, f, "ret $%d" % pop if pop else "ret")
            out += "B%d:\n%sret\n" % (f, body)
        at, deeper = self.label(), self.label()
        out += "R: decb %d\njz %s\ncall R\n%sadd %%%s, %%%s\n%s: ret\n" % (DATA + 0x200, at, "", r("ax"), r("dx"), at)
        out += ".balign 4\n"
        for f in range(1, self.functions):
            for pop in 0, self.w, 2 * self.w:
                out += "T%d_%d: .%s F%d_%d\n" % (f, pop, "long" if self.d else "word", f, pop)
        return out


def build(work, rng):
    d = int(rng.random() < .7)
    p = Program(rng, d)
    text = p.text()
    base = rng.choice([0, 0, 0x2000, 0x13370])
    code = assemble(work, text, 32 if d else 16)
    paging = rng.random() < .5
    mode = (tc.PG if paging else 0) | (tc.WP if rng.random() < .5 else 0) | (tc.USER if paging and rng.random() < .5 else 0)
    memory = list(tc.identity()) if paging else []
    memory += [(base + CODE, code)]
    regs = [rng.getrandbits(32) for _ in range(8)]
    regs[4] = 0x200000 if d else 0xF000
    bases = [base] * 6
    cr3 = tc.PD
    sel = [8 * i + 8 | (3 if mode & tc.USER else 0) for i in range(6)]
    flags = d * 3 | rng.choice([0, 0, 0, 8, tc.IDEAL]) | rng.choice([0, 0, tc.SNOOPS]) | rng.choice([0, 0, tc.PINS])
    case = (d, code, CODE, 2, bases, regs, mode, cr3, memory)
    line = tc.head(flags, rng.getrandbits(31), CODE, 200000, mode, rng.choice([0, 5, 0xFF]), cr3, regs, 2, bases, sel) + \
        (tc.SMM if flags & tc.PINS else "") + tc.ranges(rng) + tc.poke(memory) + "E\n"
    return case, line, text


def test_random(rng, count):
    with tempfile.TemporaryDirectory() as work:
        built = [build(work, rng) for _ in range(count)]
    results, events = tc.simulate([b[1] for b in built])
    stats = dict.fromkeys(["instructions", "clocks", "faults", "fetch faults", "left", "stale", "endless"], 0)
    wrong = 0
    for i, ((case, line, text), lines) in enumerate(zip(built, results)):
        message = tc.compare(tc.Reference(), case, lines, stats)
        if message:
            wrong += 1
            if wrong < 6:
                print("branch %d: D=%d %s MODE=%x: %s" % (i, case[0], line.split("\n")[0], case[6], message))
                if os.environ.get("DUMP"):
                    open(os.environ["DUMP"], "w").write(text + "\n@@\n" + line)
    print("branch: %d programs, %s, %d wrong" % (len(built), ", ".join("%d %s" % (v, k) for k, v in stats.items()), wrong))
    print("branch events: %s" % ", ".join("%d %s" % (v, k) for v, k in zip(events, tc.EVENTS) if "branch" in k or "return" in k or "target" in k))
    return wrong


# ---- Clocks --------------------------------------------------------------------------------------

def rounds(work, body, setup=""):
    """Clocks and wrong predictions for one round of the loop `body`, which counts down ECX: from two numbers
    of rounds, each on a chip that has learnt nothing."""
    got = []
    for n in (200, 456):
        code = assemble(work, "%smov $%d, %%ecx\nmov $0x12345678, %%ebx\n.balign 16\ntop:\n%sdec %%ecx\njnz top\nhlt\n%s" % (
            setup, n, body[0], body[1]), 32)
        regs = [0, 0, 0, 0, 0x200000, 0, 0, 0]
        text = tc.head(3 | tc.IDEAL, 1, CODE, 100000, 0, 0, tc.PD, regs, 2, [0] * 6, [8 * i + 8 for i in range(6)]) + \
            tc.poke([(CODE, code)]) + "E\n"
        results, events = tc.simulate([text])
        wrong = [sum(v for v, k in zip(events, tc.EVENTS) if k == name) for name in ("branch mispredicted", "microcode branch mispredicted")]
        got.append([int(next(w for w in results[0] if w[0] == ".")[1], 16)] + wrong)
    clocks, conditional, microcode = [(b - a) / 256 for a, b in zip(*got)]
    return clocks, conditional + microcode, microcode


def test_clocks(rng, count):
    plain = lambda s: (s, "")
    random_branch = "imul $1103515245, %ebx, %ebx\nadd $12345, %ebx\ntest $0x100000, %ebx\n"
    # name, loop, clocks a round, wrong predictions a round. A taken branch that the target cache knows costs
    # nothing; a branch ends the decode clock; test with an immediate and cmp decode alone
    loops = (
        ("empty", plain(""), (1, 1), 0),
        ("taken jump", plain("jmp 1f\n.balign 16\n1:\n"), (2, 2), 0),
        ("two taken jumps", plain("jmp 1f\n.balign 16\n1: jmp 2f\n.balign 16\n.skip 4\n2:\n"), (3, 3), 0),
        # Both share an entry of the target cache: each costs a clock more
        ("two jumps in one entry", plain("jmp 1f\n.balign 16\n1: jmp 2f\n.balign 16\n2:\n"), (4, 5), 0),
        ("branch every other time", plain("test $1, %cl\njz 1f\ninc %eax\n1:\n"), (3.5, 3.5), 0),
        ("branch every third time", plain("inc %edx\ncmp $3, %edx\njne 1f\nxor %edx, %edx\n1:\n"), (3, 4.5), 0),
        ("call and return", ("call f\n", "f: ret\n"), (3, 7), 0),
        ("four deep", ("call f\n", "f: call g\nret\ng: call h\nret\nh: call i\nret\ni: ret\n"), (9, 24), 0),
        # Indirect targets are not predicted: the microcode flushes the pipeline
        ("indirect call", ("call *%esi\n", "f: ret\n"), (6, 20), 0),
        # A linear congruential generator: no pattern to learn
        ("branch at random", plain(random_branch + "jz 1f\ninc %eax\n1:\n"), (6, 10), (0.35, 0.65)),
    )
    wrong = 0
    with tempfile.TemporaryDirectory() as work:
        for name, body, (lo, hi), miss in loops:
            c, m, _ = rounds(work, body, "mov $f, %esi\n" if "indirect" in name else "")
            mlo, mhi = miss if isinstance(miss, tuple) else (miss, miss)
            bad = not (lo <= c <= hi and mlo <= m <= mhi)
            wrong += bad
            print("clocks: %-24s %6.2f clocks, %4.2f wrong predictions a round%s" % (
                name, c, m, ", expected %s to %s and %s to %s" % (lo, hi, mlo, mhi) if bad else ""))
        # The cost of a wrong prediction (OPT table 12: 1 to 4 clocks): a branch on a bit of a xorshift generator,
        # against the same code with the test of no bit, which always goes one way or always the other. So many
        # instructions lie between the one that sets the flag and the branch
        shift = "".join("mov %%ebx, %%eax\n%s $%d, %%eax\nxor %%eax, %%ebx\n" % x for x in (("shl", 13), ("shr", 17), ("shl", 5)))
        fill = lambda n: "mov %ebp, %esi\n" * n
        for between, lo, hi in (0, 3, 4), (2, 2, 3), (4, 1, 2):
            body = lambda mask, jump: (shift + fill(12) + "test $%d, %%ebx\n%s%s 1f\ninc %%edx\n1:\n" % (mask, fill(between), jump), "")
            (random_, m, _), (taken, _, _), (not_taken, _, _) = [rounds(work, body(*x)) for x in ((0x100000, "jz"), (0, "jz"), (0, "jnz"))]
            cost = (random_ - (taken + not_taken) / 2) / m
            bad = not lo <= cost <= hi
            wrong += bad
            print("clocks: a wrong prediction costs %.2f, flag set %d instructions before%s" % (
                cost, between, ", expected %s to %s" % (lo, hi) if bad else ""))
        # A second branch on the same bit: the history has the direction of the first, also after it was predicted
        # wrongly, so only the first one is ever wrong
        twice = (shift + "test $0x100000, %ebx\njz 1f\ninc %edx\n1:\nnop\nnop\ntest $0x100000, %ebx\njz 2f\ninc %edx\n2:\n", "")
        _, m, _ = rounds(work, twice)
        bad = not 0.3 <= m <= 0.7
        wrong += bad
        print("clocks: two branches on one bit, %.2f wrong a round%s" % (m, ", expected 0.3 to 0.7" if bad else ""))
        # Two branches that go opposite ways behind the same history: only their addresses tell them apart
        nine = ".balign 16\ntest $0, %ebx\njz 1f\n1:\n" * 9
        _, m, _ = rounds(work, (nine + ".balign 16\ntest $0, %ebx\njz 1f\n1:\n" + nine + ".balign 16\ntest $0, %ebx\nnop\nnop\njnz 1f\n1:\n", ""))
        bad = m > 0.1
        wrong += bad
        print("clocks: opposite branches, %.2f wrong a round%s" % (m, ", expected none" if bad else ""))
        # A RET behind a branch that is often predicted wrongly, on both ways: the pointer of the return stack is restored
        f = "f: " + shift + "test $0x100000, %ebx\njz 1f\nret\n1: ret\n"
        _, m, rom = rounds(work, ("call g\n", "g: call f\nret\n" + f))
        bad = not (m > 0.3 and rom < 0.02)
        wrong += bad
        print("clocks: returns on a wrong way, %.2f wrong a round, %.2f of them returns%s" % (m, rom, ", expected none" if bad else ""))
        # A RET that goes elsewhere has still taken its entry: the one behind it is right
        _, m, rom = rounds(work, ("call g\n", "g: call f\nnop\nnop\nret\nf: addl $2, (%esp)\nret\n"))
        bad = not 0.9 <= rom <= 1.1
        wrong += bad
        print("clocks: a RET that goes elsewhere, %.2f returns wrong a round%s" % (rom, ", expected 1" if bad else ""))
    print("clocks: %d loops, %d wrong" % (len(loops) + 7, wrong))
    return wrong


def test_forget(rng, count):
    A, B = b"\xb8\x11\x00\x00\x00\xf4", b"\xb8\x22\x00\x00\x00\xf4"       # MOV EAX, 11h or 22h; HLT
    jump = lambda at, eip=0x5000: b"\xe9" + ((at - eip - 5) & 0xFFFFFFFF).to_bytes(4, "little")
    T, R = 0x6000, tc.Rule
    # A loop first, so that the entry is filled: the jump is at 5000h every time
    def first(name, **more):
        more.setdefault("poke", [(T, A)])
        return R(name).step(jump(T), eip=0x5000, **more).step(jump(T), eip=0x5000, mode=more.get("mode", 0), eax=0x11)

    def rules():
        yield first("forget: nothing has changed").step(jump(T), eip=0x5000, eax=0x11)
        yield first("forget: an inquiry", snoop=[]).step(jump(T), eip=0x5000, snoop=[(T, 1, 1, 0)], eax=0x11).step(
            jump(T), eip=0x5000, poke=[(T, B)], eax=0x22)
        yield first("forget: WBINVD").step(b"\x0f\x09" + jump(T + 0)[:0], eip=0x7000).step(jump(T), eip=0x5000, poke=[(T, B)], eax=0x22)
        # Two other lines of the same set replace the line, then an inquiry would not find it any more
        away = first("forget: the line is replaced")
        for at, eip in (T + 0x4000, 0x7040), (T + 0x8000, 0x7080):
            away = away.step(jump(at, eip), eip=eip, poke=[(at, A)], eax=0x11)
        yield away.step(jump(T), eip=0x5000, poke=[(T, B)], eax=0x22)
        # Another translation of the target's page
        pages = lambda name, **change: first(name, mode=tc.PG, poke=list(tc.identity()) + [(T, A), (0x16000, B)])
        entry = (tc.PT + 4 * 6, (0x16000 | tc.P | tc.W | tc.U | tc.A | tc.D).to_bytes(4, "little"))
        yield pages("forget: INVLPG").step(jump(T), eip=0x5000, mode=tc.PG, poke=[entry], inv=[T], eax=0x22) if False else \
            pages("forget: INVLPG").step(b"\x0f\x01\x3d" + T.to_bytes(4, "little"), eip=0x7000, mode=tc.PG, poke=[entry]).step(
                jump(T), eip=0x5000, mode=tc.PG, eax=0x22)
        yield pages("forget: CR3").step(b"\x0f\x20\xd9\x0f\x22\xd9", eip=0x7000, mode=tc.PG, poke=[entry]).step(
            jump(T), eip=0x5000, mode=tc.PG, eax=0x22)
        yield first("forget: paging goes on", poke=list(tc.identity(p6=0x16000 | 0x67)) + [(T, A), (0x16000, B)]).step(
            jump(T), eip=0x5000, mode=tc.PG, eax=0x22)
        # A supervisor page: what was cached for level 0 is not for level 3
        yield first("forget: user level", mode=tc.PG, poke=list(tc.identity(p6=T | 0x63)) + [(T, A)]).step(
            jump(T), eip=0x5000, mode=tc.PG | tc.USER, end="f 6000 5")
        high = 0x106000
        yield R("forget: A20M#").step(jump(high), eip=0x5000, poke=[(high, A), (T, B)]).step(eip=0x7000).step(jump(high), eip=0x5000, eax=0x11).step(
            eip=0x7000, flags=0x2000).step(jump(high), eip=0x5000, flags=0x2000, eax=0x22)      # the pin takes a few clocks

    todo = list(rules())
    results, _ = tc.simulate([t for r in todo for t in r.texts()])
    wrong, at = 0, 0
    for r in todo:
        message = r.verify(results[at:at + len(r.steps)])
        at += len(r.steps)
        if message:
            wrong += 1
            print("rule %s: %s" % (r.name, message))
    print("forget: %d rules in %d programs, %d wrong" % (len(todo), at, wrong))
    return wrong


def test_cases(rng, count):
    built = []

    def add(work, text, paging=False, memory=(), eip=CODE, esp=0x200000, seed=1, ideal=True, latency=0):
        code = assemble(work, text, 32, eip)
        mode = tc.PG if paging else 0
        mem = (list(tc.identity()) if paging else []) + [(eip, code)] + list(memory)
        regs = [0, 0, 0, 0, esp, 0, 0, 0]
        sel = [8 * i + 8 for i in range(6)]
        line = tc.head(3 | (tc.IDEAL | latency << 16 if ideal else 0), seed, eip, 20000, mode, 0, tc.PD, regs, 2, [0] * 6, sel) + tc.poke(mem) + "E\n"
        built.append(((1, code, eip, 2, [0] * 6, regs, mode, tc.PD, mem), line, text))

    with tempfile.TemporaryDirectory() as work:
        # The store is not yet in memory when the branch behind it is decoded
        for pad in range(7):
            for kind in "jmp", "call", "jc":
                for seed in range(1, 4):
                    go = {"jmp": "jmp T\nback:\n", "call": "call T\n", "jc": "stc\njc T\nback:\n"}[kind]
                    end = "ret" if kind == "call" else "jmp back"
                    add(work, "mov $16, %%ecx\nxor %%ebx, %%ebx\ntop:\nmov table(,%%ecx,4), %%edi\nincb (%%edi)\n%s%sdec %%ecx\njnz top\nhlt\n"
                        ".balign 64\nT: mov $0, %%al\nadd %%al, %%bl\n%s\n.balign 4\ntable:\n.set n, 0\n.rept 17\n.if n %% 4\n.long 0x9000\n.else\n.long T+1\n"
                        ".endif\n.set n, n + 1\n.endr\n" % ("nop\n" * pad, go, end), seed=seed, ideal=seed == 1)
        # The page of the target moves to another frame: INVLPG, or CR3. Nothing else misses: all of the code of
        # both frames has been run before
        part = lambda v: b"\xb0" + bytes([v]) + b"\x00\xc3\xc3"         # MOV AL, v; ADD BL, AL; RET
        entry = tc.PT + 4 * 6
        for flush in "invlpg 0x6000", "mov %cr3, %eax\nmov %eax, %cr3":
            add(work, "xor %%ebx, %%ebx\nmov $0x16000, %%eax\ncall *%%eax\nmov $6, %%ecx\ntop:\ncall 0x6000\ncmp $4, %%ecx\njne 1f\n"
                "movl $0x16067, 0x%x\n%s\n1: dec %%ecx\njnz top\nhlt\n" % (entry, flush), paging=True,
                memory=[(0x6000, part(1)), (0x16000, part(16))])
        # Sixteen bytes to the end of a page come from the target cache; what follows is in the next one
        first = b"\x43" * 16                                       # INC EBX
        # (the line at the start of the first page is in the code cache: a fetch there would get its bytes)
        add(work, "mov $0x6000, %eax\ncall *%eax\nmov $6, %ecx\nxor %ebx, %ebx\ntop:\ncall 0x6ff0\ndec %ecx\njnz top\nhlt\n", paging=True,
            memory=[(0x6000, b"\xc3" + b"\x4b" * 31), (0x6FF0, first), (0x7000, b"\x81\xc3\x00\x01\x00\x00\xc3")])
        # Stores on a wrong way: they fault, or cross 8 bytes, while older stores wait in the queue. The branch is
        # always taken and often not predicted so; it waits for its flag, which comes late or early
        for bad in ("mov %eax, %cs:0x9100", "mov %eax, 0x9106", "mov %eax, 0x9106\nmov %eax, 0x910e\nmov %eax, %cs:0x9100",
                    "adc %eax, %edx\nmov %edx, 0x9116", "mov %eax, %cs:0x9106"):
            for slow in 0, 1, 3:
                for seed in 1, 2:
                    add(work, "mov $24, %%ecx\nmov $0x12345678, %%ebx\nxor %%edx, %%edx\ntop:\nmov %%ebx, %%eax\nshl $13, %%eax\nxor %%eax, %%ebx\n"
                        "mov %%ebx, 0x9000(,%%ecx,8)\nmov %%ecx, 0x9200(,%%ecx,8)\nmov %%ebx, 0x9304(,%%ecx,8)\n%stest $0, %%ebx\njz 1f\n%s\nmov %%eax, 0x9400\n1:\n"
                        "add 0x9304(,%%ecx,8), %%edx\ndec %%ecx\njnz top\nhlt\n" % ("imul $3, %ebx, %ebx\n" * slow, bad), seed=seed, ideal=seed == 1)
    results, _ = tc.simulate([b[1] for b in built])
    stats = dict.fromkeys(["instructions", "clocks", "faults", "fetch faults", "left", "stale", "endless"], 0)
    wrong = 0
    for i, ((case, line, text), lines) in enumerate(zip(built, results)):
        message = tc.compare(tc.Reference(), case, lines, stats)
        if message or stats["left"] + stats["stale"] + stats["endless"]:
            wrong += 1
            if wrong < 6:
                print("case %d: %s: %s" % (i, message or "not compared to the end", text.replace("\n", "; ")[:150]))
            stats.update(left=0, stale=0, endless=0)
    with tempfile.TemporaryDirectory() as work:
        for n in 0, 1, 2:
            for seed in 1, 2, 3:
                add(work, "mov $12, %%ecx\nmov $0x12345678, %%ebx\ntop:\nmov %%ebx, 0x9000(,%%ecx,8)\nmov %%ecx, 0x9200(,%%ecx,8)\n%stest $0, %%ebx\njz 1f\n"
                    "mov %%ebx, 0x1fffe\n1:\nmov %%ecx, 0x9300(,%%ecx,8)\nmov %%ebx, 0x9400(,%%ecx,8)\ninvlpg 0x20000\nadd $7, %%ebx\ndec %%ecx\njnz top\nhlt\n" %
                    ("imul $3, %ebx, %ebx\n" * n), paging=True, seed=seed, ideal=seed == 1)
        # A split store on a wrong way that finds room for its first half only: six older stores wait in the queue
        # of seven for a load that takes long. The branch is always taken, and waits for a slow result of its own,
        # which is there while the load is still out
        for between in 2, 4, 6:
            for latency in 20, 40, 80:
                for older in 5, 6:
                    stores = "".join("mov %%ecx, 0x%x(,%%ecx,8)\n" % (0x9200 + 0x100 * i) for i in range(older))
                    add(work, "mov $24, %%ecx\nmov $0x12345678, %%ebx\ntop:\nmov %%ebx, %%eax\nshl $13, %%eax\nxor %%eax, %%ebx\nmov %%ebx, %%eax\nshr $17, %%eax\n"
                        "xor %%eax, %%ebx\nmov %%ecx, %%esi\nshl $6, %%esi\ntest $0x100, %%ebx\njz 3f\ninc %%ebp\n3:\nmov 0x20000(%%esi), %%esi\n%s%stest $0, %%edi\njz 1f\n"
                        "mov %%ebx, 0x9106\n1:\ndec %%ecx\njnz top\nhlt\n" % (stores, "imul $3, %edi, %edi\n" * between), latency=latency)
    results3, _ = tc.simulate([b[1] for b in built[-18:]])
    for (case, line, text), lines in zip(built[-18:], results3):
        message = tc.compare(tc.Reference(), case, lines, stats)
        if message:
            wrong += 1
            print("case split: %s" % message)
    # A 16-bit RET in 32-bit code goes to the 16 bits that it pops, also if the return stack has more
    code = lambda v: b"\xb8" + bytes([v]) + b"\x00\x00\x00\xf4"            # MOV EAX, v; HLT
    r = tc.Rule("cases: RET with 16 bits").step(b"\xe8\x01\x00\x00\x00\xf4\x66\x68\x05\x50\x66\xc3", eip=0x15000,
                                                  poke=[(0x5005, code(0x22))], eax=0x22)
    results2, _ = tc.simulate(r.texts())
    message = r.verify(results2)
    if message:
        wrong += 1
        print("rule %s: %s" % (r.name, message))
    print("cases: %d programs, %d wrong" % (len(built) + 1, wrong))
    return wrong


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    parts = sys.argv[4:] or ["random", "clocks", "forget", "cases"]
    wrong = sum(globals()["test_" + p](random.Random(seed), count) for p in parts)
    print("FAIL" if wrong else "PASS")
    sys.exit(bool(wrong))


if __name__ == "__main__":
    tc.SIM = sys.argv[1]
    main()
