#!/usr/bin/env python3
"""DEC CVAX 78034 (DC341 / DC580) + CFPA 78134 (DC513 / DC581) regression suite vs SIMH /usr/bin/vax (KA655).

Suites:
  A (8 programs): Directed ISA, all 21 VAX addressing modes, CVAX string ops (CMPC3/5, LOCC, SKPC, SCANC, SPANC), IPRs (SID/CADR/MSER)
  B (5 programs): On-chip 1 KB cache enabled (CADR=0xF0) + DAL wait=2 + write-through/flush coherence + min_cache_hits
  C (200 programs): Randomized differential fuzz (seed 20261226) including CMPC3/LOCC/SKPC
  D (7 programs): Sieve (cached), Fib+Sort, Queue+String Tokenizer, Bitfield Codec, Sci Math, MMU 28-entry TB stress, RTL-only SCB 0xC8 + HW IRQ
"""

from __future__ import annotations

import argparse
import concurrent.futures
import random
import sys

from simh_oracle import Program, check_program
from vax_asm import (
    Asm, IPR_CADR, IPR_IPL, IPR_ISP, IPR_KSP, IPR_MAPEN, IPR_MSER, IPR_P0BR,
    IPR_P0LR, IPR_P1BR, IPR_P1LR, IPR_SBR, IPR_SCBB, IPR_SID, IPR_SIRR,
    IPR_SLR, IPR_TBIA, IPR_TBIS, IPR_USP, R0, R1, R2, R3, R4, R5, R6, R7,
    R8, R9, R10, R11, SP, AP,
    abs_addr, autodec, autoinc, autoinc_def, bdisp, bdisp_def, br8, br16,
    enc_d, enc_f, enc_g, imm, imm_d, imm_f, imm_g, indexed, ldisp, ldisp_def,
    le, lit, reg, reg_def, rel, rel_def, wdisp, wdisp_def,
)


def make_scb(scb_base: int, handlers: dict[int, int]) -> tuple[int, bytes]:
    buf = bytearray(0x200)
    for off, addr in handlers.items():
        buf[off:off + 4] = le(addr, 4)
    return scb_base, bytes(buf)


def cache_enable_stub(target_pc: int, stub_pc: int = 0x1F0, cadr_val: int = 0xF0) -> tuple[int, bytes]:
    """Emit MTPR #cadr_val, #CADR; JMP @#target_pc right before 0x200."""
    a = Asm(stub_pc)
    a.op("MTPR", imm(cadr_val, 4), lit(IPR_CADR))
    a.op("JMP", abs_addr(target_pc))
    code = a.finalize()
    assert stub_pc + len(code) <= target_pc, f"stub overlaps target_pc: {stub_pc + len(code):#x} > {target_pc:#x}"
    return stub_pc, code


