#!/usr/bin/env python3
"""MicroVAX 78032 (DC333) + 78132 (DC337) regression suite vs SIMH /usr/bin/vax.

Suites:
  A: Directed ISA & all 21 VAX addressing modes
  B: DAL bus wait-state invariance (wait=0 vs wait=2)
  C: 200 randomized differential fuzz programs ending in HALT
  D: 6 realistic VAX software benchmarks + RTL-only SCB 0xC8 & HW IRQ test
"""

from __future__ import annotations

import argparse
import concurrent.futures
import random
import sys
from pathlib import Path

from simh_oracle import Program, check_program
from vax_asm import (
    AP, Asm, FP, IPR_IPL, IPR_ISP, IPR_KSP, IPR_MAPEN, IPR_P0BR, IPR_P0LR,
    IPR_P1BR, IPR_P1LR, IPR_SBR, IPR_SCBB, IPR_SIRR, IPR_SISR, IPR_SLR,
    IPR_TBCHK, IPR_TBIA, IPR_TBIS, IPR_USP, PC, R0, R1, R2, R3, R4, R5, R6,
    R7, R8, R9, R10, R11, SP,
    abs_addr, autodec, autoinc, autoinc_def, bdisp, bdisp_def, br8, br16,
    enc_d, enc_f, enc_g, imm, imm_d, imm_f, imm_g, indexed, ldisp, ldisp_def,
    le, lit, reg, reg_def, rel, rel_def, wdisp, wdisp_def,
)

# Common SCB helper: place a 512-byte zeroed SCB at scb_base with handler entries
def make_scb(scb_base: int, handlers: dict[int, int]) -> tuple[int, bytes]:
    buf = bytearray(0x200)
    for off, addr in handlers.items():
        buf[off:off + 4] = le(addr, 4)
    return scb_base, bytes(buf)


