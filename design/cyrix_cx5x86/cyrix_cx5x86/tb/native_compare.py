#!/usr/bin/env python3
"""Run random 32-bit programs on the host x86 CPU and on the 5x86 RTL.

The host processor is the reference: registers, a data buffer and the defined
flags of every step must match. Each program also runs on the RTL with branch
prediction on and off, with a write-back cache, with paging and with interrupts.
An x86-64 Linux host that runs 32-bit static programs is required.

usage: native_compare.py SIMULATOR WORKDIR [PROGRAMS] [FIRST_SEED]
"""
import pathlib
import random
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
REGS = ["eax", "ebx", "ecx", "edx", "esi", "edi"]          # ebp takes the flags
BYTES = ["al", "bl", "cl", "dl", "ah", "bh", "ch", "dh"]
WORDS = ["ax", "bx", "cx", "dx", "si", "di"]
CF, PF, AF, ZF, SF, OF = 0x001, 0x004, 0x010, 0x040, 0x080, 0x800
ALL = CF | PF | AF | ZF | SF | OF


class Program:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.labels = 0
        self.subroutines = []

    def label(self):
        self.labels += 1
        return f".Lr{self.labels}"

    def flags(self, mask):
        # Fold the defined flags into the running hash.
        return ["pushfl", "popl %ebp", f"andl ${mask:#x}, %ebp", "addl %ebp, buf+4092",
                "roll $3, buf+4092",
                # ROL by 3 leaves OF undefined, and later steps may read flags.
                "cmpl $0x40000000, buf+4092"]

    def pick(self, size):
        return "%" + self.r.choice({1: BYTES, 2: WORDS, 4: REGS}[size])

    def size(self):
        return self.r.choice([(1, "b"), (2, "w"), (4, "l"), (4, "l")])

    def address(self):
        """A memory operand inside the buffer, and the code that sets it up."""
        kind = self.r.randrange(3)
        if kind == 0:
            return [], f"buf+{self.r.randrange(0, 4000)}"
        index = self.r.choice(["esi", "edi", "ebx"])
        scale = self.r.choice([1, 2, 4])
        setup = [f"andl ${0x3fc // scale:#x}, %{index}"]
        return setup, f"buf+{self.r.randrange(64)}(,%{index},{scale})"

    def alu(self):
        op = self.r.choice(["add", "sub", "and", "or", "xor", "adc", "sbb", "cmp", "test"])
        width, s = self.size()
        mask = ALL & ~AF if op in ("and", "or", "xor", "test") else ALL
        setup, mem = self.address()
        kind = self.r.randrange(4)
        immediate = f"${self.r.randrange(1 << (8 * width)):#x}"
        if kind == 0:
            code = f"{op}{s} {self.pick(width)}, {self.pick(width)}"
        elif kind == 1:
            code = f"{op}{s} {immediate}, {self.r.choice([self.pick(width), mem])}"
        elif kind == 2 and op != "test":
            code = f"{op}{s} {mem}, {self.pick(width)}"
        else:
            code = f"{op}{s} {self.pick(width)}, {mem}"
        return setup + [code] + self.flags(mask)

    def unary(self):
        op = self.r.choice(["inc", "dec", "neg", "not"])
        width, s = self.size()
        setup, mem = self.address()
        target = self.r.choice([self.pick(width), mem])
        return setup + [f"{op}{s} {target}"] + ([] if op == "not" else self.flags(ALL))

    def shift(self):
        op = self.r.choice(["shl", "shr", "sar", "rol", "ror", "rcl", "rcr"])
        width, s = self.size()
        count = self.r.randrange(1, 8 * width)
        setup, mem = self.address()
        target = self.r.choice([self.pick(width), mem])
        return setup + [f"{op}{s} ${count}, {target}"] + self.flags(CF if count > 1 else CF | OF)

    def double_shift(self):
        op = self.r.choice(["shld", "shrd"])
        return [f"{op}l ${self.r.randrange(1, 32)}, {self.pick(4)}, {self.pick(4)}"] + self.flags(CF | PF | ZF | SF)

    def multiply(self):
        kind = self.r.randrange(4)
        width, s = self.size()
        if kind == 0:
            return [f"{self.r.choice(['mul', 'imul'])}{s} {self.pick(width)}"] + self.flags(CF | OF)
        if kind == 1:
            return [f"imull {self.pick(4)}, {self.pick(4)}"] + self.flags(CF | OF)
        setup, mem = self.address()
        if kind == 2:
            return setup + [f"imull ${self.r.randrange(-1000, 1000)}, {mem}, {self.pick(4)}"] + self.flags(CF | OF)
        divisor = self.r.choice(["ebx", "ecx", "esi"])
        if self.r.randrange(2):
            return ["xorl %edx, %edx", f"orl $1, %{divisor}", f"divl %{divisor}", "cmpl %edx, %eax"]
        return ["cltd", f"andl $0xffff, %{divisor}", f"orl $2, %{divisor}", f"idivl %{divisor}", "cmpl %edx, %eax"]

    def bits(self):
        kind = self.r.randrange(3)
        if kind == 0:
            src = self.r.choice(["ebx", "ecx", "edx"])
            return [f"orl $0x10000, %{src}", f"{self.r.choice(['bsf', 'bsr'])}l %{src}, {self.pick(4)}"] + self.flags(ZF)
        op = self.r.choice(["bt", "bts", "btr", "btc"])
        if kind == 1:
            return [f"{op}l ${self.r.randrange(32)}, {self.pick(4)}"] + self.flags(CF)
        index = self.r.choice(["esi", "edi", "edx"])
        return [f"andl $0x1fff, %{index}", f"{op}l %{index}, buf+128"] + self.flags(CF)

    def moves(self):
        choices = [
            [f"movzbl {self.pick(1)}, {self.pick(4)}"],
            [f"movswl {self.pick(2)}, {self.pick(4)}"],
            [f"xchgl {self.pick(4)}, {self.pick(4)}"],
            [f"xchgb {self.pick(1)}, {self.pick(1)}"],
            [f"leal {self.r.randrange(100)}({self.pick(4)},{self.pick(4)},4), {self.pick(4)}"],
            ["cbw"], ["cwde"], ["cwd"], ["cltd"], ["lahf"], ["clc"], ["stc"], ["cmc"],
            [f"set{self.r.choice(['z', 'nz', 'c', 'nc', 'l', 'ge', 's', 'o', 'be'])} {self.pick(1)}"],
            [f"bswapl {self.pick(4)}"],
        ]
        setup, mem = self.address()
        choices += [setup + [f"xchgl {self.pick(4)}, {mem}"], setup + [f"movw {self.pick(2)}, {mem}"],
                    setup + [f"movsbl {mem}, {self.pick(4)}"], setup + [f"movl {mem}, {self.pick(4)}"],
                    setup + [f"movl {self.pick(4)}, {mem}"], setup + [f"movb {self.pick(1)}, {mem}"]]
        return self.r.choice(choices)

    def exchange_add(self):
        width, s = self.size()
        setup, mem = self.address()
        lock = self.r.random() < 0.3
        target = mem if lock or self.r.randrange(2) else self.pick(width)
        op = self.r.choice(["xadd", "cmpxchg"])
        code = f"{'lock ' if lock else ''}{op}{s} {self.pick(width)}, {target}"
        equal = [f"mov{s} {target}, %{ {1: 'al', 2: 'ax', 4: 'eax'}[width]}"] if op == "cmpxchg" and self.r.randrange(2) else []
        return setup + equal + [code] + self.flags(ALL)

    def decimal(self):
        op, mask = self.r.choice([("daa", CF | PF | AF | ZF | SF), ("das", CF | PF | AF | ZF | SF),
                                  ("aaa", CF | AF), ("aas", CF | AF), ("aam", PF | ZF | SF),
                                  ("aad", PF | ZF | SF)])
        # AF and CF feed these, so set them from a known addition first.
        lead = [f"movl ${self.r.randrange(1 << 16):#x}, %eax", f"addb ${self.r.randrange(256):#x}, %al"]
        return lead + [op] + self.flags(mask)

    def stack(self):
        a, b = self.pick(4), self.pick(4)
        return self.r.choice([
            [f"pushl {a}", f"popl {b}"],
            [f"pushl {a}", f"pushl {b}", f"popl {a}", f"popl {b}"],
            [f"pushw {self.pick(2)}", f"popw {self.pick(2)}"],
            [f"pushl {a}", f"movl (%esp), {b}", f"addl {b}, (%esp)", f"popl {a}"],
            ["pushal", "movl $1, %eax", "popal"],
            [f"pushl buf+{self.r.randrange(1000)}", f"popl buf+{self.r.randrange(1000)}"],
            [f"pushl {a}", "movl %esp, %ebp", f"addl 0(%ebp), {b}", "addl $4, %esp"],
            ["pushl %ebp", "enter $16, $0", f"movl {a}, -4(%ebp)", f"movl -4(%ebp), {b}", "leave", "popl %ebp"],
        ])

    def bound(self):
        return ["movl $-100, buf+2000", "movl $100, buf+2004", "andl $63, %edx", "boundl %edx, buf+2000"]

    def chase(self):
        return ["andl $0x3fc, %esi", "movl buf(%esi), %esi", "andl $0x3fc, %esi", f"addl buf(%esi), {self.pick(4)}",
                "movl %esi, %ebx", "andl $0x3ff, %ebx", f"movb buf(%ebx), {self.pick(1)}"]

    def table(self):
        return ["pushl %ebx", "movl $buf, %ebx", "xlatb", "popl %ebx"]

    def string(self):
        width, s = self.r.choice([(1, "b"), (2, "w"), (4, "l")])
        source = self.r.randrange(0, 512) * 2
        target = 2048 + self.r.randrange(0, 256) * 4
        count = self.r.randrange(0, 12)
        op = self.r.choice(["movs", "stos", "lods", "scas", "cmps"])
        prefix = {"movs": "rep ", "stos": "rep ", "lods": "", "scas": "repne ", "cmps": "repe "}[op]
        code = ["pushl %esi", "pushl %edi", "pushl %ecx", f"movl $buf+{source}, %esi",
                f"movl $buf+{target}, %edi", f"movl ${count}, %ecx", "cld", f"{prefix}{op}{s}"]
        if op in ("scas", "cmps"):
            code += self.flags(ALL) + ["addl %ecx, buf+4092"]
        return code + ["popl %ecx", "popl %edi", "popl %esi"]

    def simple(self):
        return self.r.choice([self.alu, self.alu, self.alu, self.unary, self.shift, self.double_shift,
                              self.multiply, self.bits, self.moves, self.moves, self.exchange_add,
                              self.decimal, self.stack, self.bound, self.chase, self.table, self.string])()

    def branch(self, depth):
        skip = self.label()
        cond = self.r.choice(["z", "nz", "c", "nc", "s", "ns", "o", "l", "g", "a", "be", "p"])
        return [f"testl ${self.r.randrange(1, 1 << 8)}, {self.pick(4)}", f"j{cond} {skip}"] + \
            self.block(depth + 1, 3) + [f"{skip}:"]

    def loop(self, depth):
        top = self.label()
        count = self.r.randrange(2, 9)
        body = self.block(depth + 1, 3)
        if self.r.randrange(2):
            # LOOP with a short body; the counter is saved around anything longer.
            return ["pushl %ecx", f"movl ${count}, %ecx", f"{top}:", "pushl %ecx"] + body + \
                ["popl %ecx", "decl %ecx", f"jnz {top}", "popl %ecx"]
        return ["pushl %ecx", f"movl ${count}, %ecx", f"{top}:", f"addl %ecx, %{self.r.choice(['eax', 'ebx', 'edx', 'edi'])}",
                f"loop {top}", "popl %ecx"]

    def call(self, depth):
        kind = self.r.randrange(4)
        if not self.subroutines or (len(self.subroutines) < 6 and self.r.randrange(2)):
            name = self.label()
            pops = self.r.choice([0, 0, 4])
            body = self.block(2, 3)
            self.subroutines.append((name, pops, [f"{name}:"] + body + [f"ret ${pops}" if pops else "ret"]))
        name, pops, _ = self.r.choice(self.subroutines)
        argument = ["pushl %eax"] if pops else []
        if kind == 0:
            # A code address goes only through memory, which is cleared again.
            return argument + [f"movl $BASE+{name}, buf+4000", "call *buf+4000", "movl $0, buf+4000"]
        return argument + [f"call {name}"]

    def switch(self):
        names = [self.label() for _ in range(4)]
        end = self.label()
        index = self.r.choice(["eax", "ebx", "edx"])
        code = [f"pushl %{index}", f"andl $3, %{index}"]
        code += [f"movl $BASE+{n}, buf+{4004 + 4 * i}" for i, n in enumerate(names)]
        code += [f"jmp *buf+4004(,%{index},4)"]
        for n in names:
            code += [f"{n}:", f"addl ${self.r.randrange(1000)}, %edi", f"jmp {end}"]
        return code + [f"{end}:", f"popl %{index}"] + \
            [f"movl $0, buf+{4004 + 4 * i}" for i in range(4)]

    def block(self, depth, length):
        code = []
        for _ in range(self.r.randrange(1, length + 1)):
            kind = self.r.randrange(12) if depth < 2 else 11
            if kind == 0:
                code += self.branch(depth)
            elif kind == 1:
                code += self.loop(depth)
            elif kind == 2:
                code += self.call(depth)
            elif kind == 3:
                code += self.switch()
            else:
                code += self.simple()
        return code

    def source(self):
        body = []
        for _ in range(40):
            body += self.block(0, 3)
        # Run the body several times so that the predictor sees it warm.
        lines = [f"movl ${self.r.randrange(1 << 32):#x}, %{reg}" for reg in REGS]
        lines += ["movl $3, passes", ".Lpass:"] + body + ["decl passes", "jnz .Lpass", "jmp finish"]
        for _, _, code in self.subroutines:
            lines += code
        data = [f"{self.r.randrange(1 << 32):#010x}" for _ in range(256)]
        return "\n".join(lines), data