def build_suite_a() -> list[Program]:
    progs: list[Program] = []

    # A1: All addressing modes
    a = Asm(0x200)
    a.op("MOVL", rel("data_ptr"), reg(R0))
    a.op("MOVL", rel_def("ptr_to_val"), reg(R1))
    a.op("MOVL", imm(0x12345678), reg(R2))
    a.op("MOVL", abs_addr(0x4000), reg(R3))
    a.op("MOVL", lit(42), reg(R4))
    a.op("MOVAL", rel("arr"), reg(R5))
    a.op("MOVL", autoinc(R5), reg(R6))
    a.op("MOVL", reg_def(R5), reg(R7))
    a.op("MOVL", autodec(R5), reg(R8))
    a.op("MOVAL", rel("ptrs"), reg(R9))
    a.op("MOVL", autoinc_def(R9), reg(R10))
    a.op("MOVL", bdisp(4, R5), reg(R11))
    a.op("ADDL2", wdisp(8, R5), reg(R11))
    a.op("ADDL2", ldisp(12, R5), reg(R11))
    a.op("ADDL2", bdisp_def(4, R9), reg(R11))
    a.op("ADDL2", wdisp_def(8, R9), reg(R11))
    a.op("ADDL2", ldisp_def(12, R9), reg(R11))
    a.op("MOVL", lit(2), reg(R0))
    a.op("ADDL2", indexed(R0, rel("arr")), reg(R11))
    a.op("ADDL2", indexed(R0, bdisp(0, R5)), reg(R11))
    a.op("ADDL2", rel("data_ptr", size=1), reg(R4))
    a.op("ADDL2", rel("data_ptr", size=2), reg(R4))
    a.op("ADDL2", rel_def("ptr_to_val", size=1), reg(R4))
    a.op("ADDL2", rel_def("ptr_to_val", size=2), reg(R4))
    halt_pc = a.op("HALT") + 1
    a.align(4)
    a.label("data_ptr"); a.long(0x01020304)
    a.label("ptr_to_val"); a.long(0x4004)
    a.label("arr"); a.long(0x11); a.long(0x22); a.long(0x33); a.long(0x44)
    a.label("ptrs")
    a.long(0x4008); a.long(0x400C); a.long(0x4010); a.long(0x4014)
    code = a.finalize()
    dseg = le(0xCAFEBABE, 4) + le(0x0BADF00D, 4) + le(100, 4) + le(200, 4) + le(300, 4) + le(400, 4)
    progs.append(Program("a_addrmodes", [(0x200, code), (0x4000, dseg)], halt_pc))

    # A2: ALU byte/word/long + converts + carry/borrow
    a = Asm(0x200)
    a.op("MOVB", imm(0x85, 1), reg(R0))
    a.op("CVTBL", reg(R0), reg(R1))
    a.op("MOVZBL", reg(R0), reg(R2))
    a.op("MOVZBW", reg(R0), reg(R3))
    a.op("CVTBW", reg(R0), reg(R3))
    a.op("MOVW", imm(0xFF01, 2), reg(R4))
    a.op("CVTWL", reg(R4), reg(R5))
    a.op("MOVZWL", reg(R4), reg(R6))
    a.op("ADDB3", imm(0x70, 1), imm(0x20, 1), reg(R7))
    a.op("SUBB2", imm(0x30, 1), reg(R7))
    a.op("MULB3", imm(0x07, 1), imm(0x09, 1), reg(R8))
    a.op("DIVB3", imm(0x05, 1), imm(0xF6, 1), reg(R9))
    a.op("ADDW3", imm(0x7FF0, 2), imm(0x0020, 2), reg(R10))
    a.op("SUBW3", imm(0x0002, 2), imm(0x0001, 2), reg(R11))
    a.op("ADWC", imm(0x10, 4), reg(R11))
    a.op("SBWC", imm(0x03, 4), reg(R11))
    a.op("MNEGL", imm(0x00001234), reg(R0))
    a.op("MCOML", imm(0xF0F00F0F), reg(R1))
    a.op("BISL3", imm(0x00FF00FF), imm(0x0F0F0000), reg(R2))
    a.op("BICL3", imm(0x0000FFFF), imm(0x12345678), reg(R3))
    a.op("XORL3", imm(0xAAAAAAAA), imm(0x55555555), reg(R4))
    a.op("BITL", imm(0x0000FF00), imm(0x12340056))
    a.op("CMPL", imm(0x00000005), imm(0x0000000A))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("a_alu_bw", [(0x200, a.finalize())], halt_pc))

    # A3: Quad, shifts, EMUL, EDIV
    a = Asm(0x200)
    a.op("MOVQ", imm(0x0123456789ABCDEF, 8), reg(R0))
    a.op("ASHQ", imm(0xFC, 1), reg(R0), reg(R2))
    a.op("ASHQ", imm(0x05, 1), reg(R2), reg(R4))
    a.op("ASHL", imm(0xFD, 1), imm(0x80000010), reg(R6))
    a.op("ROTL", lit(13), imm(0xDEADBEEF), reg(R7))
    a.op("EMUL", imm(0xFFFFF000), imm(0x00012345), imm(0x00000007), reg(R8))
    a.op("EDIV", imm(0x00000013), reg(R8), reg(R10), reg(R11))
    a.op("CLRQ", reg(R0))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("a_quad_shift", [(0x200, a.finalize())], halt_pc))

    # A4: Branches, loops, CASE, INDEX
    a = Asm(0x200)
    a.op("CLRL", reg(R0))
    a.op("MOVL", lit(5), reg(R1))
    a.label("loop1")
    a.op("ADDL2", reg(R1), reg(R0))
    a.op("SOBGTR", reg(R1), br8("loop1"))
    a.op("CLRL", reg(R2))
    a.op("CLRL", reg(R3))
    a.label("loop2")
    a.op("ADDL2", reg(R3), reg(R2))
    a.op("AOBLEQ", lit(6), reg(R3), br8("loop2"))
    a.op("CLRL", reg(R4))
    a.op("CLRL", reg(R5))
    a.label("loop3")
    a.op("ADDL2", reg(R5), reg(R4))
    a.op("ACBL", lit(10), lit(2), reg(R5), br16("loop3"))
    a.op("CASEL", lit(2), lit(1), lit(3))
    a.label("case_tbl")
    a.case_entry("case_tbl", "c0")
    a.case_entry("case_tbl", "c1")
    a.case_entry("case_tbl", "c2")
    a.case_entry("case_tbl", "c3")
    a.op("MOVL", imm(99, 4), reg(R6)); a.op("BRB", br8("after_case"))
    a.label("c0"); a.op("MOVL", lit(10), reg(R6)); a.op("BRB", br8("after_case"))
    a.label("c1"); a.op("MOVL", lit(20), reg(R6)); a.op("BRB", br8("after_case"))
    a.label("c2"); a.op("MOVL", lit(30), reg(R6)); a.op("BRB", br8("after_case"))
    a.label("c3"); a.op("MOVL", lit(40), reg(R6))
    a.label("after_case")
    a.op("INDEX", lit(3), lit(1), lit(10), lit(4), lit(5), reg(R7))
    a.op("MOVL", lit(4), reg(R8))
    a.op("BBCS", lit(2), reg(R8), br8("not_taken1"))
    a.op("MOVL", lit(1), reg(R9))
    a.label("not_taken1")
    a.op("BBSS", lit(3), reg(R8), br8("taken2"))
    a.op("MOVL", lit(0), reg(R10))
    a.label("taken2")
    a.op("MOVL", imm(0x55, 4), reg(R10))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("a_branch_loop", [(0x200, a.finalize())], halt_pc))

    # A5: Subroutines, CALLG/CALLS/RET, PUSHR/POPR, MOVPSL/BISPSW/BICPSW
    a = Asm(0x200)
    a.op("MOVL", lit(7), reg(R2))
    a.op("MOVL", lit(11), reg(R3))
    a.op("PUSHR", imm(0x000C, 2))
    a.op("CLRL", reg(R2))
    a.op("CLRL", reg(R3))
    a.op("POPR", imm(0x000C, 2))
    a.op("BSBB", br8("sub1"))
    a.op("JSB", rel("sub2"))
    a.op("PUSHL", lit(13))
    a.op("PUSHL", lit(29))
    a.op("CALLS", lit(2), rel("add_fn"))
    a.op("MOVL", reg(R0), reg(R6))
    a.op("CALLG", rel("arglist"), rel("add_fn"))
    a.op("MOVL", reg(R0), reg(R7))
    a.op("BISPSW", imm(0x0005, 2))
    a.op("MOVPSL", reg(R8))
    a.op("BICPSW", imm(0x0001, 2))
    a.op("MOVPSL", reg(R9))
    halt_pc = a.op("HALT") + 1
    a.label("sub1"); a.op("ADDL3", reg(R2), reg(R3), reg(R4)); a.op("RSB")
    a.label("sub2"); a.op("ADDL3", reg(R4), lit(1), reg(R5)); a.op("RSB")
    a.align(2)
    a.label("add_fn")
    a.word(0x000C)
    a.op("MOVL", bdisp(4, AP), reg(R2))
    a.op("MOVL", bdisp(8, AP), reg(R3))
    a.op("ADDL3", reg(R2), reg(R3), reg(R0))
    a.op("RET")
    a.align(4)
    a.label("arglist"); a.long(2); a.long(100); a.long(234)
    progs.append(Program("a_subr_call_stk", [(0x200, a.finalize())], halt_pc))

    # A6: MOVC3/MOVC5 + INSQUE/REMQUE + ADAWI
    a = Asm(0x200)
    a.op("MOVC3", lit(12), abs_addr(0x4000), abs_addr(0x4040))
    a.op("MOVC5", lit(5), abs_addr(0x4000), imm(0xAA, 1), lit(12), abs_addr(0x4060))
    a.op("MOVC5", lit(12), abs_addr(0x4000), imm(0x55, 1), lit(4), abs_addr(0x4080))
    a.op("MOVC3", lit(8), abs_addr(0x4000), abs_addr(0x4003))
    a.op("MOVC3", lit(8), abs_addr(0x4044), abs_addr(0x4040))
    a.op("MOVL", imm(0x4100), abs_addr(0x4100))
    a.op("MOVL", imm(0x4100), abs_addr(0x4104))
    a.op("INSQUE", abs_addr(0x4110), abs_addr(0x4100))
    a.op("INSQUE", abs_addr(0x4120), abs_addr(0x4110))
    a.op("REMQUE", abs_addr(0x4110), reg(R8))
    a.op("MOVW", imm(100, 2), abs_addr(0x4140))
    a.op("ADAWI", imm(23, 2), abs_addr(0x4140))
    halt_pc = a.op("HALT") + 1
    src = bytes(range(0x11, 0x1D))
    progs.append(Program(
        "a_str_queue",
        [(0x200, a.finalize()), (0x4000, src)],
        halt_pc, dump_base=0x4000, dump_words=20,
    ))

    # A7: F/D/G Floating-point via dec_78134 CFPA coprocessor
    a = Asm(0x200)
    a.op("ADDF3", imm_f(1.5), imm_f(2.25), reg(R0))
    a.op("MULF3", reg(R0), imm_f(4.0), reg(R1))
    a.op("DIVF3", imm_f(3.0), reg(R1), reg(R2))
    a.op("CVTFD", reg(R2), reg(R4))
    a.op("ADDD2", imm_d(0.5), reg(R4))
    a.op("CVTFG", reg(R0), reg(R6))
    a.op("MULG2", imm_g(2.0), reg(R6))
    a.op("CVTRFL", reg(R0), reg(R8))
    a.op("EMODF", imm_f(2.5), imm(0, 1), imm_f(1.5), reg(R9), reg(R10))
    a.op("CMPD", reg(R4), imm_d(5.5))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("a_fpu_fdg", [(0x200, a.finalize())], halt_pc))

    # A8: CVAX hardware string instructions (CMPC3/5, LOCC, SKPC, SCANC, SPANC) + SID/CADR/MSER IPRs
    a = Asm(0x200)
    # 1. CMPC3 equal ("ABCD" vs "ABCD") -> R0=0, R2=0, Z=1
    a.op("CMPC3", lit(4), abs_addr(0x4000), abs_addr(0x4000))
    a.op("MOVPSL", reg(R4))
    # 2. CMPC3 E > D ("ABCE" vs "ABCD") -> R0=1, R2=1, N=0, Z=0, C=0
    a.op("CMPC3", lit(4), abs_addr(0x4000), abs_addr(0x4010))
    a.op("ADDL2", reg(R0), reg(R5))
    a.op("MOVPSL", reg(R6))
    # 3. CMPC3 signed vs unsigned: 0xFF vs 0x01 -> N=1, C=0!
    a.op("CMPC3", lit(2), abs_addr(0x4020), abs_addr(0x4024))
    a.op("MOVPSL", reg(R7))
    # 4. CMPC5 pad equal: "AB" (len 2) fill 'X' vs "ABXX" (len 4) -> Z=1
    a.op("CMPC5", lit(2), abs_addr(0x4030), imm(ord('X'), 1), lit(4), abs_addr(0x4034))
    a.op("MOVPSL", reg(R8))
    # 5. CMPC5 pad mismatch: "AB" (len 2) fill 'X' vs "ABXY" (len 4) -> R0=0, R2=1, N=1, C=1
    a.op("CMPC5", lit(2), abs_addr(0x4030), imm(ord('X'), 1), lit(4), abs_addr(0x4038))
    a.op("ADDL2", reg(R2), reg(R5))
    a.op("MOVPSL", reg(R9))
    # 6. LOCC hit 'C' in "ABCDE", miss 'Z', zero-len
    a.op("LOCC", imm(ord('C'), 1), lit(5), abs_addr(0x4040))
    a.op("ADDL2", reg(R0), reg(R5))
    a.op("LOCC", imm(ord('Z'), 1), lit(5), abs_addr(0x4040))
    a.op("ADDL2", reg(R0), reg(R5))
    a.op("LOCC", imm(ord('A'), 1), lit(0), abs_addr(0x4040))
    # 7. SKPC skip 'A' in "AAABC", miss (all 'A')
    a.op("SKPC", imm(ord('A'), 1), lit(5), abs_addr(0x4050))
    a.op("ADDL2", reg(R0), reg(R5))
    a.op("SKPC", imm(ord('A'), 1), lit(3), abs_addr(0x4050))
    # 8. SCANC "abc12" mask 0x04 -> hit '1' (R0=2)
    a.op("SCANC", lit(5), abs_addr(0x4060), abs_addr(0x4100), lit(4))
    a.op("ADDL2", reg(R0), reg(R5))
    # 9. SPANC "111ab" mask 0x04 -> stop 'a' (R0=2)
    a.op("SPANC", lit(5), abs_addr(0x4070), abs_addr(0x4100), lit(4))
    a.op("ADDL2", reg(R0), reg(R5))
    # 10. IPRs: SID == 0x0A000006, CADR RW 0xFF, MSER W1C == 0x00000000
    a.op("MFPR", lit(IPR_SID), reg(R10))
    a.op("MTPR", imm(0xFFFFFFFF, 4), lit(IPR_CADR))
    a.op("MFPR", lit(IPR_CADR), reg(R11))
    a.op("MTPR", imm(0xFFFFFFFF, 4), lit(IPR_MSER))
    a.op("MFPR", lit(IPR_MSER), reg(R0))
    # Restore clean final R1..R3 from last string op
    halt_pc = a.op("HALT") + 1
    tbl = bytearray(256)
    for ch in b"0123456789":
        tbl[ch] = 0x04
    segs = [
        (0x200, a.finalize()),
        (0x4000, b"ABCE"),
        (0x4010, b"ABCD"),
        (0x4020, bytes([0xFF, 0x00])),
        (0x4024, bytes([0x01, 0x00])),
        (0x4030, b"AB"),
        (0x4034, b"ABXX"),
        (0x4038, b"ABXY"),
        (0x4040, b"ABCDE"),
        (0x4050, b"AAABC"),
        (0x4060, b"abc12"),
        (0x4070, b"111ab"),
        (0x4100, bytes(tbl)),
    ]
    progs.append(Program("a_cvax_strings_iprs", segs, halt_pc))

    return progs


