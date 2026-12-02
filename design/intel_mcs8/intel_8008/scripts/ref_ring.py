#!/usr/bin/env python3
"""Independent, manual-derived Intel 8008 instruction model with the address ring.

Authority: Intel MCS-8 Users Manual, Nov 1973 (references/ transcription):
the 14-bit program counter is one of EIGHT 14-bit address registers that form a
circular ring. A call (CAL, taken conditional call, RST, or an interrupt-
injected RST) leaves the return address in the current register, advances the
ring pointer and loads the target into the new current register. A return
moves the pointer back by one; the register it leaves keeps its old value.
Only seven return addresses are therefore safe; an eighth nested call
overwrites the oldest one (the register that held the main program's PC).

This file does NOT share code with make_scelbal_vectors.py (SIMH-derived) or
the RTL. Decode is written from the octal opcode matrix (a b c octal digits)
instead of bit masks. It is oracle agreement, not physical-hardware evidence.

Commands
  ref_ring.py gen OUTDIR         write the ring differential vectors for tb_ring
  ref_ring.py scelbal            run the model on SCELBAL and compare with the
                                 SIMH-derived trace (build/scelbal_expected.hex)

Vector files written by `gen` (all hex, one entry per line):
  mem_all.hex    16384 bytes per program
  int_all.hex    per instruction: 0 = none, 0x100|op = jam op into T1I
  trace_all.hex  per instruction, 208 bit state after retirement (see pack())
  final_all.hex  16384 bytes per program, final memory
  lens.hex       instruction count per program
  coverage.json  per-opcode execution and branch-outcome counts
"""
import json
import random
import sys
from pathlib import Path

MASK14 = 0x3FFF
ROOT = Path(__file__).resolve().parents[1]


def in_port(port):
    """Deterministic input-port value, mirrored in tb/tb_ring.sv."""
    return ((port << 3) ^ 0x5A ^ port) & 0xFF


def length(op):
    """Instruction length in bytes (1 to 3)."""
    a, b, c = op >> 6, (op >> 3) & 7, op & 7
    if a == 0 and c in (4, 6):
        return 2
    if a == 1 and c in (0, 2, 4, 6):
        return 3
    return 1