def build(work, program, data):
    (work / "body.inc").write_text(program + "\n")
    (work / "data.inc").write_text("".join(f"    .long {word}\n" for word in data))

    def run(*command):
        subprocess.run(command, check=True, cwd=work)

    run("as", "--32", "--defsym", "NATIVE=1", "-I", str(work), str(HERE / "random.s"), "-o", "native.o")
    run("ld", "-m", "elf_i386", "-o", "native", "native.o")
    images = {}
    for name, symbols in VARIANTS.items():
        defsym = [f"--defsym={key}={value}" for key, value in symbols.items()]
        run("as", "--32", *defsym, "-I", str(work), "-I", str(HERE), str(HERE / "random.s"), "-o", "rtl.o")
        run("ld", "-m", "elf_i386", "-e", "0", "-Ttext", "0", "--section-start=.reset=0xfff0",
            "--oformat", "binary", "-o", "rtl.bin", "rtl.o")
        run(sys.executable, str(HERE / "build_image.py"), "rtl.bin", f"{name}.hex")
        images[name] = work / f"{name}.hex"
    return images


VARIANTS = {
    "plain": {"NATIVE": 0, "PREDICT": 0, "WRITEBACK": 0, "PAGING": 0, "TIMER": 0},
    "predict": {"NATIVE": 0, "PREDICT": 7, "WRITEBACK": 0, "PAGING": 0, "TIMER": 0},
    "writeback": {"NATIVE": 0, "PREDICT": 7, "WRITEBACK": 1, "PAGING": 0, "TIMER": 0},
    "paging": {"NATIVE": 0, "PREDICT": 7, "WRITEBACK": 1, "PAGING": 1, "TIMER": 397},
}


