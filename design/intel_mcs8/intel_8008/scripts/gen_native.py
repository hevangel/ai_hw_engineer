#!/usr/bin/env python3
"""Expected pin-level sequence and machine-cycle ledger for intel_8008_native.

Independent of the RTL: instruction semantics come from ref_ring.Machine (the
manual-derived model) and the bus cycles / T-state counts below are written
from the MCS-8 manual's per-instruction state table (opcode octal digits a b c),
not from the sideband logic in src/intel_8008.sv.

Usage
  gen_native.py OUTDIR    write vectors for tb/tb_native.sv and the ledger
                          spec/native_ledger.md; exits non-zero if the cycle
                          decomposition disagrees with the manual state counts.

Clock abstraction (see spec): every 8008 state lasts two clk periods. The
generator emits one expected line per STATE: {S2 S1 S0, D-bus drive, D value}.
SYNC (high in phase 0) is checked by the testbench itself.

Vector files (hex, one entry per line, programs concatenated):
  mem_all.hex   16384 bytes per program      final_all.hex  final memory
  exp.hex       3 digits per state: s[11:9] oe[8] d[7:0]
  stim.hex      1 digit per state: bit0/bit1 phase-0 ready/int noise,
                bit2/bit3 phase-1 (sampled) ready/int
  jam.hex       jammed opcodes in order of T1I cycles
  outs.hex      expected OUT writes {port[12:8], data[7:0]}, 4 digits
  lens.hex      per program: states, jams, outs (3 lines, 8 digits each)
"""
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import ref_ring as rr  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
MASK14 = 0x3FFF
S_WAIT, S_T3, S_T1, S_STOP, S_T2, S_T4, S_T1I, S_T5 = 0, 1, 2, 3, 4, 5, 6, 7
NAME = {S_WAIT: "WAIT", S_T3: "T3", S_T1: "T1", S_STOP: "STOPPED", S_T2: "T2",
        S_T4: "T4", S_T1I: "T1I", S_T5: "T5"}
CC = {"PCI": 0, "PCR": 2, "PCC": 1, "PCW": 3}   # {D7,D6} sent in T2


def manual_states(op, taken):
    """Total states per the manual's table (INSTRUCTION CODING, # OF STATES)."""
    a, b, c = op >> 6, (op >> 3) & 7, op & 7
    if op in (0x00, 0x01, 0xFF):
        return 4
    if a == 3:
        return 8 if c == 7 else (7 if b == 7 else 5)
    if a == 2:
        return 8 if c == 7 else 5
    if a == 1:
        if c & 1:
            return 8 if ((op >> 4) & 3) == 0 else 6   # INP 8, OUT 6
        return 11 if taken else 9
    if c == 6:
        return 9 if b == 7 else 8
    if c == 4:
        return 8
    if c == 3:
        return 5 if taken else 3
    return 5   # INr/DCr, rotates, RET, RST and undefined (NOP-like) encodings


def cycles(m, op, jam):
    """Bus cycles of the next instruction from the PRE-state of machine m.

    Each cycle: dict(t=type, addr, ex=#T4/T5 states, data=T1/T3 byte if any)."""
    pc = m.pc
    nxt = pc if jam else (pc + 1) & MASK14
    hl = m.hl()
    a, b, c = op >> 6, (op >> 3) & 7, op & 7

    def pci(ex):
        return dict(t="PCI", addr=pc, ex=ex)

    def pcr(addr, ex):
        return dict(t="PCR", addr=addr & MASK14, ex=ex)

    taken = None
    if op in (0x00, 0x01, 0xFF):
        cs = [dict(pci(0), halt=True)]
    elif a == 3:
        if c == 7:
            cs = [pci(0), pcr(hl, 2)]
        elif b == 7:
            cs = [pci(1), dict(t="PCW", addr=hl, ex=0, data=m.reg[c])]
        else:
            cs = [pci(2)]
    elif a == 2:
        cs = [pci(0), pcr(hl, 2)] if c == 7 else [pci(2)]
    elif a == 0:
        if c == 3:
            taken = m.flag(b & 3) == (b >> 2)
            cs = [pci(2 if taken else 0)]
        elif c == 4:
            cs = [pci(0), pcr(nxt, 2)]
        elif c == 6:
            if b == 7:
                cs = [pci(0), pcr(nxt, 0),
                      dict(t="PCW", addr=hl, ex=0, data=m.mem[nxt])]
            else:
                cs = [pci(0), pcr(nxt, 2)]
        else:
            cs = [pci(2)]                      # INr/DCr, rotates, RST, RET, undefined
    else:
        if c & 1:
            port = (op >> 1) & 0x1F
            inp = ((op >> 4) & 3) == 0
            cs = [pci(0), dict(t="PCC", addr=0, ex=2 if inp else 0, data=m.reg[0], port=port)]
        else:
            taken = True if c in (4, 6) else m.flag(b & 3) == (b >> 2)
            cs = [pci(0), pcr(nxt, 0), pcr(nxt + 1, 2 if taken else 0)]
    return cs, taken