class Machine:
    def __init__(self, mem):
        self.mem = list(mem)
        self.reg = [0] * 7          # A B C D E H L
        self.c = self.z = self.s = self.p = 0
        self.ring = [0] * 8
        self.ptr = 0
        self.halted = False
        self.out = (0, 0)
        self.depth = 0              # logical nesting depth, for reporting
        self.max_depth = 0
        self.last = None            # (opcode, taken) of the last instruction
        self.inp = in_port          # input-port function (SCELBAL ties inputs low)

    @property
    def pc(self):
        return self.ring[self.ptr]

    @pc.setter
    def pc(self, value):
        self.ring[self.ptr] = value & MASK14

    def fetch(self):
        value = self.mem[self.pc]
        self.pc += 1
        return value

    def hl(self):
        return ((self.reg[5] & 0x3F) << 8) | self.reg[6]

    def set_szp(self, v):
        v &= 255
        self.z, self.s, self.p = int(v == 0), v >> 7, int(bin(v).count("1") % 2 == 0)

    def flag(self, i):
        return (self.c, self.z, self.s, self.p)[i]

    def alu(self, kind, v):
        a = self.reg[0]
        cin = self.c
        t = [a + v, a + v + cin, a - v, a - v - cin, a & v, a ^ v, a | v, a - v][kind]
        self.c = (t >> 8) & 1 if kind in (0, 1, 2, 3, 7) else 0
        self.set_szp(t)
        if kind != 7:
            self.reg[0] = t & 255

    def call(self, target):
        # The current register already holds the return address.
        self.ptr = (self.ptr + 1) & 7
        self.pc = target
        self.depth += 1
        self.max_depth = max(self.max_depth, self.depth)

    def ret(self):
        self.ptr = (self.ptr - 1) & 7
        self.depth = max(0, self.depth - 1)

    def step(self, jam=None):
        """Execute one instruction. jam: opcode injected at T1I, PC not advanced.

        Only the opcode byte is jammed; any operand bytes come from memory at
        the un-advanced PC (documented limit of the functional interface)."""
        if self.halted and jam is None:
            raise RuntimeError("stepping a halted machine without an interrupt")
        self.halted = False
        op = jam if jam is not None else self.fetch()
        a, b, c = op >> 6, (op >> 3) & 7, op & 7
        taken = None
        if op in (0x00, 0x01, 0xFF):
            self.halted = True
        elif a == 3:
            if c == 7:
                self.reg[b] = self.mem[self.hl()]
            elif b == 7:
                self.mem[self.hl()] = self.reg[c]
            else:
                self.reg[b] = self.reg[c]
        elif a == 2:
            self.alu(b, self.mem[self.hl()] if c == 7 else self.reg[c])
        elif a == 0:
            if c in (0, 1):                       # INr / DCr; ddd=7 undefined
                if b != 7:
                    self.reg[b] = (self.reg[b] + (1 if c == 0 else -1)) & 255
                    self.set_szp(self.reg[b])
            elif c == 2:                          # rotates; b>=4 undefined
                r = self.reg[0]
                if b == 0:
                    self.c, self.reg[0] = r >> 7, ((r << 1) | (r >> 7)) & 255
                elif b == 1:
                    self.c, self.reg[0] = r & 1, (r >> 1) | ((r & 1) << 7)
                elif b == 2:
                    self.c, self.reg[0] = r >> 7, ((r << 1) | self.c) & 255
                elif b == 3:
                    self.c, self.reg[0] = r & 1, (r >> 1) | (self.c << 7)
            elif c == 3:                          # RFc (b<4) / RTc (b>=4)
                taken = self.flag(b & 3) == (b >> 2)
                if taken:
                    self.ret()
            elif c == 4:
                self.alu(b, self.fetch())
            elif c == 5:                          # RST
                self.call(b << 3)
            elif c == 6:
                v = self.fetch()
                if b == 7:
                    self.mem[self.hl()] = v
                else:
                    self.reg[b] = v
            else:                                 # RET and its aliases
                self.ret()
        else:                                     # a == 1
            if c & 1:
                port = (op >> 1) & 0x1F
                if port < 8:
                    self.reg[0] = self.inp(port)
                else:
                    self.out = (port, self.reg[0])
            else:
                lo = self.fetch()
                hi = self.fetch()
                target = ((hi & 0x3F) << 8) | lo
                taken = True if c in (4, 6) else self.flag(b & 3) == (b >> 2)
                if taken:
                    if c in (2, 6):
                        self.call(target)
                    else:
                        self.pc = target
        self.last = (op, taken)

    def pack(self):
        """208 bit trace word: matches tb_ring.sv exactly."""
        v = self.pc
        v = (v << 3) | self.ptr
        for r in self.reg:
            v = (v << 8) | r
        v = (v << 4) | (self.c << 3) | (self.z << 2) | (self.s << 1) | self.p
        for r in self.ring:
            v = (v << 14) | r
        v = (v << 13) | (self.out[0] << 8) | self.out[1]
        v = (v << 1) | int(self.halted)
        return v


TRACE_BITS = 14 + 3 + 56 + 4 + 112 + 13 + 1  # 203, padded to 208 in the file


def soup(rng, n, weights):
    """Random program bytes. weights maps opcode class name to weight."""
    pools = {
        "any": list(range(256)),
        "call": [op for op in range(256) if (op & 0xC7) in (0x46, 0x05) or (op & 0xC7) == 0x42 or (op & 0xE7) in (0x42, 0x62)],
        "ret": [op for op in range(256) if (op & 0xC7) == 0x07 or (op & 0xE7) in (0x03, 0x23)],
        "jump": [op for op in range(256) if (op & 0xC7) == 0x44 or (op & 0xE7) in (0x40, 0x60)],
        "filler": [0x08, 0x10, 0x18, 0x80, 0x88, 0xC8, 0x02, 0x04, 0x0C, 0x3C],
    }
    names = list(weights)
    wts = [weights[k] for k in names]
    out = []
    for _ in range(n):
        out.append(rng.choice(pools[rng.choices(names, wts)[0]]))
    return out


def asm(mem, base, data):
    for i, b in enumerate(data):
        mem[(base + i) & MASK14] = b