def build_suite_a() -> list[Program]:
    progs: list[Program] = []

    # A1: All addressing modes
    a = Asm(0x200)
    a.op("MOVL", rel("data_ptr"), reg(R0))          # PC-rel
    a.op("MOVL", rel_def("ptr_to_val"), reg(R1))    # PC-rel deferred
    a.op("MOVL", imm(0x12345678), reg(R2))          # immediate
    a.op("MOVL", abs_addr(0x4000), reg(R3))         # absolute
    a.op("MOVL", lit(42), reg(R4))                  # literal
    a.op("MOVAL", rel("arr"), reg(R5))
    a.op("MOVL", autoinc(R5), reg(R6))              # (R5)+
    a.op("MOVL", reg_def(R5), reg(R7))              # (R5)
    a.op("MOVL", autodec(R5), reg(R8))              # -(R5)
    a.op("MOVAL", rel("ptrs"), reg(R9))
    a.op("MOVL", autoinc_def(R9), reg(R10))         # @(R9)+
    a.op("MOVL", bdisp(4, R5), reg(R11))            # b^disp(R5)
    a.op("ADDL2", wdisp(8, R5), reg(R11))           # w^disp(R5)
    a.op("ADDL2", ldisp(12, R5), reg(R11))          # l^disp(R5)
    a.op("ADDL2", bdisp_def(4, R9), reg(R11))       # @b^disp(R9)
    a.op("ADDL2", wdisp_def(8, R9), reg(R11))       # @w^disp(R9)
    a.op("ADDL2", ldisp_def(12, R9), reg(R11))      # @l^disp(R9)
    a.op("MOVL", lit(2), reg(R0))
    a.op("ADDL2", indexed(R0, rel("arr")), reg(R11))# rel[R0]
    a.op("ADDL2", indexed(R0, bdisp(0, R5)), reg(R11))
    # Byte/word PC-rel disp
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
    a.op("DIVB3", imm(0x05, 1), imm(0xF6, 1), reg(R9))  # -10 / 5 = -2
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
    a.op("ASHQ", imm(0xFC, 1), reg(R0), reg(R2))   # >> 4 arithmetic
    a.op("ASHQ", imm(0x05, 1), reg(R2), reg(R4))   # << 5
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
    # ACBL: 0..10 step 2 -> sum in R4
    a.op("CLRL", reg(R4))
    a.op("CLRL", reg(R5))
    a.label("loop3")
    a.op("ADDL2", reg(R5), reg(R4))
    a.op("ACBL", lit(10), lit(2), reg(R5), br16("loop3"))
    # CASEL selector=2, base=1, limit=3 -> entry 1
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
    # INDEX(sub=3, low=1, high=10, size=4, indexin=5) -> (5+3)*4 = 32
    a.op("INDEX", lit(3), lit(1), lit(10), lit(4), lit(5), reg(R7))
    # BBSS / BBCC / BLBS / BLBC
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
    a.word(0x000C)  # save R2, R3
    a.op("MOVL", bdisp(4, AP), reg(R2))
    a.op("MOVL", bdisp(8, AP), reg(R3))
    a.op("ADDL3", reg(R2), reg(R3), reg(R0))
    a.op("RET")
    a.align(4)
    a.label("arglist"); a.long(2); a.long(100); a.long(234)
    progs.append(Program("a_subr_call_stk", [(0x200, a.finalize())], halt_pc))

    # A6: MOVC3/MOVC5 (normal, pad, truncate, forward/backward overlap) & INSQUE/REMQUE
    a = Asm(0x200)
    # Normal copy 0x4000 -> 0x4040 (12 bytes)
    a.op("MOVC3", lit(12), abs_addr(0x4000), abs_addr(0x4040))
    # Pad copy 5 bytes -> 12 bytes fill 0xAA
    a.op("MOVC5", lit(5), abs_addr(0x4000), imm(0xAA, 1), lit(12), abs_addr(0x4060))
    # Truncate copy 12 bytes -> 4 bytes
    a.op("MOVC5", lit(12), abs_addr(0x4000), imm(0x55, 1), lit(4), abs_addr(0x4080))
    # Backward overlap: src=0x4000, dst=0x4003, len=8
    a.op("MOVC3", lit(8), abs_addr(0x4000), abs_addr(0x4003))
    # Forward overlap: src=0x4044, dst=0x4040, len=8
    a.op("MOVC3", lit(8), abs_addr(0x4044), abs_addr(0x4040))
    # INSQUE/REMQUE circular doubly-linked list at 0x4100 (head), 0x4110 (e1), 0x4120 (e2)
    a.op("MOVL", imm(0x4100), abs_addr(0x4100))
    a.op("MOVL", imm(0x4100), abs_addr(0x4104))
    a.op("INSQUE", abs_addr(0x4110), abs_addr(0x4100))
    a.op("INSQUE", abs_addr(0x4120), abs_addr(0x4110))
    a.op("REMQUE", abs_addr(0x4110), reg(R8))
    # ADAWI
    a.op("MOVW", imm(100, 2), abs_addr(0x4140))
    a.op("ADAWI", imm(23, 2), abs_addr(0x4140))
    halt_pc = a.op("HALT") + 1
    src = bytes(range(0x11, 0x1D))
    progs.append(Program(
        "a_str_queue",
        [(0x200, a.finalize()), (0x4000, src)],
        halt_pc, dump_base=0x4000, dump_words=20,
    ))

    # A7: F/D/G Floating-point via dec_78132 coprocessor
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

    return progs