def build_suite_d() -> list[Program]:
    progs: list[Program] = []

    # D1: Sieve of Eratosthenes up to N=128 (cache enabled CADR=0xF0, asserts hits >= 10)
    a = Asm(0x200)
    a.op("MTPR", imm(0xF0, 4), lit(IPR_CADR))
    N = 128
    a.op("MOVC5", lit(0), abs_addr(0x4000), lit(1), imm(N, 2), abs_addr(0x4000))
    a.op("CLRB", abs_addr(0x4000))
    a.op("CLRB", abs_addr(0x4001))
    a.op("MOVL", lit(2), reg(R6))
    a.label("outer")
    a.op("CMPL", reg(R6), lit(12))
    a.op("BGTR", br8("count_primes"))
    a.op("TSTB", indexed(R6, abs_addr(0x4000)))
    a.op("BEQL", br8("next_i"))
    a.op("MULL3", reg(R6), reg(R6), reg(R7))
    a.label("inner")
    a.op("CMPL", reg(R7), imm(N, 4))
    a.op("BGEQ", br8("next_i"))
    a.op("CLRB", indexed(R7, abs_addr(0x4000)))
    a.op("ADDL2", reg(R6), reg(R7))
    a.op("BRB", br8("inner"))
    a.label("next_i")
    a.op("AOBLEQ", lit(12), reg(R6), br8("outer"))
    a.label("count_primes")
    a.op("CLRL", reg(R0))
    a.op("CLRL", reg(R1))
    a.op("CLRL", reg(R6))
    a.label("cnt_loop")
    a.op("TSTB", indexed(R6, abs_addr(0x4000)))
    a.op("BEQL", br8("not_p"))
    a.op("INCL", reg(R0))
    a.op("ADDL2", reg(R6), reg(R1))
    a.label("not_p")
    a.op("AOBLSS", imm(N, 4), reg(R6), br8("cnt_loop"))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("d_sieve_cached", [(0x200, a.finalize())], halt_pc, dump_base=0x4000, dump_words=32, min_cache_hits=10))

    # D2: Recursive Fibonacci(10)=55 + Array sort via CALLS/RET
    a = Asm(0x200)
    a.op("PUSHL", lit(10))
    a.op("CALLS", lit(1), rel("fib"))
    a.op("MOVL", reg(R0), reg(R8))
    a.op("MOVL", lit(7), reg(R6))
    a.label("s_outer")
    a.op("CLRL", reg(R7))
    a.label("s_inner")
    a.op("MOVL", indexed(R7, abs_addr(0x4000)), reg(R2))
    a.op("ADDL3", reg(R7), lit(1), reg(R3))
    a.op("MOVL", indexed(R3, abs_addr(0x4000)), reg(R4))
    a.op("CMPL", reg(R2), reg(R4))
    a.op("BLEQ", br8("no_swap"))
    a.op("MOVL", reg(R4), indexed(R7, abs_addr(0x4000)))
    a.op("MOVL", reg(R2), indexed(R3, abs_addr(0x4000)))
    a.label("no_swap")
    a.op("AOBLSS", reg(R6), reg(R7), br8("s_inner"))
    a.op("SOBGTR", reg(R6), br8("s_outer"))
    halt_pc = a.op("HALT") + 1
    a.align(2)
    a.label("fib")
    a.word(0x000C)
    a.op("MOVL", bdisp(4, AP), reg(R2))
    a.op("CMPL", reg(R2), lit(2))
    a.op("BGEQ", br8("fib_rec"))
    a.op("MOVL", reg(R2), reg(R0))
    a.op("RET")
    a.label("fib_rec")
    a.op("SUBL3", lit(1), reg(R2), reg(R3))
    a.op("PUSHL", reg(R3))
    a.op("CALLS", lit(1), rel("fib"))
    a.op("MOVL", reg(R0), reg(R3))
    a.op("SUBL3", lit(2), reg(R2), reg(R2))
    a.op("PUSHL", reg(R2))
    a.op("CALLS", lit(1), rel("fib"))
    a.op("ADDL2", reg(R3), reg(R0))
    a.op("RET")
    arr = b"".join(le(v, 4) for v in [42, -5, 19, 0, 100, 7, -12, 33])
    progs.append(Program("d_fib_sort", [(0x200, a.finalize()), (0x4000, arr)], halt_pc, dump_base=0x4000, dump_words=8))

    # D3: Kernel Queue Scheduler + CVAX String Tokenizer (all 6 CVAX string instructions)
    a = Asm(0x200)
    a.op("MOVL", imm(0x4000), abs_addr(0x4000))
    a.op("MOVL", imm(0x4000), abs_addr(0x4004))
    a.op("MOVL", imm(0x4010), reg(R6))
    a.op("MOVL", imm(0x4000), reg(R7))
    a.op("MOVL", lit(4), reg(R8))
    a.label("enq")
    a.op("MOVL", reg(R8), bdisp(8, R6))
    a.op("INSQUE", reg_def(R6), reg_def(R7))
    a.op("MOVL", reg(R6), reg(R7))
    a.op("ADDL2", lit(16), reg(R6))
    a.op("SOBGTR", reg(R8), br8("enq"))
    a.op("CLRL", reg(R9))
    a.op("MOVL", lit(4), reg(R8))
    a.op("MOVL", imm(0x4000), reg(R10))
    a.label("deq")
    a.op("REMQUE", bdisp_def(0, R10), reg(R11))
    a.op("MOVL", bdisp(8, R11), reg(R6))
    a.op("MULL2", reg(R8), reg(R6))
    a.op("ADDL2", reg(R6), reg(R9))
    a.op("SOBGTR", reg(R8), br8("deq"))
    # Tokenize "  foo:123  bar" at 0x4200 using SKPC/SPANC/SCANC/LOCC/CMPC3/CMPC5
    a.op("SKPC", imm(ord(' '), 1), lit(14), abs_addr(0x4200))    # -> "foo:123  bar" (R0=12, R1=0x4202)
    a.op("SPANC", reg(R0), reg_def(R1), abs_addr(0x4300), lit(1)) # mask 1 = alpha -> stop ':' (R0=9, R1=0x4205)
    a.op("CMPC3", lit(3), abs_addr(0x4202), abs_addr(0x4220))     # "foo" == "foo" -> Z=1
    a.op("BNEQ", br8("tok_fail"))
    a.op("LOCC", imm(ord('1'), 1), lit(9), abs_addr(0x4205))      # -> R1=0x4206
    a.op("SCANC", reg(R0), reg_def(R1), abs_addr(0x4300), lit(1)) # scan to 'b' in "bar" (R0=3, R1=0x420B)
    a.op("CMPC5", lit(3), reg_def(R1), imm(ord('!'), 1), lit(5), abs_addr(0x4230)) # "bar!!" == "bar!!"
    a.op("BNEQ", br8("tok_fail"))
    a.op("MOVL", imm(0x600D0001), reg(R8))
    a.op("BRB", br8("tok_done"))
    a.label("tok_fail")
    a.op("MOVL", imm(0xBAD00001), reg(R8))
    a.label("tok_done")
    halt_pc = a.op("HALT") + 1
    tbl = bytearray(256)
    for ch in b"abcdefghijklmnopqrstuvwxyz":
        tbl[ch] = 0x01
    segs = [
        (0x200, a.finalize()),
        (0x4200, b"  foo:123  bar"),
        (0x4220, b"foo"),
        (0x4230, b"bar!!"),
        (0x4300, bytes(tbl)),
    ]
    progs.append(Program("d_queue_tok", segs, halt_pc, dump_base=0x4000, dump_words=4))

    # D4: Variable-length bitfield codec
    a = Asm(0x200)
    a.op("CLRL", abs_addr(0x4000))
    a.op("CLRL", abs_addr(0x4004))
    a.op("INSV", imm(0x5A, 4), lit(3), lit(7), abs_addr(0x4000))
    a.op("INSV", imm(0x0123, 4), lit(28), lit(12), abs_addr(0x4000))
    a.op("EXTZV", lit(3), lit(7), abs_addr(0x4000), reg(R0))
    a.op("EXTV", lit(3), lit(7), abs_addr(0x4000), reg(R1))
    a.op("EXTZV", lit(28), lit(12), abs_addr(0x4000), reg(R2))
    a.op("FFS", lit(0), lit(32), abs_addr(0x4000), reg(R3))
    a.op("FFC", lit(3), lit(16), abs_addr(0x4000), reg(R4))
    a.op("CMPZV", lit(28), lit(12), abs_addr(0x4000), imm(0x0123, 4))
    a.op("BNEQ", br8("fail"))
    a.op("MOVL", imm(0x11111111), reg(R5))
    a.op("BRB", br8("done"))
    a.label("fail")
    a.op("MOVL", imm(0xDEADDEAD), reg(R5))
    a.label("done")
    halt_pc = a.op("HALT") + 1
    progs.append(Program("d_bitfield_codec", [(0x200, a.finalize())], halt_pc, dump_base=0x4000, dump_words=2))

    # D5: VAX F/D/G Scientific Math Benchmark (POLYF/D/G + ACBF)
    a = Asm(0x200)
    a.op("POLYF", imm_f(2.0), imm(2, 2), rel("f_tbl"))
    a.op("MOVF", reg(R0), reg(R6))
    a.op("POLYD", imm_d(1.5), imm(2, 2), rel("d_tbl"))
    a.op("MOVD", reg(R0), reg(R8))
    a.op("POLYG", imm_g(3.0), imm(2, 2), rel("g_tbl"))
    a.op("MOVG", reg(R0), reg(R10))
    a.op("MOVF", imm_f(0.0), reg(R4))
    a.op("MOVF", imm_f(0.5), reg(R5))
    a.label("floop")
    a.op("ADDF2", reg(R5), reg(R4))
    a.op("ACBF", imm_f(2.0), imm_f(0.5), reg(R5), br16("floop"))
    halt_pc = a.op("HALT") + 1
    a.align(4)
    a.label("f_tbl"); a.long(enc_f(1.0)); a.long(enc_f(2.0)); a.long(enc_f(3.0))
    a.label("d_tbl"); a.quad(enc_d(2.0)); a.quad(enc_d(-1.0)); a.quad(enc_d(0.5))
    a.label("g_tbl"); a.quad(enc_g(1.0)); a.quad(enc_g(0.0)); a.quad(enc_g(1.0))
    progs.append(Program("d_sci_math", [(0x200, a.finalize())], halt_pc))

    # D6: Privileged MMU + 28-entry TB stress (>12 distinct P0 pages) + P0/P1/S0 + ACV/TNV + CHMK/REI + SIRR
    a = Asm(0x200)
    a.op("MTPR", imm(0x2000), lit(IPR_SCBB))
    a.op("MTPR", imm(0x3C00), lit(IPR_ISP))
    a.op("MTPR", imm(0x3E00), lit(IPR_KSP))
    a.op("MTPR", imm(0x3000), lit(IPR_SBR))
    a.op("MTPR", imm(64, 4), lit(IPR_SLR))
    a.op("MTPR", imm(0x80004000), lit(IPR_P0BR))
    a.op("MTPR", imm(64, 4), lit(IPR_P0LR))  # 64 pages in P0 (pages 32..47 stress 28-entry TB!)
    a.op("MTPR", imm(0x7F805004), lit(IPR_P1BR))
    a.op("MTPR", imm(0x001FFFFF), lit(IPR_P1LR))
    a.op("MTPR", lit(0), lit(IPR_TBIA))
    a.op("MTPR", lit(1), lit(IPR_MAPEN))
    # Touch 16 distinct pages (P0 VA 0x4000..0x5E00 -> PA 0x7000..0x8E00) twice to exercise 28-entry TB
    a.op("CLRL", reg(R3))
    a.op("MOVL", imm(0x4000), reg(R2))
    a.op("MOVL", lit(16), reg(R1))
    a.label("tb_wr")
    a.op("MOVL", reg(R1), reg_def(R2))
    a.op("ADDL2", imm(0x200, 4), reg(R2))
    a.op("SOBGTR", reg(R1), br8("tb_wr"))
    a.op("MOVL", imm(0x4000), reg(R2))
    a.op("MOVL", lit(16), reg(R1))
    a.label("tb_rd")
    a.op("ADDL2", reg_def(R2), reg(R3))
    a.op("ADDL2", imm(0x200, 4), reg(R2))
    a.op("SOBGTR", reg(R1), br8("tb_rd"))
    # P0/P1/S0 protection, TBIS, SWI, TNV rollback, User mode CHMK & ACV
    a.op("MOVL", imm(0x11223344), abs_addr(0x1000))
    a.op("PROBER", lit(3), lit(4), abs_addr(0x1000))
    a.op("MOVPSL", reg(R6))
    a.op("PROBEW", lit(3), lit(4), abs_addr(0x1200))
    a.op("MOVPSL", reg(R7))
    a.op("MTPR", imm(0x1000), lit(IPR_TBIS))
    a.op("ADDL2", lit(1), abs_addr(0x1000))
    a.op("CLRL", reg(R8))
    a.op("CLRL", reg(R9))
    a.op("CLRL", reg(R10))
    a.op("CLRL", reg(R11))
    a.op("MTPR", lit(4), lit(IPR_SIRR))
    a.op("MTPR", lit(0), lit(IPR_IPL))
    a.op("MOVL", imm(0x1400), reg(R1))
    tnv_start = a.op("MOVL", autoinc(R1), reg(R0))
    tnv_len = a.pc - tnv_start
    a.op("MOVL", reg(R1), reg(R5))
    a.op("MTPR", imm(0x7FFFFFE0), lit(IPR_USP))
    a.op("PUSHL", imm(0x03C00000))
    a.op("PUSHAL", rel("user_code"))
    a.op("REI")
    a.label("user_code")
    a.op("CHMK", lit(7))
    acv_start = a.op("MOVL", lit(9), abs_addr(0x1200))
    acv_len = a.pc - acv_start
    a.op("CHMK", imm(99, 2))
    a.label("halt_here")
    halt_pc = a.op("HALT") + 1
    a.align(4)
    a.label("swi4_h"); a.op("INCL", reg(R8)); a.op("REI")
    a.align(4)
    a.label("tnv_h")
    a.op("INCL", reg(R9))
    a.op("ADDL2", lit(8), reg(SP))
    a.op("ADDL2", lit(tnv_len), reg_def(SP))
    a.op("REI")
    a.align(4)
    a.label("acv_h")
    a.op("INCL", reg(R10))
    a.op("ADDL2", lit(8), reg(SP))
    a.op("ADDL2", lit(acv_len), reg_def(SP))
    a.op("REI")
    a.align(4)
    a.label("chmk_h")
    a.op("INCL", reg(R11))
    a.op("MOVL", autoinc(SP), reg(R4))
    a.op("CMPL", reg(R4), imm(99, 4))
    a.op("BEQL", br8("halt_here"))
    a.op("REI")
    code = a.finalize()
    scb = make_scb(0x2000, {
        0x20: a.labels["acv_h"],
        0x24: a.labels["tnv_h"],
        0x40: a.labels["chmk_h"],
        0x80 + 4 * 4: a.labels["swi4_h"],
    })
    s0pt = b"".join(le(0x80000000 | (4 << 27) | pfn, 4) for pfn in range(64))
    p0_entries = []
    for pfn in range(64):
        if pfn == 8:     # VA 0x1000 -> PA 0x6000 (PFN 0x30), UW=4
            p0_entries.append(0x80000000 | (4 << 27) | 0x30)
        elif pfn == 9:   # VA 0x1200 -> PA 0x6200 (PFN 0x31), KR=3
            p0_entries.append(0x80000000 | (3 << 27) | 0x31)
        elif pfn == 10:  # VA 0x1400 -> invalid (TNV)
            p0_entries.append(0x00000000 | (4 << 27) | 0x32)
        elif 32 <= pfn < 48:  # VA 0x4000..0x5E00 -> PA 0x7000..0x8E00 (PFN 0x38..0x47), UW=4
            p0_entries.append(0x80000000 | (4 << 27) | (0x38 + (pfn - 32)))
        else:
            p0_entries.append(0x80000000 | (4 << 27) | pfn)
    p0pt = b"".join(le(e, 4) for e in p0_entries)
    p1pt = le(0x80000000 | (4 << 27) | 0x7F, 4)
    progs.append(Program(
        "d_mmu_tb28",
        [(0x200, code), scb, (0x3000, s0pt), (0x4000, p0pt), (0x5000, p1pt)],
        halt_pc, start_sp=0x3E00, start_psl=0x001F0000, dump_base=0x6000, dump_words=2,
    ))

    # D7 (RTL-only): SCB 0xC8 emulated opcode trap (ADDP4, ADDH2; CMPC3 is native on CVAX!) + external HW IRQ
    a = Asm(0x200)
    a.op("MTPR", imm(0x2000), lit(IPR_SCBB))
    a.op("CLRL", reg(R8))
    a.op("CLRL", reg(R9))
    a.op("MTPR", lit(0), lit(IPR_IPL))
    s0 = a.op("ADDP4", lit(1), lit(2), lit(3), lit(4))
    addp4_len = a.pc - s0
    s1 = a.op("ADDH2", lit(1), lit(2))
    addh2_len = a.pc - s1
    a.label("wait_irq")
    a.op("TSTL", reg(R9))
    a.op("BEQL", br8("wait_irq"))
    halt_pc = a.op("HALT") + 1
    a.align(4)
    a.label("emul_h")
    a.op("INCL", reg(R8))
    a.op("MOVL", autoinc(SP), reg(R0))
    a.op("ADDL2", lit(4), reg(SP))
    a.op("CMPL", reg(R0), imm(0x20, 4))
    a.op("BNEQ", br8("chk_addh2"))
    a.op("ADDL2", lit(addp4_len), reg_def(SP))
    a.op("REI")
    a.label("chk_addh2")
    a.op("ADDL2", lit(addh2_len), reg_def(SP))
    a.op("REI")
    a.align(4)
    a.label("hwirq_h")
    a.op("INCL", reg(R9))
    a.op("REI")
    code = a.finalize()
    scb = make_scb(0x2000, {0xC8: a.labels["emul_h"], 0xD0: a.labels["hwirq_h"]})
    progs.append(Program(
        "d_emul_hwirq_rtl", [(0x200, code), scb], halt_pc,
        rtl_only=True, irq_cyc=250, irq_lvl=0x14, irq_vec=0xD0,
        rtl_check_eq={"R8": 2}, rtl_check_min={"R9": 1},
        note="SCB 0xC8 emulation frame (ADDP4, ADDH2) + external HW IRQ (KA655 SIMH traps ADDH2 to 0x10)",
    ))
    return progs