def directed_programs():
    """(name, memory, instruction_count, forced interrupts {index: op})."""
    progs = []

    def blank(fill=0x08):  # INB filler keeps execution benign
        return [fill] * 0x4000

    # Nested call chains of depth n followed by returns, including n >= 8.
    for n in list(range(1, 13)) + [15, 16, 17, 24]:
        mem = blank()
        for k in range(n):
            base = 0x100 * (k + 1)
            nxt = 0x100 * (k + 2)
            if k < n - 1:
                asm(mem, base, [0x46, nxt & 255, nxt >> 8])     # CAL next
            asm(mem, base + (3 if k < n - 1 else 0), [0x06, k + 1, 0x07])  # LAI k+1; RET
        asm(mem, 0, [0x46, 0x00, 0x01, 0x06, 0xEE, 0x00])         # CAL 100; LAI; HLT
        progs.append((f"nest{n}", mem, 4 * n + 16, {}))
    # RET underflow: pop with nothing pushed, repeatedly.
    mem = blank()
    asm(mem, 0, [0x08, 0x07])
    progs.append(("underflow", mem, 40, {}))
    # RST chain depth 1..10, each vector returns after incrementing a counter.
    mem = blank()
    for v in range(8):
        asm(mem, v * 8, [0x08, 0x08, 0x07])
    asm(mem, 0x40, [0x05 | (1 << 3), 0x05 | (2 << 3), 0x05 | (3 << 3), 0x00])
    progs.append(("rst_chain", mem, 60, {}))
    # Nested RST that never returns: depth overflows by pure RST pushes.
    mem = blank()
    for v in range(8):
        asm(mem, v * 8, [0x08, 0x05 | (((v + 1) & 7) << 3)])
    progs.append(("rst_spiral", mem, 50, {}))
    # PC wrap at 3FFFh: 1-byte, 2-byte and 3-byte instructions straddling.
    mem = blank(0x10)
    asm(mem, 0, [0x44, 0xFD, 0x3F])                               # JMP 3FFD
    asm(mem, 0x3FFD, [0x46, 0x00, 0x01])                          # CAL 100 (ret = 0000)
    asm(mem, 0x100, [0x07])
    progs.append(("wrap_call", mem, 30, {}))
    mem = blank(0x10)
    asm(mem, 0, [0x44, 0xFE, 0x3F])
    asm(mem, 0x3FFE, [0x08, 0x06])                                # INB; LAI ->operand at 0000
    asm(mem, 1, [0x44, 0xFF, 0x3F])                               # JMP 3FFF afterwards
    progs.append(("wrap_imm", mem, 30, {}))
    mem = blank(0x10)
    asm(mem, 0, [0x44, 0xFE, 0x3F])
    asm(mem, 0x3FFE, [0x44])                                      # JMP lo=3FFF, hi=0000
    mem[0x3FFF] = 0x00
    mem[0] = 0x44
    progs.append(("wrap_jmp", mem, 20, {}))
    # Interrupt injected at nesting depth 0..9 (RST k jam, then return by RET).
    for depth in (0, 3, 6, 7, 8, 9):
        mem = blank()
        for k in range(depth):
            base = 0x100 * (k + 1)
            nxt = 0x100 * (k + 2)
            asm(mem, base, [0x46, nxt & 255, nxt >> 8])
        asm(mem, 0, [0x46, 0x00, 0x01] if depth else [0x08])
        for v in range(8):
            asm(mem, v * 8, [0x0C, 0x07])                          # INC; RET
        ints = {depth + 2 + i * 3: 0x05 | ((i & 7) << 3) | 0x100 for i in range(6)}
        progs.append((f"int_depth{depth}", mem, 60 + 4 * depth, ints))
    return progs


def run_program(mem, count, ints, rng):
    """Run the model; ints maps index -> 0x100|op (forced). Returns trace data."""
    m = Machine(mem)
    trace, jams, ops = [], [], []
    for n in range(count):
        jam = None
        if n in ints:
            jam = ints[n] & 255
        elif m.halted:
            jam = 0x05 | (rng.randrange(8) << 3)            # wake with RST k
        elif rng is not None and ints.get("random") and rng.random() < ints["random"]:
            while True:
                op = rng.choice([0x05 | (rng.randrange(8) << 3)] * 3 + list(range(256)))
                if length(op) == 1:
                    jam = op
                    break
        m.step(jam)
        jams.append(0 if jam is None else 0x100 | jam)
        trace.append(m.pack())
        ops.append((m.last[0], m.last[1], jam is not None))
    return m, trace, jams, ops


