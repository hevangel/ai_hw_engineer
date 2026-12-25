#!/usr/bin/env python3
"""Micro-op counts and clocks of the front end and the core, against Intel's numbers.

usage: test_front.py LOCKSTEP WORK_DIRECTORY
Counts: 242816-003 (Pentium Pro optimization manual), appendix C. Clocks: the
limits that follow from section 2.2 of the same manual and the FOG text.
Every program also runs in lockstep with Unicorn.
"""
import struct
import subprocess
import sys
from pathlib import Path

import keystone

bench, work = sys.argv[1], Path(sys.argv[2])
work.mkdir(parents=True, exist_ok=True)
ks = keystone.Ks(keystone.KS_ARCH_X86, keystone.KS_MODE_32)
failed = 0


def run(name, text, *opt):
    at = 0x10000
    code = bytes(ks.asm("mov esp, 0x70000; mov ebx, 0x60000; mov edi, 0x61000; mov esi, 0x62000; mov ecx, 1; mov eax, 5; xor edx, edx; " + text, at)[0]) + b"\xf4"
    im = bytearray(0x90000)
    im[0x10000:0x10000 + len(code)] = code
    im[0xffe0:0xffe8] = struct.pack("<II", 0x10000, 32)
    f = work / f"{name}.bin"
    f.write_bytes(im)
    r = subprocess.run([bench, *opt, str(f)], capture_output=True, text=True, timeout=60).stdout
    if "PASS" not in r:
        sys.exit(f"{name}: {r}")
    return r


def check(what, got, lo, hi=None):
    global failed
    ok = lo <= got <= (lo if hi is None else hi)
    failed += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {what}: {got:g}" + ("" if ok else f", expected {lo:g}" + (f" to {hi:g}" if hi is not None else "")))


# Instruction, Intel's count (0: "complex", more than four or microcoded), ours if different
COUNTS = [
    ("add eax, edx", 1), ("add eax, [ebx]", 2), ("add [ebx], eax", 4), ("add dword ptr [ebx], 5", 4), ("cmp eax, edx", 1), ("cmp eax, [ebx]", 2), ("cmp [ebx], eax", 2),
    ("adc eax, edx", 2), ("adc eax, [ebx]", 3), ("sbb eax, 5", 2), ("sbb [ebx], eax", 4, 5), ("test eax, edx", 1), ("test [ebx], eax", 2),
    ("inc eax", 1), ("dec dword ptr [ebx]", 4), ("neg eax", 1), ("neg dword ptr [ebx]", 4), ("not byte ptr [ebx]", 4),
    ("mov eax, edx", 1), ("mov eax, [ebx]", 1), ("mov [ebx], eax", 2), ("mov dword ptr [ebx], 5", 2), ("mov al, [ebx]", 1), ("movzx eax, byte ptr [ebx]", 1), ("movsx eax, dx", 1), ("movsx eax, byte ptr [ebx]", 1),
    ("lea eax, [ebx+edx*4+5]", 1), ("xchg edx, eax", 3), ("xchg [ebx], eax", 0, 4), ("bswap eax", 2, 1), ("cwde", 1), ("cdq", 1),
    ("cmovne eax, edx", 2), ("cmovbe eax, [ebx]", 3), ("setb al", 1), ("setbe byte ptr [ebx]", 3),
    ("push eax", 3), ("push 5", 3), ("push dword ptr [ebx]", 4), ("push eax; pop eax", 5), ("push esp; pop esp", 6, 5), ("pushfd", 0, 4), ("pushad; popad", 0), ("leave", 3), ("enter 8, 0", 0),
    ("shl eax, 1", 1), ("shl eax, 5", 1), ("shr eax, cl", 1), ("sar dword ptr [ebx], cl", 4), ("rol eax, 5", 1), ("rcl eax, 1", 2), ("rcr dword ptr [ebx], 1", 4, 5),
    ("shld eax, edx, 5", 2), ("shrd eax, edx, cl", 2), ("shld [ebx], eax, 5", 4, 5), ("bt eax, 5", 1), ("bts eax, edx", 1), ("bsf eax, edx", 2), ("bsr eax, edx", 2),
    ("mul cl", 1), ("mul byte ptr [ebx]", 2), ("mul ecx", 3), ("mul dword ptr [ebx]", 4), ("imul eax, edx", 1), ("imul eax, [ebx]", 2), ("imul eax, edx, 5", 1), ("div cl", 3, 2), ("div ecx", 4),
    ("jmp x; x:", 1), ("jne x; x:", 1), ("jecxz x; x:", 2, 1), ("loop x; x:", 4, 2), ("loope x; x:", 4, 3), ("call x; x:", 4), ("push offset x; ret; x:", 7, 6), ("mov eax, offset x; jmp eax; x:", 2),
    ("clc", 1), ("cmc", 1), ("cld", 4, 1), ("lahf", 1), ("sahf", 1), ("daa", 1), ("aaa", 1), ("nop", 1),
    ("lodsb", 2), ("stosb", 3), ("scasb", 3), ("movsb", 0), ("cmpsb", 0), ("cmpxchg [ebx], edx", 0), ("xadd eax, edx", 4), ("xadd [ebx], eax", 0), ("cmpxchg8b [ebx]", 0),
]
base = int(run("empty", "").split(" micro-ops")[0].split()[-1])
for i, (t, n, *own) in enumerate(COUNTS):
    text = t.replace("offset x", hex(0x10000 + len(bytes(ks.asm("mov esp, 0x70000; mov ebx, 0x60000; mov edi, 0x61000; mov esi, 0x62000; mov ecx, 1; mov eax, 5; xor edx, edx; "
                                                                + t.replace("offset x", "0x12345").replace("; x:", ""), 0x10000)[0])))) if "offset" in t else t
    got = int(run("count", text).split(" micro-ops")[0].split()[-1]) - base
    check(f"micro-ops of {t}", got, own[0] if own else n if n else 5, None if own or n else 99)