def build_states(cs, jam, rng, w_max=3):
    """Expand cycles into (s, oe, d, ready_in, wait_count) state tuples.

    Returns list of dict(s, oe, d, rdy, last) where rdy is the READY level
    that must be applied in phase 1 of this state; last marks the final state
    of a machine cycle (where INTERRUPT is sampled for the next fetch)."""
    st = []
    for ci, cy in enumerate(cs):
        t = cy["t"]
        waits = rng.choice([0, 0, 0, 1, 1, 2, w_max])
        start = S_T1I if (jam and ci == 0) else S_T1
        cc = CC[t]
        if t == "PCC":
            d1, d2 = cy["data"], (cc << 6) | cy["port"]
        else:
            d1, d2 = cy["addr"] & 255, (cc << 6) | (cy["addr"] >> 8)
        st.append(dict(s=start, oe=1, d=d1, rdy=None))
        st.append(dict(s=S_T2, oe=1, d=d2, rdy=int(waits == 0)))
        for i in range(waits):
            st.append(dict(s=S_WAIT, oe=0, d=0, rdy=int(i == waits - 1)))
        if t == "PCW":
            st.append(dict(s=S_T3, oe=1, d=cy["data"], rdy=None))
        else:
            st.append(dict(s=S_T3, oe=0, d=0, rdy=None))
        for k in range(cy["ex"]):
            st.append(dict(s=S_T4 if k == 0 else S_T5, oe=0, d=0, rdy=None))
        st[-1]["last"] = True
        st[-1]["mid"] = ci < len(cs) - 1   # next cycle is not an instruction fetch
    return st


def gen_program(mem, count, ints, rng, ledger):
    """Return (states, jams, outs, final_mem, instructions executed)."""
    m = rr.Machine(mem)
    states, jams, outs = [], [], []
    # Boot: the part leaves reset in STOPPED; INTERRUPT jams RST 0.
    for k in range(rng.randrange(1, 4)):
        states.append(dict(s=S_STOP, oe=0, d=0, rdy=None, int_=0))
    states[-1]["int_"] = 1
    for n in range(count):
        jam = None
        if n == 0:
            jam = 0x05
        elif n in ints:
            jam = ints[n] & 255
        elif m.halted:
            jam = 0x05 | (rng.randrange(8) << 3)
        elif ints.get("random") and rng.random() < ints["random"]:
            while True:
                op = rng.choice([0x05 | (rng.randrange(8) << 3)] * 3 + list(range(256)))
                if rr.length(op) == 1:
                    jam = op
                    break
        op = jam if jam is not None else m.mem[m.pc]
        cs, taken = cycles(m, op, jam is not None)
        total = sum(3 + cy["ex"] for cy in cs) + (1 if cs[0].get("halt") else 0)
        want = manual_states(op, taken)
        if total != want:
            raise SystemExit(f"opcode {op:02x} taken={taken}: cycles give {total} states, manual {want}")
        ledger.add(op, taken, [(cy["t"], 3 + cy["ex"]) for cy in cs]
                   + ([("STOPPED", 1)] if cs[0].get("halt") else []), want)
        if jam is not None:
            jams.append(jam)
        st = build_states(cs, jam is not None, rng)
        for s_ in st:
            s_.setdefault("last", False)
        states += st
        if cs[0].get("halt"):
            for k in range(rng.randrange(1, 4)):
                states.append(dict(s=S_STOP, oe=0, d=0, rdy=None, int_=0, last=False))
            states[-1]["int_"] = 1       # wake jam follows (next iteration)
        else:
            states[-1]["int_"] = None    # set below once the next jam is known
        before_out = m.out
        m.step(jam)
        if m.out != before_out or (op >> 6 == 1 and op & 1 and ((op >> 4) & 3) != 0):
            outs.append(((op >> 1) & 0x1F, m.reg[0]))
    # INTERRUPT level at the last state of each cycle that precedes a jam.
    # Rebuild: a cycle-final state followed by a T1I state gets int=1,
    # a cycle-final state followed by a fetch gets int=0, all other states
    # (including the end of a non-final cycle of a multi-cycle instruction)
    # get noise: INTERRUPT must be ignored away from a PCI boundary.
    for i, s_ in enumerate(states):
        nxt = states[i + 1]["s"] if i + 1 < len(states) else None
        if s_["s"] == S_STOP:
            s_["int_"] = int(nxt == S_T1I)
        elif s_.get("last") and not s_.get("mid"):
            s_["int_"] = int(nxt == S_T1I)
        else:
            s_["int_"] = rng.randrange(2)
    return states, jams, outs, m.mem