def build_suite_d() -> list[Program]:
    progs: list[Program] = []

    # D1: Sieve of Eratosthenes up to N=128 (bytes at 0x4000)
    a = Asm(0x200)
    N = 128
    a.op("MOVC5", lit(0), abs_addr(0x4000), lit(1), imm(N, 2), abs_addr(0x4000))
    a.op("CLRB", abs_addr(0x4000))
    a.op("CLRB", abs_addr(0x4001))
    a.op("MOVL", lit(2), reg(R6))  # i = 2
    a.label("outer")
    a.op("CMPL", reg(R6), lit(12))
    a.op("BGTR", br8("count_primes"))
    a.op("TSTB", indexed(R6, abs_addr(0x4000)))
    a.op("BEQL", br8("next_i"))
    a.op("MULL3", reg(R6), reg(R6), reg(R7))  # j = i * i
    a.label("inner")
    a.op("CMPL", reg(R7), imm(N, 4))
    a.op("BGEQ", br8("next_i"))
    a.op("CLRB", indexed(R7, abs_addr(0x4000)))
    a.op("ADDL2", reg(R6), reg(R7))
    a.op("BRB", br8("inner"))
    a.label("next_i")
    a.op("AOBLEQ", lit(12), reg(R6), br8("outer"))
    a.label("count_primes")
    a.op("CLRL", reg(R0))  # prime count
    a.op("CLRL", reg(R1))  # sum of primes
    a.op("CLRL", reg(R6))
    a.label("cnt_loop")
    a.op("TSTB", indexed(R6, abs_addr(0x4000)))
    a.op("BEQL", br8("not_p"))
    a.op("INCL", reg(R0))
    a.op("ADDL2", reg(R6), reg(R1))
    a.label("not_p")
    a.op("AOBLSS", imm(N, 4), reg(R6), br8("cnt_loop"))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("d_sieve", [(0x200, a.finalize())], halt_pc, dump_base=0x4000, dump_words=32))

    # D2: Recursive Fibonacci(10)=55 + Array sort via CALLS/CALLG/RET
    a = Asm(0x200)
    a.op("PUSHL", lit(10))
    a.op("CALLS", lit(1), rel("fib"))
    a.op("MOVL", reg(R0), reg(R8))  # R8 = 55
    # Bubble/selection sort 8 longs at 0x4000 using CALLS swap
    a.op("MOVL", lit(7), reg(R6))  # outer n-1..1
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
    a.word(0x000C)  # save R2, R3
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

    # D3: Kernel Linked-List Queue Scheduler (INSQUE/REMQUE + MOVC3/MOVC5)
    a = Asm(0x200)
    # Clean FIFO dequeue using @0x4000 (head.flink)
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
    # Copy TCB block
    a.op("MOVC3", lit(16), abs_addr(0x4010), abs_addr(0x4080))
    a.op("MOVC5", lit(8), abs_addr(0x4080), imm(0xCC, 1), lit(16), abs_addr(0x40A0))
    halt_pc = a.op("HALT") + 1
    progs.append(Program("d_queue_sched", [(0x200, a.finalize())], halt_pc, dump_base=0x4000, dump_words=16))

    # D4: Variable-length bitfield codec (INSV/EXTV/EXTZV/FFS/FFC/CMPV/CMPZV)
    a = Asm(0x200)
    a.op("CLRL", abs_addr(0x4000))
    a.op("CLRL", abs_addr(0x4004))
    a.op("INSV", imm(0x5A, 4), lit(3), lit(7), abs_addr(0x4000))
    a.op("INSV", imm(0x0123, 4), lit(28), lit(12), abs_addr(0x4000))  # crosses word boundary!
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

    # D5: VAX F/D/G Scientific Math Benchmark (POLYF/POLYD/POLYG + EMODF/EMODD + ACBF)
    a = Asm(0x200)
    # POLYF(x=2.0, deg=2, tbl=[1.0, 2.0, 3.0]) = (1*2 + 2)*2 + 3 = 11.0
    a.op("POLYF", imm_f(2.0), imm(2, 2), rel("f_tbl"))
    a.op("MOVF", reg(R0), reg(R6))
    # POLYD(x=1.5, deg=2, tbl=[2.0, -1.0, 0.5]) = (2*1.5 - 1)*1.5 + 0.5 = 3.5
    a.op("POLYD", imm_d(1.5), imm(2, 2), rel("d_tbl"))
    a.op("MOVD", reg(R0), reg(R8))
    # POLYG(x=3.0, deg=2, tbl=[1.0, 0.0, 1.0]) = 10.0
    a.op("POLYG", imm_g(3.0), imm(2, 2), rel("g_tbl"))
    a.op("MOVG", reg(R0), reg(R10))
    # ACBF loop: sum 0.5 + 1.0 + 1.5 + 2.0 = 5.0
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

    # D6: Privileged MMU + SCB Exceptions & SWI (MAPEN=1, P0/P1/S0, TBIA/TBIS/TBCHK, PROBER/W, CHMK/REI, ACV, TNV, SIRR)
    # Physical layout:
    #   0x0200: kernel code (identity-mapped in P0 pages 0..31, UW=4)
    #   0x2000: SCB (512 bytes)
    #   0x3000: S0 page table (maps S0 VA 0x80000000.. -> PA 0x00000000..0x7E00)
    #   0x3C00: ISP (interrupt stack, P0 page 30, identity-mapped)
    #   0x3E00: KSP (kernel stack, P0 page 31, identity-mapped)
    #   0x4000: P0 page table (VA 0x1000->PA 0x6000 UW=4, VA 0x1200->PA 0x6200 KR=3, VA 0x1400 invalid)
    #   0x5000: P1 page table (1 page at VA 0x7FFFFE00 -> PA 0xFE00, UW=4)
    #   0x6000: data scratch page (mapped at P0 VA 0x1000)
    #   P1BR = 0x80005000 - 4*0x1FFFFF = 0x7F805004
    a = Asm(0x200)
    a.op("MTPR", imm(0x2000), lit(IPR_SCBB))
    a.op("MTPR", imm(0x3C00), lit(IPR_ISP))
    a.op("MTPR", imm(0x3E00), lit(IPR_KSP))
    a.op("MTPR", imm(0x3000), lit(IPR_SBR))
    a.op("MTPR", imm(64, 4), lit(IPR_SLR))
    a.op("MTPR", imm(0x80004000), lit(IPR_P0BR))
    a.op("MTPR", lit(32), lit(IPR_P0LR))
    a.op("MTPR", imm(0x7F805004), lit(IPR_P1BR))
    a.op("MTPR", imm(0x001FFFFF), lit(IPR_P1LR))  # only top page 0x7FFFFE00..0x7FFFFFFF valid
    a.op("MTPR", lit(0), lit(IPR_TBIA))
    a.op("MTPR", lit(1), lit(IPR_MAPEN))
    # Touch VA 0x1000 (maps to PA 0x6000) to populate TB
    a.op("MOVL", imm(0x11223344), abs_addr(0x1000))
    a.op("PROBER", lit(3), lit(4), abs_addr(0x1000))
    a.op("MOVPSL", reg(R6))
    a.op("PROBEW", lit(3), lit(4), abs_addr(0x1200))  # page 9 is KR (prot=3) -> User write fails
    a.op("MOVPSL", reg(R7))
    # TBIS on 0x1000 and verify write still works via re-walk
    a.op("MTPR", imm(0x1000), lit(IPR_TBIS))
    a.op("ADDL2", lit(1), abs_addr(0x1000))
    # Trigger SWI level 4 via SIRR + lower IPL to 0
    a.op("CLRL", reg(R8))   # SWI counter
    a.op("CLRL", reg(R9))   # TNV count
    a.op("CLRL", reg(R10))  # ACV count
    a.op("CLRL", reg(R11))  # CHMK count
    a.op("MTPR", lit(4), lit(IPR_SIRR))
    a.op("MTPR", lit(0), lit(IPR_IPL))
    # Trigger TNV at VA 0x1400 (page 10 invalid) with (R1)+ to verify rollback!
    a.op("MOVL", imm(0x1400), reg(R1))
    a.label("tnv_site")
    tnv_start = a.op("MOVL", autoinc(R1), reg(R0))
    tnv_len = a.pc - tnv_start
    # Check R1 wasn't corrupted (R1 == 0x1400 saved before fixup)
    a.op("MOVL", reg(R1), reg(R5))
    # Drop to User mode via REI pushing PC=user_code, PSL=0x03C00000 (CURMOD=U=3, PRVMOD=U=3)
    a.op("MTPR", imm(0x7FFFFFE0), lit(IPR_USP))
    a.op("PUSHL", imm(0x03C00000))
    a.op("PUSHAL", rel("user_code"))
    a.op("REI")
    a.label("user_code")
    a.op("CHMK", lit(7))
    # Trigger ACV by writing KR page 0x1200 in User mode
    a.label("acv_site")
    acv_start = a.op("MOVL", lit(9), abs_addr(0x1200))
    acv_len = a.pc - acv_start
    # Re-enter Kernel via CHMK #99 to halt
    a.op("CHMK", imm(99, 2))
    a.label("halt_here")
    halt_pc = a.op("HALT") + 1
    # Handlers (Kernel mode, 4-byte aligned for VAX SCB vectors)
    a.align(4)
    a.label("swi4_h")
    a.op("INCL", reg(R8))
    a.op("REI")
    a.align(4)
    a.label("tnv_h")
    a.op("INCL", reg(R9))
    a.op("ADDL2", lit(8), reg(SP))          # pop 2 fault params (flags, va)
    a.op("ADDL2", lit(tnv_len), reg_def(SP))# skip faulting MOVL (R1)+, R0
    a.op("REI")
    a.align(4)
    a.label("acv_h")
    a.op("INCL", reg(R10))
    a.op("ADDL2", lit(8), reg(SP))          # pop 2 fault params (flags, va)
    a.op("ADDL2", lit(acv_len), reg_def(SP))# skip faulting MOVL #9, @#0x1200
    a.op("REI")
    a.align(4)
    a.label("chmk_h")
    a.op("INCL", reg(R11))
    a.op("MOVL", autoinc(SP), reg(R4))      # pop chmk code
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
    # Build S0PT (PA 0x3000): 64 PTEs mapping PA 0x0000..0x7E00 (PFN 0..63), V=1, PROT=UW(4)
    s0pt = b"".join(le(0x80000000 | (4 << 27) | pfn, 4) for pfn in range(64))
    # Build P0PT (PA 0x4000): 32 PTEs
    p0_entries = []
    for pfn in range(32):
        if pfn == 8:     # VA 0x1000 -> PA 0x6000 (PFN 0x30), UW=4
            p0_entries.append(0x80000000 | (4 << 27) | 0x30)
        elif pfn == 9:   # VA 0x1200 -> PA 0x6200 (PFN 0x31), KR=3
            p0_entries.append(0x80000000 | (3 << 27) | 0x31)
        elif pfn == 10:  # VA 0x1400 -> invalid (TNV)
            p0_entries.append(0x00000000 | (4 << 27) | 0x32)
        else:            # identity map code/SCB/S0PT/ISP/KSP with UW=4
            p0_entries.append(0x80000000 | (4 << 27) | pfn)
    p0pt = b"".join(le(e, 4) for e in p0_entries)
    # Build P1PT (PA 0x5000): 1 PTE mapping VA 0x7FFFFE00 -> PA 0xFE00 (PFN 0x7F), UW=4
    p1pt = le(0x80000000 | (4 << 27) | 0x7F, 4)
    progs.append(Program(
        "d_mmu_exc",
        [(0x200, code), scb, (0x3000, s0pt), (0x4000, p0pt), (0x5000, p1pt)],
        halt_pc, start_sp=0x3E00, start_psl=0x001F0000, dump_base=0x6000, dump_words=2,
        check_psl_mask=0xFFFFFFFF,
    ))

    # D7 (RTL-only): MicroVAX 78032 SCB 0xC8 emulated opcode trap + external HW IRQ
    a = Asm(0x200)
    a.op("MTPR", imm(0x2000), lit(IPR_SCBB))
    a.op("CLRL", reg(R8))   # emulated trap count
    a.op("CLRL", reg(R9))   # HW IRQ count
    a.op("MTPR", lit(0), lit(IPR_IPL))
    # Trigger emulated opcodes: ADDP4 (0x20), CMPC3 (0x29), ADDH2 (0xFD 0x60)
    s0 = a.op("ADDP4", lit(1), lit(2), lit(3), lit(4))
    addp4_len = a.pc - s0
    s1 = a.op("CMPC3", lit(1), lit(2), lit(3))
    cmpc3_len = a.pc - s1
    s2 = a.op("ADDH2", lit(1), lit(2))
    addh2_len = a.pc - s2
    # Wait loop until R9 >= 1 (external HW IRQ fires around cycle 250)
    a.label("wait_irq")
    a.op("TSTL", reg(R9))
    a.op("BEQL", br8("wait_irq"))
    halt_pc = a.op("HALT") + 1
    a.align(4)
    a.label("emul_h")
    a.op("INCL", reg(R8))
    a.op("MOVL", autoinc(SP), reg(R0))      # pop param0 = {16'd0, cur_opcode}
    a.op("ADDL2", lit(4), reg(SP))          # pop param1 = pc_snap
    a.op("CMPL", reg(R0), imm(0x20, 4))
    a.op("BNEQ", br8("chk_cmpc3"))
    a.op("ADDL2", lit(addp4_len), reg_def(SP))
    a.op("REI")
    a.label("chk_cmpc3")
    a.op("CMPL", reg(R0), imm(0x29, 4))
    a.op("BNEQ", br8("chk_addh2"))
    a.op("ADDL2", lit(cmpc3_len), reg_def(SP))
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
        rtl_check_eq={"R8": 3}, rtl_check_min={"R9": 1},
        note="SCB 0xC8 emulation frame + external HW IRQ (KA655 SIMH runs CMPC3 natively and traps ADDH2 to 0x10)",
    ))
    return progs