def build_suite_b() -> list[Program]:
    progs: list[Program] = []
    a_map = {p.name: p for p in build_suite_a() + build_suite_d()}
    for nm in ("a_addrmodes", "a_str_queue", "d_fib_sort", "d_mmu_tb28"):
        base = a_map[nm]
        stub = cache_enable_stub(base.start_pc, stub_pc=0x1E0, cadr_val=0xF0)
        progs.append(Program(
            f"b_c_{nm}", [stub, *base.segments], base.expected_halt_pc,
            start_pc=0x1E0, start_sp=base.start_sp, start_psl=base.start_psl,
            dump_base=base.dump_base, dump_words=base.dump_words,
            max_cycles=base.max_cycles * 3, wait_cycles=2, min_cache_hits=1,
        ))

    # B5: Write-through coherence & CADR 0->1 flush stress with wait=2
    a = Asm(0x200)
    a.op("MTPR", imm(0xF0, 4), lit(IPR_CADR))          # enable both ways, I+D
    a.op("MOVL", abs_addr(0x4000), reg(R0))            # fill line 0 (miss)
    a.op("MOVL", abs_addr(0x4004), reg(R1))            # hit word 1
    a.op("MOVL", imm(0x11223344, 4), abs_addr(0x4000)) # write-through hit (long)
    a.op("MOVW", imm(0xBEEF, 2), abs_addr(0x4002))     # write-through hit (word)
    a.op("MOVB", imm(0x77, 1), abs_addr(0x4004))       # write-through hit (byte)
    a.op("MOVL", abs_addr(0x4000), reg(R2))            # read back merged 0xBEEF3344
    a.op("MOVL", abs_addr(0x4004), reg(R3))            # read back merged word 1
    a.op("MTPR", lit(0), lit(IPR_CADR))                # disable cache
    a.op("MTPR", imm(0xF0, 4), lit(IPR_CADR))          # re-enable -> tag flush!
    a.op("MOVL", abs_addr(0x4000), reg(R4))            # re-fill from RAM (must match!)
    a.op("MOVL", abs_addr(0x4004), reg(R5))            # hit after re-fill
    halt_pc = a.op("HALT") + 1
    init_mem = le(0xDEADBEEF, 4) + le(0xCAFEBABE, 4)
    progs.append(Program(
        "b_c_wt_flush", [(0x200, a.finalize()), (0x4000, init_mem)], halt_pc,
        dump_base=0x4000, dump_words=2, wait_cycles=2, min_cache_hits=2,
    ))
    return progs


