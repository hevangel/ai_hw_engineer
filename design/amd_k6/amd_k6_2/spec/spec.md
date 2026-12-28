# Specification: AMD-K6-2, Model 8

The K6-2 is the [K6](../../amd_k6/spec/spec.md) with new multimedia units, new instructions and, from stepping 8 on, new
memory control registers. Everything in the K6's specification applies unless this document changes it.
Numbers A1 to A119 and C1 to C23 are the K6's; those of the K6-2 begin at A201 and C201.

## Sources

| Short | Document |
| --- | --- |
| DS2 | [21850J](https://www.ardent-tool.com/CPU/docs/AMD/K6/21850j.pdf), AMD-K6-2 Processor Data Sheet, February 2000 |
| 3DN | [21928G](https://www.amd.com/content/dam/amd/en/documents/archived-tech-docs/programmer-references/21928.pdf), 3DNow! Technology Manual, March 2000 |
| HC | [Hot Chips 10](https://old.hotchips.org/wp-content/uploads/hc_archives/hc10/3_Tue/HC10.S10/HC10.10.3.pdf), "AMD 3DNow! Technology and the K6-2 Microprocessor", by S. Oberman, F. Weber, N. Juffa and G. Favor of AMD, August 1998 |
| MPR2 | [Microprocessor Report 12-07](https://www.cecs.uci.edu/~papers/mpr/MPR/19980601/120707.pdf), 1 June 1998 |
| OPT | [21924D](https://www.ardent-tool.com/CPU/docs/AMD/K6/21924d.pdf), Code Optimization Application Note, January 2000 |
| BIOS | [21329L](https://www.ardent-tool.com/CPU/docs/AMD/K6/21329l.pdf), BIOS Design Application Note, December 1999 |
| ID | [20734N](https://www.ardent-tool.com/CPU/docs/AMD/recognition/20734n.pdf), Processor Recognition, August 1999 |
| REV | [21641F](https://www.ardent-tool.com/CPU/docs/AMD/K6/revs/21641f.pdf), K6-2 Revision Guide, June 1999 |
| SYS | [21086C](https://www.ardent-tool.com/CPU/docs/AMD/21086.pdf), SYSCALL and SYSRET, May 1998 |
| TAB | [US 6,256,653](https://patents.google.com/patent/US6256653B1/en), Multi-function bipartite look-up table, by S. Oberman of AMD |
| ITER | [US 6,115,733](https://patents.google.com/patent/US6115733A/en), Reciprocals and reciprocal square roots, by S. Oberman and others of AMD |
| COMP | [US 6,115,732](https://patents.google.com/patent/US6115732A/en), Compressing intermediate products, by S. Oberman and others of AMD |

DS, PAT, SCH, MEM and the other short names of the K6's specification keep their meaning.

## Two kinds of Model 8

DS2 describes one core with two sets of registers. `GEN` of `src/k6_2.sv` selects them.

| | `GEN` 1: Model 8/[7:0] | `GEN` 2: Model 8/[F:8] | Source |
| --- | --- | --- | --- |
| Stepping built here | 0 | Ch | REV |
| MSRs | MCAR, MCTR, TR12, TSC, EFER, STAR, WHCR | The same and UWCCR, PSOR, PFIR | DS2 tables 5 and 12 |
| EFER | Bit 0 SCE. Other bits read 0 | Bits 3:2 EWBEC, 1 DPE, 0 SCE. Writing 1 to another bit is exception 13. 2 after RESET | DS2 tables 6, 13, 32 |
| WHCR | As in the K6: WCDE 8, WAELIM 7:1, WAE15M 0 | WAELIM 31:22, WAE15M 16 | DS2 figures 36 and 47 |
| Write merge buffer, UC and WC ranges | None | 8 bytes, two ranges | DS2 ch. 8 |
| BF2 to BF0 = 110 | Ratio 2.0 | Ratio 6.0 | DS2 table 18 |
| Boundary scan order | DS2 table 47, that of the K6 | DS2 table 48 (`spec/bsr.txt`) | DS2 11.3 |
| Function 1 EDX, function 80000001h EDX | 008001BFh, 808009BFh | 008021BFh, 808029BFh | ID table 19 |
| Global pages | None | CR4.PGE and bit G | ID, C203 |

`GEN` 0 of the shared files in `../amd_k6/src` is the K6, Models 6 and 7.

## Differences from the K6

| | K6 | K6-2 | Source |
| --- | --- | --- | --- |
| Multimedia units | One, in the pipeline of X | One MMX ALU in each pipeline; shared by both: shifter, multiplier, 3DNow! ALU | DS2 2.6, figure 6 |
| MMX instructions per clock | One decoded, one executed | Two decoded, two executed, in any combination | DS2 2.4, HC, OPT |
| 3DNow! | None | 21 instructions, up to four floating-point results per clock | 3DN |
| ADC and SBB | Short or long decoded | Vector decoded | DS2 table 14, OPT table 6; C201 |
| MOVD to an MMX register from an integer register | Store and load operation | One operation of a multimedia unit | DS2 table 16 |
| STOSW, STOSD | The address update is `alu` | `alux` | DS2 table 14 |
| Prefetching | Second line of a code sector | Also the other line of a data sector after a read miss; PREFETCH | DS2 7.8 |
| SYSCALL, SYSRET | Model 7 only | Yes | DS2 table 14 |
| Bus clock | 66 MHz | 100 MHz (Super7). The protocol is the same | DS2 ch. 5 |
| Registers for MMX | Not given | 9 committed, 12 for renaming | DS2 2.5; A201 |

Sizes of caches and TLBs, the scheduler, branch prediction, x87, bus states, SMM, self-test and clock control are the same.

## Decoding

| Rule | Source |
| --- | --- |
| Type and operations of each instruction as in DS2 tables 14 to 17, with the K6's corrections C4 to C10 and C202 | DS2 |
| MMX and 3DNow! instructions decode in either or both of the short decoders, without pairing rules. EMMS, FEMMS, PREFETCH and PREFETCHW are vector decoded | DS2 2.4 |
| x87 instructions need the first decoder; another instruction may follow in the second, but not an MMX or 3DNow! instruction, A202 | DS2 2.4 |
| 3DNow!: 0Fh 0Fh, mod r/m, SIB, displacement, then a suffix byte that names the operation. It counts as part of the length | 3DN |
| A suffix that 3DN does not list | Exception 6, A203 |
| Without predecode bits an MMX instruction is vector decoded, a 3DNow! instruction long decoded | OPT ch. 5 |
| 66h, F2h and F3h do not change a 3DNow! instruction; LOCK is exception 6 | 3DN |
| PREFETCH is 0Fh 0Dh with a memory operand. Every value of the reg field does the same; the register form is exception 6 | 3DN table 21 |

## Execution

| Unit | Operations | Clocks | One per clock for |
| --- | --- | --- | --- |
| MMX ALU, one in X and one in Y | Add, subtract, compare, logic, pack, unpack, moves, PAVGUSB | 1 | Each pipeline |
| MMX shifter | Shifts | 1 | Both together |
| Multiplier | PMULLW, PMULHW, PMADDWD, PMULHRW, PFMUL, PFRCPIT1, PFRSQIT1, PFRCPIT2 | 2, pipelined | Both together |
| 3DNow! ALU | PFADD, PFSUB, PFSUBR, PFACC, PFCMPxx, PFMIN, PFMAX, PI2FD, PF2ID, PFRCP, PFRSQRT | 2, pipelined | Both together |

Sources: DS2 table 1 and figure 6, OPT ch. 3 (figure 5, table 1), 3DN "Execution Resources"; PAVGUSB: A204.

| Rule | Source |
| --- | --- |
| Any multimedia operation can be issued to either pipeline | OPT ch. 3, 3DN |
| If two operations begin execution in the same clock and need the same shared unit, the younger one stays one clock longer in its first execution stage. This is never more than one clock | OPT table 5 (PMULLW MM6,MM7), 3DN; A205 |
| Operations that need a result of a two-clock operation start behind its second clock | OPT table 5 |
| OPT table 5 clock by clock | OPT table 5, C204 |

## 3DNow! arithmetic

Operands are two single-precision numbers. An exponent of 0 is zero, whatever the fraction; an exponent of FFh is not supported.
Results are never infinite, denormal or NaN, and no exception is raised.

| Instruction | Result | Source |
| --- | --- | --- |
| PFADD, PFSUB, PFSUBR, PFMUL | Rounded to nearest or even. At 2^128 or more the largest normal number with the sign of the result; below 2^-126 zero with that sign | 3DN ch. 1, tables 7, 13, 19, 20; A206 |
| Sum of two zeros | Sign: AND of the signs, the subtrahend's inverted. If exactly one operand is zero the other one is the result (negated if it is the subtrahend; C205) | 3DN tables 7, 19, 20 |
| Sum of equal numbers with different signs | Zero with the sign of source 1, PFSUBR source 2 | 3DN tables 7, 19, 20 |
| PFMUL with zero | Zero with the exclusive OR of the signs | 3DN table 13 |
| PFACC | Low: sum of the two halves of the destination; high: of the source. Source 1 is the low half | 3DN |
| PFCMPEQ, PFCMPGE, PFCMPGT | All ones or zero. +0 and -0 are equal | 3DN tables 8 to 10 |
| PFMAX, PFMIN | Source 1 if it is greater (less), else source 2. If zero is the result, it is +0 | 3DN tables 11, 12 |
| PI2FD | Truncated | 3DN |
| PF2ID | Truncated; 7FFFFFFFh from 2^31 on, 80000000h from -2^31 down | 3DN table 5 |
| PFRCP | Of the low half of the source, in both halves. Relative error at most 2^-14.9. Of zero: the largest normal number. Sign of the source; zero if below 2^-126 | 3DN table 14, HC |
| PFRSQRT | Of the absolute value of the low half, in both halves, with the source's sign. Error at most 2^-15.8. Of zero: the largest normal number | 3DN table 18, HC |
| PFRCPIT1 (b, x) | The product rounded to 32 bits, inverted, without the leading bits that are known to be equal: 24 bits. With zero as operand zero, sign as for PFMUL; else the sign is positive | HC, 3DN table 15 |
| PFRSQIT1 (b, x^2) | The same with half of 3 minus the product | HC, ITER, 3DN table 17 |
| PFRCPIT2 (r, x) | r is expanded to 32 bits, multiplied by x, a fixed bias is added, and the sum is rounded to 24 bits. Ranges and signs as for PFMUL | HC, 3DN table 16 |
| PFRCP, PFRCPIT1, PFRCPIT2 | More than 99% of all results are correctly rounded, the others one unit off | HC |
| PFRSQRT, PFMUL, PFRSQIT1, PFRCPIT2 | More than 87% correctly rounded, the others one unit off | HC |
| PMULHRW | (a * b + 8000h) >> 16 for four signed words | 3DN |
| PAVGUSB | (a + b + 1) >> 1 for eight unsigned bytes | 3DN |

PFRCP and PFRSQRT share a bipartite table (TAB): ten leading fraction bits select a base value, five of them and
the next five a difference, and the sum of both is the result. The contents of AMD's ROM are not published. `tools/tables.py`
computes them by TAB's method (figures 14 and 16: averaged differences from the last part of each interval, base values shifted by half
of the largest error). With five bits for each part and 17 fraction bits this gives 14.95 and 15.89 bits, which HC calls 14.9 and 15.8;
with 16 fraction bits PFRSQRT would only have 15.49 (A207).

The two iteration steps are defined only for operands that come from the right instructions (3DN). For others the result here is what the same data path gives.

## State and exceptions of the new instructions

| Rule | Source |
| --- | --- |
| Registers, tags, TOS and exceptions as for MMX: 6 if CR0.EM, else 7 if TS, else a waiting x87 exception first; 12, 13, 14, 17 for the 64-bit operand | 3DN table 4 |
| FEMMS marks all registers empty as EMMS does. The registers are undefined afterwards | 3DN; here they stay, A208 |
| PREFETCH raises no exception at all. An address that would fault, a TLB miss whose walk finds no page, and an uncacheable address make it a NOP. It changes no register and does not depend on EM or TS | 3DN, DS2 7.8; A209 |
| It fetches only the line of its operand, beginning with the addressed quadword, and only if the line is not there. The instruction does not wait for the line | 3DN, DS2 7.8 |
| PREFETCHW does the same on this processor: the line becomes exclusive or shared, not modified | 3DN |

## Memory control

| Rule | Source |
| --- | --- |
| After a data read miss that brought in a new sector, the other line of the sector is fetched too, if nothing more urgent waits, KEN# of the first was low, and no copy exists | DS2 7.8, table 13; A210 |
| Stepping F:8: only while EFER.DPE is 1, as after RESET. Stepping 7:0: always | DS2 table 13; A210 |
| PREFETCH does not fetch the other line | DS2 7.8 |

The rest of this section applies to Model 8/[F:8].

| Rule | Source |
| --- | --- |
| UWCCR (C0000085h): MTRR0 in bits 31:0, MTRR1 in 63:32. In each: base 31:17, mask 16:2, WC 1, UC 0. An address is in the range if the masked bits 31:17 are equal and UC or WC is set | DS2 8.2 |
| Reads in a UC or WC range come from the bus, CACHE# is high, no line is allocated, also not for a write. A line that is already in the cache is used as with PCD | DS2 table 35, 7.7, 8.2; A211 |
| Both ranges hit: UC counts | DS2 table 40 |
| Writes that miss in a WC range collect in the write merge buffer: one aligned quadword | DS2 ch. 8 |
| The buffer goes to the bus before a write to another quadword or another kind of memory, before a read of memory or I/O that is not a line fill, a locked sequence, an I/O or special cycle, a line fill of its own line, and when nothing has been written to it for 16 clocks of the core | A212 |
| A buffer that is not one contiguous run of bytes goes out as one cycle with the byte enables of the bytes written | A213 |
| GEWBED (EFER[3]) = 1: no order between cached and external writes, EWBE# is ignored, also by SMI#, STPCLK# and Halt | DS2 8.1, 4.21, 4.44, 4.45 |
| GEWBED = 0, SEWBED (EFER[2]) = 1: as in the K6, except that writes in the ranges do not hold back writes to the cache; EWBE# is sampled | DS2 8.1 |
| Both 0: a write to an exclusive or modified line waits until the merge buffer is empty, then until no write is on its way and EWBE# is low | DS2 8.1 |
| WHCR: writes below WAELIM * 4 Mbytes allocate a line. A0000h to FFFFFh never; 15 to 16 Mbytes only with WAE15M | DS2 7.7 |
| PFIR (C0000088h): writing it treats the 4-Kbyte page with the linear address in bits 31:12. F/I (bit 0) = 0: modified lines are written back, then all lines of the page in both caches are invalid; 1: invalid without write-back. If the page is not present PF (bit 8) is set and nothing is done, without an exception. PF reads 0 after success | DS2 7.10 |
| PSOR (C0000087h), read only: NOL2 (bit 8) 1, STEP (7:4), BF (2:0) as sampled at RESET | DS2 3.2, table 32; A214 |
| CR4.PGE (bit 7) = 1: a translation whose entry has G (bit 8) set survives a write to CR3. INVLPG and every write that changes CR4.PGE discard it | ID function 1, C203 |

## Identification and reset

| Item | Value | Source |
| --- | --- | --- |
| EDX after RESET, function 1 EAX | 058Xh | DS2 table 32, ID table 19 |
| Function 80000000h EAX | 80000005h | ID table 19 |
| Function 80000001h EAX | 068Xh | ID table 19 |
| Function 80000005h EBX, ECX, EDX | 02800140h, 20020220h, 20020220h | ID table 19 |
| Name, 7:0 | "AMD-K6(tm) 3D processor" | ID table 19, A215 |
| Name, F:8 | "AMD-K6(tm)-2 Processor" | ID table 19, A215 |
| EFER | 0; F:8: 2 | DS2 table 32 |
| UWCCR, PFIR, STAR, WHCR | 0 | DS2 table 32 |
| Test port ID | X0580003h, X is the stepping | DS2 table 49 |
| VCC2DET, VCC2H/L# | Low, never floated | DS2 4.51, 4.52 |
| INIT | Keeps all MSRs, caches, x87, MMX and 3DNow! state | DS2 6.4 |

## Contradictions and assumptions

| No. | Question | Decision |
| --- | --- | --- |
| C201 | ADC and SBB: DS2 and OPT agree on vector decode, DS (Model 6) prints short and long | Vector for Model 8. The K6 stays as it is (its C3). First group from the decoder, then one group of the ROM that ends the instruction |
| C202 | DS2 table 14 prints LODSB with `alu`, FINCSTP without an operation, FABS as D9h F1h, BOUND without mod r/m | A byte operation runs in X (DS2 2.6), so `alux`; FINCSTP one float operation; the architectural encodings |
| C203 | ID gives function 1 EDX bit 13 (global pages) to Model 8/[F:8]; the CR4 figure of DS2 does not show PGE | Built, because software finds it by CPUID |
| C204 | OPT table 5 decodes `MOVQ MM2, [EAX+EBX]` as a short instruction, but 0Fh with a SIB byte and no displacement has no predecode bits (OPT ch. 5) | The test gives it a displacement of 0. Then all ten instructions take the printed clocks |
| C205 | 3DN tables 19 and 20 give "source 2" for 0 minus source 2, without a minus sign | Arithmetic: minus source 2. With the printed sign 0 - 1 would be 1 |
| A201 | How MMX rename registers show. DS2 names 12, the scheduler can hold 24 results | No separate limit |
| A202 | Whether an MMX instruction may decode in the same clock as an x87 instruction before it. DS2 allows any non-x87 instruction there, but TOS and the tags are shared | It decodes one clock later at the earliest |
| A203 | Suffix bytes that are not listed | Exception 6, like any reserved opcode |
| A204 | Where PAVGUSB runs. HC and MPR2 give it one clock; DS2 does not list it for a unit | In the MMX ALU of each pipeline |
| A205 | Which of two operations waits for a shared unit | The younger one, as in OPT table 5 |
| A206 | Whether "less than 2^-126" is decided before or after rounding | After, with an unbounded exponent |
| A207 | Contents, size and rounding of the reciprocal table | As described above |
| A208 | Registers after FEMMS | Unchanged |
| A209 | Whether a PREFETCH with a TLB miss walks the tables | It does, and may set A, as other fetches ahead do (A23) |
| A210 | "Conditionally". DS (K6) names the code cache and the forward direction only; DS2 names neither. DPE exists only in F:8 | Either direction for data, after a miss that replaced a sector, lowest priority. Always in 7:0. A line that is still to be fetched counts as a cycle under way, so SMIACT#, HALT and stop grant wait for it. No prefetch starts while a locked read is under way, because its line has to stay out of the caches |
| A211 | A cached line inside a range that is made uncacheable later | Hits count, as with PCD (DS2 tables 33 to 35). Software flushes the caches first (BIOS) |
| A212 | When the merge buffer is written out. DS2 only says "conditionally" | As listed above, so that no program or device can see an old value for long |
| A213 | How a buffer with gaps goes to the bus | One cycle. Pentium bus byte enables may have gaps |
| A214 | A write to PSOR | Exception 13. NOL2 is 1: there is no L2 cache in the package |
| A215 | Which steppings have which name. ID lists both without saying | The older name for 7:0, the newer one for F:8 |
| A216 | The bias of PFRCPIT2 | 6 units of 2^-33 in the product of the significands. Of those tried it gives most correct results: 99.8% of all reciprocals and 87.2% of all reciprocal square roots, where HC says more than 99% and 87% |
| A217 | When PREFETCH asks for its line | When no older instruction can fault or turn out to be on a wrong path any more. The bus cycle itself does not hold it up |

## Not modelled

What the K6 leaves out, and the errata of REV (among them that stepping 0 has no working test port).