class Ledger:
    """Per-opcode machine-cycle decomposition, written to spec/native_ledger.md."""

    def __init__(self):
        self.rows = {}

    def add(self, op, taken, cyc, total):
        key = (op, taken if taken is not None else None)
        self.rows.setdefault(key, (cyc, total, 0))
        c, t, n = self.rows[key]
        self.rows[key] = (c, t, n + 1)

    def write(self, path):
        lines = ["# Intel 8008 native machine-cycle and T-state ledger", "",
                 "Generated by `scripts/gen_native.py` (do not edit). Every executed",
                 "(opcode, branch outcome) pair is decomposed into machine cycles",
                 "(PCI/PCR/PCC/PCW, states per cycle) independently of the RTL; the",
                 "sum is asserted equal to the Intel MCS-8 manual state count, and the",
                 "RTL is compared against this decomposition state by state in",
                 "`tb/tb_native.sv`. `n` is how often the pair appears in the vectors.", "",
                 "| opcode | outcome | cycles (type: states) | total | manual | n |",
                 "|---|---|---|---|---|---|"]
        for (op, taken), (cyc, total, n) in sorted(self.rows.items(), key=lambda kv: (kv[0][0], str(kv[0][1]))):
            out = "-" if taken is None else ("taken" if taken else "not taken")
            cs = ", ".join(f"{t}: {k}" for t, k in cyc)
            lines.append(f"| {op:02x} | {out} | {cs} | {sum(k for _, k in cyc)} | {total} | {n} |")
        path.write_text("\n".join(lines) + "\n")


def build(outdir, soup_programs=4, soup_len=12000):
    outdir = Path(outdir)
    outdir.mkdir(parents=True, exist_ok=True)
    rng = random.Random(318)
    programs = []
    profiles = [{"any": 1}, {"any": 1, "call": 2, "ret": 2},
                {"filler": 6, "call": 2, "ret": 1, "jump": 1}, {"any": 1, "jump": 2}]
    for k in range(soup_programs):
        programs.append((f"soup{k}", rr.soup(rng, 0x4000, profiles[k % len(profiles)]),
                         soup_len, {"random": 0.03}))
    programs += rr.directed_programs()
    ledger = Ledger()
    f = {n: open(outdir / n, "w") for n in
         ("mem_all.hex", "final_all.hex", "exp.hex", "stim.hex", "jam.hex", "outs.hex", "lens.hex")}
    tot_states = 0
    seen = set()
    for name, mem, count, ints in programs:
        prng = random.Random(sum(map(ord, name)) * 104729)
        states, jams, outs, final = gen_program(mem, count, ints, prng, ledger)
        f["mem_all.hex"].write("".join(f"{v:02x}\n" for v in mem))
        f["final_all.hex"].write("".join(f"{v:02x}\n" for v in final))
        for s_ in states:
            f["exp.hex"].write(f"{(s_['s'] << 9) | (s_['oe'] << 8) | s_['d']:03x}\n")
            seen.add(s_["s"])
            # READY must be high at the sampling edge only where the state
            # needs it; elsewhere it is noise and must be ignored.
            rdy = prng.randrange(2) if s_["rdy"] is None else s_["rdy"]
            ph0 = prng.randrange(4)
            f["stim.hex"].write(f"{ph0 | (rdy << 2) | (s_['int_'] << 3):x}\n")
        f["jam.hex"].write("".join(f"{j:02x}\n" for j in jams))
        f["outs.hex"].write("".join(f"{(p << 8) | d:04x}\n" for p, d in outs))
        f["lens.hex"].write(f"{len(states):08x}\n{len(jams):08x}\n{len(outs):08x}\n")
        tot_states += len(states)
    for fh in f.values():
        fh.close()
    assert seen == set(NAME), f"states never produced: {set(NAME) - seen}"
    (outdir / "progs.txt").write_text(f"{len(programs)}\n")
    ledger.write(ROOT / "spec" / "native_ledger.md")
    print(f"native vectors: {len(programs)} programs, {tot_states} states, "
          f"{len(ledger.rows)} (opcode, outcome) ledger rows, all 8 state codes exercised")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    build(sys.argv[1])