def build_suite_c(count: int = 200, seed: int = 20261226) -> list[Program]:
    rng = random.Random(seed)
    progs: list[Program] = []
    alu2_ops = ["ADDL2", "SUBL2", "BISL2", "BICL2", "XORL2", "ADDB2", "SUBB2", "ADDW2", "SUBW2", "MULL2", "MNEGL", "MCOML"]
    alu1_ops = ["INCB", "DECB", "INCW", "DECW", "INCL", "DECL", "CLRL", "TSTL"]
    for idx in range(count):
        a = Asm(0x200)
        for r in range(6):
            a.op("MOVL", imm(rng.randint(0, 0xFFFFFFFF)), reg(r))
        a.op("MOVL", imm(0x4000), reg(R6))
        n_ins = rng.randint(8, 22)
        for _ in range(n_ins):
            kind = rng.choice(["alu2", "alu1", "mov", "shift", "cmp_br", "mem", "str"])
            dst = rng.randint(0, 5)
            src = rng.randint(0, 5)
            if kind == "alu2":
                mn = rng.choice(alu2_ops)
                if rng.random() < 0.4:
                    isz = 1 if mn.endswith("B2") else (2 if mn.endswith("W2") else 4)
                    a.op(mn, imm(rng.randint(0, (1 << (8 * isz)) - 1), isz), reg(dst))
                else:
                    a.op(mn, reg(src), reg(dst))
            elif kind == "alu1":
                a.op(rng.choice(alu1_ops), reg(dst))
            elif kind == "mov":
                mn = rng.choice(["MOVB", "MOVW", "MOVL", "CVTBL", "CVTWL", "MOVZBL", "MOVZWL"])
                a.op(mn, reg(src), reg(dst))
            elif kind == "shift":
                mn = rng.choice(["ASHL", "ROTL"])
                cnt = rng.randint(-15, 15) & 0xFF
                a.op(mn, imm(cnt, 1), reg(src), reg(dst))
            elif kind == "cmp_br":
                mn = rng.choice(["CMPL", "CMPW", "CMPB", "BITL"])
                a.op(mn, reg(src), reg(dst))
                br = rng.choice(["BNEQ", "BEQL", "BGTR", "BLEQ", "BGTRU", "BLSSU"])
                lbl = f"s_{rng.randint(0, 999999)}_{len(a.buf)}"
                a.op(br, br8(lbl))
                a.op("ADDL2", lit(rng.randint(1, 31)), reg(dst))
                a.label(lbl)
            elif kind == "str":
                s_op = rng.choice(["CMPC3", "LOCC", "SKPC"])
                ln = rng.randint(0, 8)
                if s_op == "CMPC3":
                    a.op("CMPC3", lit(ln), abs_addr(0x4000), abs_addr(0x4010))
                else:
                    ch = rng.randint(0, 0xFF)
                    a.op(s_op, imm(ch, 1), lit(ln), abs_addr(0x4000))
            else:
                off = rng.randint(0, 7) * 4
                if rng.random() < 0.5:
                    a.op("MOVL", reg(src), bdisp(off, R6))
                else:
                    a.op("ADDL2", bdisp(off, R6), reg(dst))
        halt_pc = a.op("HALT") + 1
        data = b"".join(le(rng.randint(0, 0xFFFFFFFF), 4) for _ in range(8))
        progs.append(Program(
            f"c_fuzz_{idx:03d}", [(0x200, a.finalize()), (0x4000, data)],
            halt_pc, dump_base=0x4000, dump_words=8,
        ))
    return progs


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--suite", choices=["all", "a", "b", "c", "d"], default="all")
    ap.add_argument("--fuzz-count", type=int, default=200)
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--trace-fail", action="store_true")
    ap.add_argument("--only", default="")
    args = ap.parse_args()

    progs: list[Program] = []
    if args.suite in ("all", "a"):
        progs.extend(build_suite_a())
    if args.suite in ("all", "d"):
        progs.extend(build_suite_d())
    if args.suite in ("all", "b"):
        progs.extend(build_suite_b())
    if args.suite in ("all", "c"):
        progs.extend(build_suite_c(count=args.fuzz_count))
    if args.only:
        progs = [p for p in progs if args.only in p.name]

    passed = 0
    failed = 0
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as ex:
        futs = [ex.submit(check_program, p, args.trace_fail) for p in progs]
        for fut in futs:
            ok, msg = fut.result()
            if ok:
                passed += 1
                print(msg)
            else:
                failed += 1
                print("FAIL:", msg)

    print(f"\nSUMMARY: {passed}/{passed + failed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