def clocks(name, body, warm=200, n=1200):
    """Clocks per pass of a loop that starts at a 16-byte boundary"""
    c = []
    for k in (warm, n):
        head = "mov ecx, %d; " % k
        size = len(bytes(ks.asm("mov esp, 0x70000; mov ebx, 0x60000; mov edi, 0x61000; mov esi, 0x62000; mov ecx, 1; mov eax, 5; xor edx, edx; " + head, 0x10000)[0]))
        pad = "nop; " * (-size % 16)
        c.append(int(run(name, head + pad + "l: " + body + "; dec ecx; jnz l").split(" clocks")[0].split()[-1]))
    return (c[1] - c[0]) / (n - warm)


def mispredictions(name, body):
    r = run(name, "mov ecx, 4000; l: " + body + "; dec ecx; jnz l")
    return int(r.split(" clocks")[0].split()[-1]), int(r.split(" mispredicted")[0].split()[-1])


# 2.2: three decoders, one load, one store, two integer units
check("clocks for one taken branch per loop, one lost fetch clock", clocks("branch", "nop"), 2)
check("clocks for 10 additions, DEC and JNZ on two units", clocks("alu", "; ".join(["add eax, 1", "add edx, 1", "add esi, 1", "add edi, 1", "add ebp, 1"] * 2)), 6)
check("clocks for 4 loads", clocks("loads", "; ".join(f"mov eax, [ebx+{i}]" for i in range(0, 16, 4))), 4)
check("clocks for 4 stores", clocks("stores", "; ".join(f"mov [ebx+{i}], eax" for i in range(0, 16, 4))), 4)
check("clocks for 3 groups of a load and two additions", clocks("group", "; ".join(["mov eax, [ebx]", "add esi, eax", "add edx, 1"] * 3)), 4)
# 4-1-1: the same instructions, once with the store for D0, once with stores that wait for D0
good = clocks("d411", "; ".join(["mov [ebx], eax", "inc eax", "inc edx"] * 4))
bad = clocks("d114", "; ".join(["mov [ebx], eax", "mov [ebx+4], eax", "inc edx"] * 4))
check("clocks for 4 groups of 2-1-1 micro-ops: three per clock renamed", good, 5.5, 6)
check("clocks for 8 stores and 4 additions: one store per clock", bad, 8, 9)
check("clocks for a chain of 4 loads, latency 3", clocks("chase", "; ".join(["mov eax, [ebx+eax]", "and eax, 0"] * 4)), 16)
check("clocks for a store and a dependent load, 2 times", clocks("forward", "; ".join(["mov [ebx], eax", "mov eax, [ebx]"] * 2)), 8, 10)
check("clocks for a multiplication chain of 4, latency 4", clocks("mul", "; ".join(["imul eax, eax, 3"] * 4)), 16)
check("clocks for a call and its return", clocks("call", "call f; jmp g; f: ret; g:"), 6, 9)
w, bad = mispredictions("random", "imul eax, eax, 1103515245; add eax, 12345; test eax, 0x10000; jz s; inc edx; s:")
q, none = mispredictions("steady", "imul eax, eax, 1103515245; add eax, 12345; test eax, 0; jz s; inc edx; s:")
check("clocks lost by a misprediction (OPT 2.2: 10 to 15)", round((w - q) / (bad - none), 1), 10, 15)
_, bad = mispredictions("pattern", "test ecx, 1; jz s; test ecx, 2; jz s; inc edx; s:")
check("mispredictions in 4000 passes of a pattern of 4", bad, 0, 60)
print(f"{'FAIL' if failed else 'PASS'} front end: {failed} wrong")
sys.exit(failed != 0)
