#!/usr/bin/env python3
"""Dispatch and execution timing against AMD 20007E, tables 2-1 and 2-3.

usage: test_timing.py BENCH WORK [-v]        (BENCH: lockstep built with -DK5_DEBUG)

Every row gives an instruction and AMD's list of its ROPs: unit, dispatch
clock and the clock of the result, both relative to the first dispatch. The
instruction runs with warm caches behind a serializing CPUID. The simulator
prints the clocks in which its ROPs enter the reorder buffer and return a
result. ROPs are compared as a set, as the guide's order is not the program
order. For stores only the unit and the dispatch clock are compared.
KNOWN lists the rows that differ, with the reason.
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

from keystone import KS_ARCH_X86, KS_MODE_32, Ks

import test_x87 as t

UNITS = ["alu", "alu0", "alu1", "brn", "ld", "st", "f", "nop"]
M, R, C = "dword ptr [0x60100]", "dword ptr [0x60200]", "dword ptr [0x60300]"
RM, RI, STI = "ld 1/1, alu 1/2", "alu 1/1", "st 1/1"
F, FM, FD = "f 1/%d", "ld 1/1, f 1/%d", "ld 1/1, ld 1/2, f 1/%d"
MOD = "ld 1/1, alu%s 1/2, st 1/1"


def table():
    for op in ("add", "and", "or", "sub", "xor"):
        yield f"{op} esi, edi", RI
        yield f"{op} esi, {M}", RM
        yield f"{op} {M}, esi", MOD % ""
        yield f"{op} esi, 5", RI
        yield f"{op} {M}, 5", MOD % ""
    yield "cmp esi, edi", RI
    yield f"cmp {M}, esi", RM
    yield f"cmp {M}, 5", RM
    yield "test esi, edi", RI
    yield f"test {M}, 7", RM
    for op in ("inc", "dec", "neg", "not"):
        yield f"{op} esi", RI
        yield f"{op} {M}", MOD % ""
    for op in ("rol", "ror", "shl", "shr", "sar"):
        for n in ("1", "3", "cl"):
            yield f"{op} esi, {n}", "alu1 1/1"
            yield f"{op} {M}, {n}", MOD % 1
    yield "bsf esi, edi", "alu1 1/1"
    yield f"bsr esi, {M}", "ld 1/1, alu1 1/2"
    yield "bswap esi", "alu1 1/1"
    yield "bt esi, edi", "alu1 1/1"
    yield "bts esi, 3", "alu1 1/1"
    yield f"bt {M}, 3", "ld 1/1, alu1 1/2"
    yield f"btr {M}, 3", MOD % 1
    yield f"bts {M}, esi", "alu1 1/1, alu 1/2, alu 2/3, ld 2/4, alu1 3/5, st 3/6"
    yield f"bt {M}, esi", "alu1 1/1, alu 1/2, alu 2/3, ld 2/4, alu1 3/5"
    yield "cwde", "alu1 1/1"
    yield "cdq", "alu1 1/1"
    yield "movsx esi, bl", "alu1 1/1"
    yield "movsx esi, byte ptr [0x60100]", "ld 1/1, alu1 1/2"
    yield "movzx esi, bl", RI
    yield "movzx esi, byte ptr [0x60100]", RM
    yield "mov esi, edi", RI
    yield f"mov esi, {M}", "ld 1/1"
    yield f"mov {M}, esi", STI
    yield "mov dword ptr [ebp+edi+8], esi", "ld 1/1, st 1/3"
    yield "mov esi, 5", RI
    yield f"mov {M}, 5", "alu 1/1, st 1/1"
    yield "lea esi, [ebp+edi*4+4]", "ld 1/1"
    yield "imul esi, edi", "f 1/4"
    yield f"imul esi, {M}", "ld 1/1, f 1/4"
    yield "imul esi, edi, 9", "f 1/4"
    yield "mul edi", "f 1/4"
    yield f"mul {M}", "ld 1/1, f 1/4"
    yield "push esi", "st 1/1, alu 1/1"
    yield "pop esi", "ld 1/1, alu 1/1"
    yield "nop", RI
    yield "sete bl", "brn 1/1"
    yield "shld esi, edi, 3", "alu1 1/1, alu1 2/2"
    yield "shrd esi, edi, cl", "alu1 1/1, alu1 2/2"
    yield f"shld {M}, edi, 3", "alu1 1/1, ld 1/1, alu1 2/2, st 2/3"
    yield "xchg eax, esi", "alu 1/1, alu 1/1, alu 2/2"
    yield "xchg edi, esi", "alu 1/1, alu 1/1, alu 2/2"
    yield f"xchg {M}, esi", "ld 1/1, st 1/2, alu 1/2"
    yield "jmp 1f; 1:", "brn 1/1"
    yield "jz 1f; 1:", "brn 1/1"
    yield "jecxz 1f; 1:", "brn 1/1"
    yield "loop 1f; 1:", "alu 1/1, brn 1/2"
    yield "call 1f; 1:", "alu 1/1, st 1/2, alu 1/1, brn 1/1"
    # x87: one entry for the fpfill and the operation ROP
    yield "fabs", F % 4
    yield "fchs", F % 4
    yield "fadd st(0), st(2)", F % 5
    yield "fadd st(2), st(0)", F % 5
    yield "faddp st(2), st(0)", F % 5
    yield "fsub st(0), st(2)", F % 5
    yield "fsubr st(2), st(0)", F % 5
    yield f"fadd {R}", FM % 6
    yield f"fsub {R}", FM % 6
    yield "fadd qword ptr [0x60210]", FD % 7
    yield "fsubr qword ptr [0x60210]", FD % 7
    yield "fcom st(1)", F % 4
    yield "fcomp st(1)", F % 4
    yield f"fcom {R}", FM % 5
    yield "fcom qword ptr [0x60210]", FD % 6
    yield "fucom st(1)", F % 4
    yield "ftst", F % 4
    yield "fxam", F % 4
    yield "fmul st(0), st(2)", F % 8
    yield "fmul st(2), st(0)", F % 8
    yield "fmulp st(2), st(0)", F % 8
    yield f"fmul {R}", FM % 7
    yield "fmul qword ptr [0x60210]", FD % 10
    yield f"fld {R}", FM % 5
    yield "fld qword ptr [0x60210]", FD % 6
    yield "fld xword ptr [0x60220]", FD % 8
    yield "fld st(1)", F % 4
    yield "fstp st(1)", F % 4
    yield "fst st(1)", F % 4
    yield f"fild {C}", FM % 7
    yield "fild word ptr [0x60300]", FM % 7
    yield "fild qword ptr [0x60300]", FD % 8
    yield f"fiadd {C}", FM % 7 + ", f 2/10"
    yield f"fimul {C}", FM % 7 + ", f 2/11"
    yield f"ficom {C}", FM % 7 + ", f 2/9"
    yield f"fst {C}", FM % 4 + ", st 1/5"
    yield "fst qword ptr [0x60300]", FD % 4 + ", st 2/5, st 2/6"
    yield f"fist {C}", FM % 5 + ", st 1/6"
    yield "frndint", F % 9
    yield "fscale", F % 8
    yield "fxch st(1)", "brn 1/1"
    yield "fwait", "nop 1/1, alu 1/1"
    yield "fxtract", "f 1/4, f 2/11, f 3/6"


IMUL = "the guide's result clock allows three clocks for the multiply; its table 2-2 shows four, as here"
BTM = "the bit offset takes one ROP instead of three, so the load starts one clock earlier"
KNOWN = {
    f"imul esi, {M}": IMUL, f"mul {M}": IMUL,
    f"bts {M}, esi": BTM, f"bt {M}, esi": BTM,
    f"xchg {M}, esi": "the operand is read and written by locked bus cycles, which the guide's cached case leaves out",
    "fld xword ptr [0x60220]": "three loads instead of two; the result comes two clocks earlier",
    "fwait": "the guide's filler NOP is not dispatched",
    "fxtract": "four FPU operations instead of three; the last result comes seven clocks later",
}

# 20007E "Integer Dot Product Example": two multiply-accumulates per iteration, one every three clocks
DOT = """mov esi, 0x60500; mov edi, 0x60600; xor ecx, ecx; xor edx, edx; xor ebp, ebp
mac: mov eax, [esi+ecx*4]; mov ebx, [esi+ecx*4+4]; imul eax, [edi+ecx*4]; imul ebx, [edi+ecx*4+4]
add ecx, 2; add edx, eax; add ebp, ebx; cmp ecx, 40
jl mac""".replace("\n", "; ")


def program(rows):
    """Two passes over all rows, so that the second one finds everything in the caches"""
    lines, marks = ["mov dword ptr [0x60400], 3", "again:"], []
    for i, (text, _) in enumerate(rows):
        lines += [
            "mov esp, 0x21000", "fninit", "fld qword ptr [0x60210]", "fldpi", "fldl2e", f"mov eax, {M}", f"mov eax, {C}", "mov eax, dword ptr [0x60310]",
            "fld qword ptr [0x60220]", "fstp st(0)", "xor eax, eax", "cpuid", "mov edi, 0x60140", "mov ebp, 0x60100", "mov esi, 0x60180", "mov ecx, 3", "mov ebx, 1",
            "lea eax, [esp]", "mov eax, dword ptr [esp]", "push esi", "wait_%d: xor eax, eax" % i, "cpuid", "mov ecx, 3", "xor eax, eax"]
        lines += [f"push {i + 0x4000}", "add esp, 4", "xor eax, eax", "cpuid"]
        lines.append(f"m{i}: " + re.sub(r"\b1([f:])", lambda g: f"l{i}" + (":" if g[1] == ":" else ""), text))
        lines += ["nop"] * 4 + ["cpuid"]
    lines += ["dec dword ptr [0x60400]", "jnz again"]
    return lines + ["mov dword ptr [0x60400], 3", "dot: " + DOT, "dec dword ptr [0x60400]", "jnz dot", "cli"]


def main():
    p = argparse.ArgumentParser()
    p.add_argument("bench"); p.add_argument("work"); p.add_argument("-v", action="store_true")
    args = p.parse_args()
    rows = list(table())
    ks = Ks(KS_ARCH_X86, KS_MODE_32)
    # An instruction's address is found by assembling the text before it.
    text = program(rows)
    code = bytes(ks.asm("; ".join(text), t.ORG)[0])
    at = {}
    for i, _ in enumerate(rows):
        k = next(j for j, x in enumerate(text) if x.startswith(f"m{i}: "))
        head = [x for x in text[:k]]
        at[t.ORG + len(ks.asm("; ".join(head + ["m: nop"]), t.ORG)[0]) - 1] = i
    jl = t.ORG + code.rindex(bytes.fromhex("83f928")) + 3            # CMP ECX, 40 comes before JL
    data = bytearray(0x1000)
    data[0x200:0x204] = t.le(0x3fcccccd, 4); data[0x210:0x218] = t.le(0x3ff123456789abcd, 8)
    data[0x220:0x22a] = t.le(0x3fff << 64 | 0xc123456789abcdef, 10); data[0x300:0x304] = t.le(12, 4)
    w = Path(args.work); w.mkdir(parents=True, exist_ok=True)
    img = w / "timing.bin"
    img.write_bytes(t.image(code, bytes(data)))
    out = subprocess.run([args.bench, "-n", "3000000", "-dump", str(w / "timing.mem"), str(img), "+tim"], stdout=subprocess.PIPE, text=True, timeout=300).stdout
    runs, tags, loop = {}, {}, []
    for line in out.splitlines():
        f = line.split()
        if f and f[0] == "D" and len(f) == 7:
            cyc, tag, unit, eip = int(f[1]), int(f[2]) & 15, UNITS[int(f[3])], int(f[5], 16)
            rop = [unit, cyc, None, True]
            tags[tag] = rop
            if eip == jl: loop.append(cyc)
            if eip in at:
                r = runs.setdefault(at[eip], [])
                if r and cyc - r[-1][-1][1] < 40: r[-1].append(rop)
                else: r.append([rop])
        elif f and f[0] == "R" and len(f) == 3 and int(f[2]) in tags:
            rop = tags[int(f[2])]
            if rop[2] is None: rop[2] = int(f[1])
        elif f and f[0] == "T" and len(f) == 3:
            tags.pop(int(f[2]) & 15, None)                       # retired
        elif f and f[0] == "K" and len(f) == 3:
            for tag in [x for x in tags if int(f[2], 16) >> x & 1]: tags.pop(tag)[3] = False     # cancelled
    bad = known = 0
    for i, (text, want) in enumerate(rows):
        r = runs.get(i)
        if not r:
            print(f"FAIL {text}: not seen"); bad += 1; continue
        last = [x for x in r[-1] if x[3]]
        if not last:
            print(f"FAIL {text}: cancelled"); bad += 1; continue
        d0 = last[0][1]
        got = [(u, d - d0 + 1, None if e is None else e - d0) for u, d, e, _ in last]
        exp = []
        for x in want.split(", "):
            u, v = x.split(); d, e = v.split("/")
            exp += [(u, int(d), int(e))] * (2 if u == "f" else 1)
        def same(g, x):
            unit = g[0] == x[0] or (x[0] == "alu" and g[0] in ("alu0", "alu1"))
            return unit and g[1] == x[1] and (x[0] in ("st", "nop") or g[2] == x[2])
        left = list(got)
        for x in sorted(exp, key=lambda x: x[0] == "alu"):
            k = next((g for g in left if same(g, x)), None)
            if k: left.remove(k)
            else: left = [None]; break
        ok = not left
        if not ok:
            if text in KNOWN: known += 1
            else: bad += 1
        if args.v or (not ok and text not in KNOWN):
            print(f"{'ok   ' if ok else 'known' if text in KNOWN else 'FAIL '} {text:34} guide {want:52} chip " + ", ".join(f"{u} {d}/{e}" for u, d, e in got))
    clocks = loop[-3] - loop[-13]                                     # ten iterations in the middle of the last run
    print(f"dot product loop: {clocks / 10} clocks for two multiply-accumulates, guide 6 (one every 3)")
    bad += not 55 <= clocks <= 60
    print(f"{len(rows) - bad - known} of {len(rows)} instructions as in AMD's tables, {known} known differences, {bad} unexpected")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
