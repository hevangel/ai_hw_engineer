# Test Plan: iAPX 432 General Data Processor (43201 and 43202)

**Status: stages 0 to 7 run, the rest is planned.** This covers both chips. The stages are those of the [implementation plan](implementation_plan.md).

| Stage | Test | Content |
| --- | --- | --- |
| 0 | Table checks | The checkers of both `spec/` folders and `check_microcode.py` run in `scripts/run_all.sh`. With AdaPX: `check_adapx.py` and `check_microcode.py` with the library |
| 1 | `tb_intel_43201_decoder` | All 245 operator rows with every format and reference form, at all 32 bit positions, with random gaps in the stream. Expected fields come from an encoder in Python that reads the tables. Undefined codes and streams cut off at the end of the object |
| 2 | `tb_intel_43202_bus` | All lengths, stretch, cancel, bus error, message signal in every state. Partner: a slave model with noise on ICS and ACD wherever they mean nothing. Then the joint test of the 43204, with these blocks in place of its three processor models |
| 3 | `tb_intel_43202_address` | Random directories, tables and refinements. Hits, misses and each flush; stale entries must stay visible until the flush. Every type, rights and length fault. Expected results and accesses come from the model `gdp_address.py`, which `check_address.py` compares with AdaPX. Once more with the bus master in between |
| 4 | `tb_intel_43202_alu` | Every operator with corner values and random values against exact arithmetic. All rows of the data operator fault table |
| 4 | `tb_intel_gdp_programs` | Random programs with exact memory, stack, SP and IP compared after each instruction, and hand-written programs with known answers. Every bus access is compared too. Expected values come from `gdp_core.py`, which `check_programs.py` compares with AdaPX. Two cache sizes |
| 5 | `tb_intel_43202_fpu` | Every operator and type in every precision and rounding mode, all classes of operands, sums and products at the limits of the range, each fault with its exceptional result. Expected values come from the exact model `gdp_float.py`. `check_float.py` compares it with the host's x87 unit, `check_float_adapx.py` with AdaPX. `check_fp.py` checks the signed zero table |
| 5 | `tb_intel_gdp_programs` | The same programs, now with all data operators, random modes and exceptional results |
| 6 | `tb_intel_gdp_programs` | Every fault of every data operator from the fault table, with every byte of the fault data area, in directed programs. The random programs now have a fault handler, a trace routine and four instruction objects, open and closed, in all trace modes; handlers and trace objects are sometimes missing or wrong, and bus errors hit any access. A missing case fails the run. Three more hand-written programs: a handler that repairs overflows, full trace of a loop, flow trace of a subroutine with breakpoints. `check_programs.py` compares all of it with AdaPX |
| 7 | `tb_intel_gdp_programs` | 20 object operators in the random programs, which now have several contexts, domains and refinements. Then single instructions of these operators taken out of such programs and run again with one thing changed: a bus error at each access in turn, each object, descriptor and right that the operator reads changed, and a change by another processor in between. Every bus access is compared, so stray writes are found. A fault of an operator's own list that never happens fails the run. Seven more hand-written programs: recursion, a subroutine without the environments of its caller, a type manager, a refined domain, a fault raised in the caller, traced calls, local objects |
| 8, 9 | Operator tests | Each object operator: normal case, each fault in its list, and a fault at every step. The complete memory is compared, so stray writes are found |
| 9, 10 | Two processors on one memory | Ports full and empty, blocked senders and receivers, locks held for longer than 32 retries, messages during every kind of instruction |
| 10 | Start | INIT with memory contents only; every message in every processor state |
| 11 | Pads | Inputs valid only around their edge and noise otherwise; outputs change only at theirs; a fault on each compared pin |
| 12 | Joint system test | The joint test of the 43204 with real processors in place of its models |

## Rules for every stage

- The next instruction address after each instruction is compared exactly. No padding hides a wrong one.
- Faults are put into copies of the RTL one at a time. The unmodified RTL must pass first. A missed fault extends the test or is explained in the report.
- Tests start from random power-up state and run with at least three seeds.
- A test counts how often each case it claims to cover has happened, and fails if one never did.
- An outside source is named with each test, or the report says that there is none.

## Not possible at present

Real Release 3.2 programs were not found. Programs for the Release 1.0 test board (`iapx432-sbc`) use a different encoding and are not used.