def gen(outdir, seeds=24, count=20000):
    outdir = Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    rng = random.Random(8008)
    programs = []
    profiles = [
        {"any": 1},
        {"any": 1, "call": 1, "ret": 1},
        {"any": 1, "call": 3, "ret": 1},
        {"any": 1, "call": 1, "ret": 3},
        {"filler": 6, "call": 2, "ret": 1, "jump": 1},
        {"filler": 8, "call": 3, "ret": 3, "jump": 1, "any": 1},
    ]
    for k in range(seeds):
        weights = profiles[k % len(profiles)]
        mem = soup(rng, 0x4000, weights)
        programs.append((f"soup{k}", mem, count, {"random": 0.02}))
    programs += directed_programs()

    cov = {op: {"n": 0, "taken": 0, "not_taken": 0, "jam": 0} for op in range(256)}
    max_depth = 0
    with open(outdir / "mem_all.hex", "w") as fmem, open(outdir / "final_all.hex", "w") as ffin, \
            open(outdir / "int_all.hex", "w") as fint, open(outdir / "trace_all.hex", "w") as ftr, \
            open(outdir / "lens.hex", "w") as flen:
        for name, mem, n, ints in programs:
            prng = random.Random(sum(map(ord, name)) * 7919)
            m, trace, jams, ops = run_program(mem, n, ints, prng)
            max_depth = max(max_depth, m.max_depth)
            fmem.write("".join(f"{v:02x}\n" for v in mem))
            ffin.write("".join(f"{v:02x}\n" for v in m.mem))
            fint.write("".join(f"{j:03x}\n" for j in jams))
            ftr.write("".join(f"{t:052x}\n" for t in trace))
            flen.write(f"{n:08x}\n")
            for op, taken, jam in ops:
                e = cov[op]
                e["n"] += 1
                e["jam"] += int(jam)
                if taken is True:
                    e["taken"] += 1
                elif taken is False:
                    e["not_taken"] += 1
    (outdir / "progs.txt").write_text(f"{len(programs)}\n")
    assert sum(p[2] for p in programs) <= 600000, "raise the trace array size in tb_ring.sv"
    (outdir / "coverage.json").write_text(json.dumps(
        {"programs": len(programs), "instructions": sum(p[2] for p in programs),
         "max_depth": max_depth, "opcodes": {f"{k:02x}": v for k, v in cov.items()}}, indent=1))
    return cov, programs, max_depth


def conditional(op):
    a, c = op >> 6, op & 7
    return (a == 0 and c == 3) or (a == 1 and c in (0, 2))


def check_coverage(cov):
    """Per-encoding gate: every one of the 256 encodings must execute, and
    conditional encodings must execute both outcomes."""
    missing = [f"{op:02x}" for op in range(256) if cov[op]["n"] == 0]
    if missing:
        raise SystemExit(f"opcodes never executed: {missing}")
    one_sided = [f"{op:02x}" for op in range(256)
                 if conditional(op) and (cov[op]["taken"] == 0 or cov[op]["not_taken"] == 0)]
    if one_sided:
        raise SystemExit(f"conditional opcodes missing an outcome: {one_sided}")


def scelbal():
    """Compare this model with the SIMH-derived SCELBAL trace."""
    mem = [0] * 0x4000
    prog = (ROOT / "references/scelbal_sc1.bin").read_bytes()
    mem[0x40:0x40 + len(prog)] = prog
    mem[:3] = [0x44, 0x40, 0x00]
    exp = [int(x, 16) for x in (ROOT / "build/scelbal_expected.hex").read_text().split()]
    m = Machine(mem)
    m.inp = lambda port: 0
    for n in range(200000):
        m.step()
        v = m.pc
        for r in m.reg:
            v = (v << 8) | r
        v = (v << 4) | (m.c << 3) | (m.z << 2) | (m.s << 1) | m.p
        v = (v << 3) | m.ptr
        if v != exp[n]:
            raise SystemExit(f"ring model and SIMH-derived trace differ at instruction {n}")
    print(f"ring model matches the SIMH-derived trace for 200000 instructions; "
          f"max logical call depth {m.max_depth} (<= 7: SIMH's shared deviation is never exercised)")
    if m.max_depth > 7:
        raise SystemExit("SCELBAL nests deeper than seven levels")


if __name__ == "__main__":
    if len(sys.argv) >= 3 and sys.argv[1] == "gen":
        cov, programs, depth = gen(sys.argv[2])
        check_coverage(cov)
        print(f"ring vectors: {len(programs)} programs, "
              f"{sum(p[2] for p in programs)} instructions, 256/256 encodings, max depth {depth}")
    elif len(sys.argv) >= 2 and sys.argv[1] == "scelbal":
        scelbal()
    else:
        raise SystemExit(__doc__)