def main():
    simulator = pathlib.Path(sys.argv[1]).resolve()
    work = pathlib.Path(sys.argv[2])
    work.mkdir(parents=True, exist_ok=True)
    count = int(sys.argv[3]) if len(sys.argv) > 3 else 20
    first = int(sys.argv[4]) if len(sys.argv) > 4 else 1
    totals = {name: [0, 0, 0, 0] for name in VARIANTS}
    for seed in range(first, first + count):
        program, data = Program(seed).source()
        images = build(work, program, data)
        native = subprocess.run([work / "native"], capture_output=True, check=True, timeout=10).stdout
        expected = [f"{int.from_bytes(native[i:i + 4], 'little'):08x}" for i in range(0, len(native), 4)]
        for name, image in images.items():
            result = subprocess.run([simulator, f"+image={image}", f"+wait={seed % 4}", f"+seed={seed}"],
                                    capture_output=True, text=True, timeout=600)
            got = [line.split()[1] for line in result.stdout.splitlines() if line.startswith("OUT ")]
            if "EXIT 0" not in result.stdout or got != expected:
                wrong = [i for i, (a, b) in enumerate(zip(got, expected)) if a != b][:4]
                raise SystemExit(f"FAIL: seed {seed} {name}: {len(got)}/{len(expected)} words, "
                                 f"first differences {[(i, got[i], expected[i]) for i in wrong]}\n"
                                 f"{result.stdout[-600:]}")
            stats = dict(field.split("=") for field in result.stdout.split("STATS ")[1].split("\n")[0].split())
            for index, key in enumerate(("cycles", "retired", "mispredicted", "interrupts")):
                totals[name][index] += int(stats[key])
    for name, (cycles, retired, wrong, interrupts) in totals.items():
        print(f"  {name:10} {cycles / retired:.2f} clocks per instruction, {retired} retired, "
              f"{wrong} mispredicted, {interrupts} interrupts")
    print(f"PASS: {count} random programs match the host CPU in {len(VARIANTS)} configurations")


if __name__ == "__main__":
    main()