def build_suite_c(count: int = 200, seed: int = 20261225) -> list[Program]:
    rng = random.Random(seed)
    progs: list[Program] = []
    alu2_ops = ["ADDL2", "SUBL2", "BISL2", "BICL2", "XORL2", "ADDB2", "SUBB2", "ADDW2", "SUBW2", "MULL2", "MNEGL", "MCOML"]
    alu1_ops = ["INCB", "DECB", "INCW", "DECW", "INCL", "DECL", "CLRL", "TSTL"]
    for idx in range(count):
        a = Asm(0x200)
        # Seed registers R0..R5 deterministically with non-trivial values
        for r in range(6):
            a.op("MOVL", imm(rng.randint(0, 0xFFFFFFFF)), reg(r))
        # Scratch buffer at 0x4000
        a.op("MOVL", imm(0x4000), reg(R6))
        n_ins = rng.randint(8, 22)
        for _ in range(n_ins):
            kind = rng.choice(["alu2", "alu1", "mov", "shift", "cmp_br", "mem"])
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
        a_map = {p.name: p for p in build_suite_a() + build_suite_d()}
        for nm in ("a_addrmodes", "a_str_queue", "d_fib_sort", "d_mmu_exc"):
            base = a_map[nm]
            progs.append(Program(
                f"b_w2_{nm}", base.segments, base.expected_halt_pc,
                start_pc=base.start_pc, start_sp=base.start_sp, start_psl=base.start_psl,
                dump_base=base.dump_base, dump_words=base.dump_words,
                max_cycles=base.max_cycles * 3, wait_cycles=2,
            ))
    if args.suite in ("all", "c"):
        progs.extend(build_suite_c(count=args.fuzz_count))
    if args.only:
        progs = [p for p in progs if args.only in p.name]

    passed = 0
    failed = 0
    failures: list[str] = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.jobs)) as ex:
        futs = [ex.submit(check_program, p, args.trace_fail) for p in progs]
        for fut in futs:
            ok, msg = fut.result()
            if ok:
                passed += 1
                print(msg)
            else:
                failed += 1
                failures.append(msg)
                print("FAIL:", msg)

    print(f"\nSUMMARY: {passed}/{passed + failed} passed, {failed} failed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
