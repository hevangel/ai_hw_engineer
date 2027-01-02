# AMD Athlon Model 1: specification

Scope: the processor chip, CPUID 61Xh, with its system bus and its port to the external L2 RAMs. The Slot A module
(RAMs, terminations, regulators) belongs to the testbench. No claim of equality with the silicon is made.

## 1. Sources

| Short | Document |
| --- | --- |
| DS | [AMD Athlon Processor Module Data Sheet, 21016M, June 2000](https://theretroweb.com/misc/documentation/athlon-cpu-datasheet-6581a0047345e568658835.pdf) (Models 1, 2, 4); [rev. G, December 1999](https://www.ele.uva.es/~jesman/BigSeti/ftp/Microprocesadores/Amd/AMD_Athlon_Data_Sheet.pdf) where marked DS-G |
| OPT | [AMD Athlon x86 Code Optimization Guide, 22007J, August 2001](https://kib.kiev.ua/x86docs/AMD/Optimization/); rev. D, August 1999, describes Model 1 alone |
| EXT | [AMD Extensions to the 3DNow! and MMX Instruction Sets, 22466D, March 2000](https://kib.kiev.ua/x86docs/AMD/AMD-3DNow/22466D.pdf) |
| ID | [AMD Processor Recognition, 20734M, August 1999](https://kib.kiev.ua/x86docs/AMD/AMD-CPUID-Spec/20734M.pdf), table 19: every CPUID value of Model 1 |
| NB | [AMD-751 System Controller Data Sheet, 21910E, March 2000](https://alphalinux.org/wiki/_media/wiki:hardware:chipsets:amd-751:amd-751_data_sheet.pdf): the other end of the bus |
| EV6 | [Alpha 21264/EV6 Hardware Reference Manual](https://www.zx.net.nz/mirror/download.majix.org/dec/21264ev6_hrm.pdf), ch. 4: the protocol AMD licensed |
| DIV | [Russinoff, proof of the K7's multiplication, division and square root, 28 January 1998](https://pages.mtu.edu/~struther/Courses/OLD/Other/Older/4610/CodeETC/k7-div-sqrt.pdf): register-transfer description by AMD's verifier |
| MPR | [*Microprocessor Report* 12-14, 26 October 1998](https://www.cecs.uci.edu/~papers/mpr/MPR/19981026/121401.pdf), from AMD's Forum talk |
| PAT | [US 5,872,951](https://patents.google.com/patent/US5872951A/en) and [US 5,968,163](https://patents.google.com/patent/US5968163A/en), AMD: start, end and functional bits; scanning and checking them. Patents show embodiments, not necessarily this chip |
| KOP | [Koppe and others, Reverse Engineering x86 Processor Microcode, 2017](https://arxiv.org/abs/1910.00948): K8 and K10, sections 4.1 and 4.2. The K7 is only mentioned |
| FOG | [Agner Fog, Instruction tables](https://www.agner.org/optimize/instruction_tables.pdf), chapter "AMD K7": measured on a K7; [Microarchitecture](https://www.agner.org/optimize/microarchitecture.pdf), ch. 20: K8 with remarks on the K7 |
| SP | [sandpile.org, AMD K7, 1999](https://datasheets.chipdb.org/AMD/Amd-NexGen/Athlon/sandpile.org/k7.htm) (secondary) |
| OBE | [Oberman, Floating Point Division and Square Root Algorithms and Implementation in the AMD-K7 Microprocessor, ARITH-14, 1999](http://www.acsel-lab.com/arithmetic/arith14/papers/ARITH14_Oberman.pdf), by the designer: multiplier pipeline, programs, rounding, latencies |
| SYS | [21086C](https://www.ardent-tool.com/CPU/docs/AMD/21086.pdf), SYSCALL and SYSRET, May 1998 |
| PRM | Intel 243191 and 243192, Intel Architecture Software Developer's Manual, volumes 2 and 3, 1999: protection, tasks, V86 mode. The rules drawn from it are those of the [K6](../../../amd_k6/amd_k6/spec/spec.md), which names the chapters |
| SEI | Intel's pages for [SYSENTER](https://www.felixcloutier.com/x86/sysenter) and [SYSEXIT](https://www.felixcloutier.com/x86/sysexit) (copies of the manual of 2023; only the 32-bit case is used) |

If they disagree, AMD's documents of 1999 to 2001 win over MPR and SP; EV6 is used where AMD publishes nothing.

Not found: 21656 (BIOS, Software and Debug Developers Guide: MSRs, SMM layout, L2 set-up), 22557 (revision guide),
and AMD's bus specification, which was under NDA. Section 11 lists what this leaves open.

## 2. Structure

```
 fetch 16 B -> scan -> align1 -> align2 -> early decode -> decode/rename -> ICU 24 x 3
   |             \-> vector path: entry point -> ROM -> decode -^            |        |
 I-cache 64K                                                       int. sched 3 x 6   FP: stack map, rename,
 BHT, BTAC, return stack                                            IEU+AGU x 3       sched 12 x 3, 88 regs
                                                                         |            FADD, FMUL, FSTORE
 system bus <-- BIU <-- L2 port, tags on die <-- D-cache 64K <-- LS1 (12), LS2 (32) <-+
```

A **MacroOp** is a fixed-length operation with at most one integer or floating-point part and one memory part;
load-operate-store is one MacroOp (OPT p. 225). Three travel together as a **line**, and a position in the line fixes
the integer pipe. This is the main difference from the K6, whose RISC86 operations separate load, operation and store.

| Unit | Property | Source |
| --- | --- | --- |
| Fetch | 16 bytes per clock; next line is prefetched | OPT p. 208, 209 |
| Decode | Direct path: up to 3 instructions per clock into 3 MacroOps, any length to 15 bytes, no position rule. Vector path: from ROM, 3 MacroOps per clock; dispatches without direct-path company | OPT p. 209, 217 to 219, 229; MPR p. 1 |
| Predecode | 3 bits per instruction byte, made at the line fill | MPR p. 2 |
| Branches | 2048 two-bit counters, 2048 targets, 12 return addresses; one lost clock when taken, at least 10 when mispredicted | OPT p. 208 |
| ICU | 24 lines of 3 MacroOps, retires 3 per clock in order | OPT p. 210 |
| Integer registers | 24-entry future file and architectural file, 9 read and 8 write ports | SP |
| Integer scheduler | 3 queues of 6 | OPT p. 211 (MPR says 5; it is older) |
| Integer units | 3 IEU and 3 AGU, out of order, 6 operations per clock; multiplier on pipe 0, occupying the results of pipes 0 and 1 | OPT p. 211, 212 |
| Load/store | LS1: 12, in program order to the cache, 2 per clock. LS2: 32, misses and stores until retirement | OPT p. 214, 227 |
| Floating point | Stack map, rename to 88 registers of 90 bits, scheduler of 12 lines of 3, one operation per clock for each of FADD, FMUL, FSTORE | OPT p. 212, 222, 223; SP |
| Pipeline | Integer: 10 stages, load-use 3 clocks. Floating point: 15 | OPT app. B; MPR fig. 2 |

### 2.1 Pipeline stages (OPT p. 217 to 223)

| Clock | Integer | Floating point |
| --- | --- | --- |
| 1 to 6 | FETCH, SCAN, ALIGN1/MECTL, ALIGN2/MEROM, EDEC/MEDEC, IDEC | same |
| 7 | SCHED | STKREN: stack register to virtual register |
| 8 | EXEC | REGREN: virtual to physical register |
| 9 | ADDGEN | SCHEDW: write scheduler |
| 10 | DCACC | SCHED |
| 11 | RESP | FREG: read registers |
| 12 to 15 | | FEXE1 to FEXE4 |

The two worked examples in OPT tables 7 and 8 give the clock of every stage for sixteen instructions. They are
the timing reference of the integer core and have to be reproduced exactly.

### 2.2 Latencies

OPT appendix F gives decode path, floating-point pipe and latency for every instruction. It is the contract for the
decoder and for unit timing; about 200 integer forms are vector path. Examples:

| Instruction | Path | Clocks |
| --- | --- | --- |
| ADD reg,reg; ADD reg,mem; ADD mem,reg | Direct | 1; 4; 4 |
| LEA 32-bit; 16-bit | Direct; vector | 2; 3 |
| IMUL reg32,reg32 | Vector | 4 |
| DIV 16-bit; 32-bit | Vector | 24; 40 |
| FADD, FMUL | Direct | 4 |
| FDIV single; double; extended | Direct | 16; 20; 24 |
| FSQRT single; double; extended | Direct | 19; 27; 35 |
| MMX operation; multiply | Direct | 2; 3 |
| 3DNow! add, multiply | Direct | 4 |

### 2.3 Multiply, divide, square root (DIV)

DIV gives the hardware as programs. The multiplier takes factors of M bits (76 in the design; the proof needs only 75) with 18-bit exponents and rounds to 24,
53, 64 or 68 bits, or to M. Division and square root run on it with Goldschmidt's algorithm: a first
reciprocal of 16 bits from two added tables of 1024 entries, then one, two or three passes for single, double or
extended; a last multiplication back gives the sign of the remainder, which decides the rounding. The tables are not
printed, but lemma 4.2 bounds their error (|1 - xb| < 3·2^-16 for division), so new tables can be generated and checked
against the same bound. This is a different method from the K6's divider and is built as described. OBE has the clocks and the pipeline (section 13).

## 3. Memory

| Structure | Property | Source |
| --- | --- | --- |
| I-cache | 64 KB, 2-way, 64-byte lines, LRU; states S and I | OPT p. 207; SP |
| D-cache | 64 KB, 2-way, 64-byte lines, LRU, 8 banks of 8 bytes, write-allocate, MOESI, parity; two accesses per clock: 2 loads of 64 bits, or a load and a store of 64 bits, or 2 stores of 32 bits | OPT p. 210, 227 |
| L2 | Tags on the die for 512 KB, 2-way; data in external RAMs at 1/2, 2/5, 1/3 or 2/3 of the core clock; inclusive | OPT p. 215; SP; MPR 23 Aug 1999 |
| I-TLB | L1: 16 entries for 4 KB and 8 for 2/4 MB, both fully associative. L2: 256, 4-way, 4 KB only | ID |
| D-TLB | L1: 24 entries for 4 KB, fully associative, and 8 for 2/4 MB, 4-way. L2: 256, 4-way, 4 KB only | ID (OPT calls all 32 fully associative) |
| Buffers | 2 instruction misses, 6 data misses, 8 victims, 8 probes, 4 writes of 64 bytes | SP; OPT p. 81, 216 |

**Forwarding.** A load takes data from a waiting store only if both start at the same address, the load is not wider,
both are aligned, and the data did not come from AH, BH, CH or DH; a dword load from the low half of an aligned
quadword store is covered by this. Any other overlap waits until the store has retired and written the cache
(OPT p. 86 to 90).

**Memory types.** UC, WC, WT, WP, WB come from 11 fixed and 8 variable MTRRs, combined with the PAT by OPT tables 15 and
16. MTRRcap reads 508h. All memory is UC after reset. Overlap: UC wins, WT wins over WB (OPT app. E). Details in 9.6.

**Write combining.** One 64-byte buffer is open at a time. OPT table 9 lists twelve events that close it; table 10
turns its content into WrQWs, WrLWs or WrBytes. WT data combine only within a quadword in ascending order, with a
timeout of 16 clocks. Both tables are test cases as they stand. Details in 9.7.

**Paging.** 4 KB, 4 MB and, with PAE, 2 MB pages; global pages. No PSE-36 (ID).

## 4. Instructions

Everything of the K6-2 plus:

| Group | Content | Source |
| --- | --- | --- |
| P6 | CMOVcc, FCMOVcc, FCOMI, FCOMIP, FUCOMI, FUCOMIP, RDPMC, SYSENTER, SYSEXIT, PAE, MTRR, PAT, MCA | ID tables; OPT app. F |
| 3DNow! extensions | PF2IW, PFNACC, PFPNACC, PI2FW, PSWAPD | EXT |
| MMX extensions | MASKMOVQ, MOVNTQ, PAVGB, PAVGW, PEXTRW, PINSRW, PMAXSW, PMAXUB, PMINSW, PMINUB, PMOVMSKB, PMULHUW, PSADBW, PSHUFW | EXT |
| Cache | PREFETCHNTA, T0, T1, T2, SFENCE | EXT |

Not present: FXSAVE, FXRSTOR and SSE (bits 24 and 25 are 0). They raise invalid opcode. OPT table 25 ("3DNow!
Professional") is for later models.

### 4.1 CPUID (ID table 19)

| EAX in | EAX | EBX | ECX | EDX |
| --- | --- | --- | --- | --- |
| 0 | 0000_0001 | 6874_7541 | 444D_4163 | 6974_6E65 |
| 1 | 0000_061X | - | - | 0081_F9FF |
| 8000_0000 | 8000_0006 | - | - | - |
| 8000_0001 | 0000_071X | - | - | C0C1_F9FF |
| 8000_0002 | 2D44_4D41 | 7428_374B | 5020_296D | 6563_6F72 |
| 8000_0003 | 726F_7373 | 0 | 0 | 0 |
| 8000_0004 | 0 | 0 | 0 | 0 |
| 8000_0005 | 0408_FF08 | FF18_FF10 | 4002_0140 | 4002_0140 |
| 8000_0006 | 0000_0000 | 4100_4100 | 0200_2140 for 512 KB | - |

Bit 9 of both feature words is 1 once the local APIC is enabled.
ID prints the L2 word as `****_*140`; the value here follows from its field format, 512 KB and 2-way.

### 4.2 Model-specific registers with a published definition

| Address | Register | Source |
| --- | --- | --- |
| 0FEh, 200h to 20Fh, 250h, 258h, 259h, 268h to 26Fh, 2FFh | MTRRs | OPT table 18 |
| 277h | PAT | OPT fig. 15 |
| C001_0000h to C001_0003h; C001_0004h to C001_0007h | PerfEvtSel; PerfCtr | OPT app. D |
| 10h; C000_0080h, C000_0081h | TSC; EFER, STAR as on the K6 | ID note 3 |
| 174h to 176h | SYSENTER | A8 |
| 179h to 17Bh, 400h to 40Fh | Machine check | 8.17, A7, A111 |
| C001_0010h, C001_001Ah | SYSCFG, TOP_MEM | A40 |

Undefined types written to the PAT, and reserved bits written to the MTRRs, raise #GP (OPT p. 251, 257).

## 5. System bus

Three channels with clocks that travel with the data, two transfers per 100-MHz clock (DS ch. 2):
SADDOUT[14:2]# for requests, SADDIN[14:2]# for probes and data commands, SDATA[63:0]# with ECC in SCHECK[7:0]#. A
request does not hold any channel until its answer.

### 5.1 Processor to system

Four transfers of 13 bits (EV6 table 4-10, without the two optional pins):

| Transfer | 14 | 13:9 | 8:2 |
| --- | --- | --- | --- |
| 1 | M1 | Command | PA[34:28] |
| 2 | PA[27:22] and PA[12:6] over 14:2 | | |
| 3 | M2 | Mask[7:0] over 13:6, CH in 5 | ID[2:0] in 4:2 |
| 4 | RV | PA[21:13] and PA[5:3] over 13:2 | |

| Command | Code | Command | Code |
| --- | --- | --- | --- |
| NOP | 00000 | RdLWs | 01001 |
| ProbeResponse | 00001 | RdQWs | 01010 |
| NZNOP | 00010 | WrBytes | 01100 |
| WrVictimBlk | 00100 | WrLWs | 01101 |
| CleanVictimBlk | 00101 | WrQWs | 01110 |
| RdBytes | 01000 | RdBlk | 10000 |
| RdBlkMod | 10001 | RdBlkI | 10010 |
| CleanToDirty | 11100 | SharedToDirty | 11101 |

All pins are active low, so a quiet bus carries ones, which is NOP. NOP is sent only until the first command; afterwards an idle bus carries NZNOP
(EV6 p. 4-20). A packet starts at every fourth transfer. RV is 1 for each packet that is valid.

**ProbeResponse** (EV6 tables 4-17, 4-18), in the order of the probes:

| Transfer | 14 | 13:9 | 8:7 | 6 | 5 | 4:2 |
| --- | --- | --- | --- | --- | --- | --- |
| 1 | 0 | 00001 | Status: 00 clean, 01 shared, 10 dirty, 11 shared/dirty | DM: data will move | VS: WrVictimBlk was sent | VDB |
| 2 | 0 | 0 | 0 | 0 | MS: hits a request for the right to write | MAF |
| 3, 4 | 0 | not used | | | | |

A probe that finds nothing is answered by **M1** in the next packet that is not a ProbeResponse, a NZNOP if there is no other. An answer tells what has been sent before it (VS, MS), so no command
overtakes an answer that waits. M2 and CH belong to a mode that is not used (A56).

**Which command for what**

| Need | Command |
| --- | --- |
| Line to read; WT and WP line | RdBlk |
| Line to write | RdBlkMod |
| Right to write a line in S or O | SharedToDirty. A line in E becomes M without a command, so CleanToDirty is never sent |
| Code | RdBlkI |
| Uncached read from memory | RdBlk; the line is not kept (A54) |
| Uncached read from a device | RdBytes, RdLWs, RdQWs |
| Changed line that leaves | WrVictimBlk. Clean lines leave silently |
| Store that is not WB | WrBytes, WrLWs, WrQWs |

ID is the number of the miss buffer (MAF), the victim buffer (VDB), or, of the writes, one of four write buffers.

### 5.2 System to processor

EV6 tables 4-19 to 4-24. **Probe**, four transfers; **data command**, two transfers, like the last two of a probe:

| Transfer | 14 | 13:9 | 8:2 |
| --- | --- | --- | --- |
| Probe 1 | 1 | Probe[4:0] | PA[34:28] |
| Probe 2 | PA[27:22] and PA[12:6] over 14:2 | | |
| Probe 3, data 1 | 0 | SysDc[4:0] | RVB in 8, RPB in 7, A in 6, ID[3:0] in 5:2 |
| Probe 4, data 2 | C | PA[21:13] and PA[5:3] over 13:2; nothing in a data command | |

| Probe[4:3] | Data wanted | Probe[2:0] | Next state |
| --- | --- | --- | --- |
| 00 | None | 000 | As it is |
| 01 | If hit | 001; 010; 100; 101 | Clean; clean/shared; dirty/shared; invalid |
| 10 | If dirty | 011 | Clean and dirty/shared become clean/shared, dirty becomes invalid |
| 11 | Always; here as 01 (A56) | 110 | Clean becomes clean/shared, dirty becomes dirty/shared |

| SysDc | Meaning | SysDc | Meaning |
| --- | --- | --- | --- |
| 00000 | NOP | 010xx | WriteData |
| 00001 | ReadDataError | 100xx | ReadData: state E |
| 00100; 00101 | ChangeToDirtySuccess; Fail | 101xx | ReadDataDirty: M |
| 00110 | MBDone, not used | 110xx | ReadDataShared: S |
| 00111 | ReleaseBuffer | 111xx | ReadDataShared/Dirty: O |

- RVB frees the victim or write buffer named by ID, RPB frees it for the probe; ID[3] = 1 names a write buffer. The system may read a buffer once for both, or twice.
- A returns one request credit.
- A line that arrives with ReadDataShared is allocated S, one with ReadDataDirty M (OPT table 12). A line asked for with RdBlkMod that comes S or O makes the
  store ask for the right to write afterwards. E is as good as M.
- SharedToDirty is answered by Success, by Fail, or by a whole line. After Fail the store starts again (EV6 p. 4-5).

### 5.3 Data

- **Start** (NB p. 148, 149): read data come 2 SYSCLK after the data command, data out 11 SYSCLK after it. Each block takes eight transfers. The system keeps them apart.
- **Order** (EV6 p. 4-30): xx is the first octaword. Quadword number n is (2 xx) XOR n. RdBytes and RdLWs get the four quadwords of half a line, each twice in a row,
  pair number n being xx XOR n, where xx stands for PA[4:3] (EV6 tables 4-29 to 4-31).
- **Gaps** (DS table 2, EV6 p. 4-34): SDATAINVAL# holds back octawords, SDATAOUTVAL# quadwords. Both are sampled with SADDINCLK#, from the data command on, and act as much later as the data.
- **SFILLVAL#** is sampled at the first and at the second quadword. If neither has it, the eight quadwords pass and the request waits for another answer.
- **Check bits.** SCHECK is valid for WrVictimBlk, for data of probes and for lines from memory. One wrong bit is corrected, two are reported. The code is that of EV6 table 8-2 (A53).
- **ReadDataError** gives ones (A55).

### 5.4 Flow and order

- **Credits**: at most four commands without A (NB p. 148). ProbeResponse and NZNOP need none.
- **Eight** requests, eight victim buffers, four write buffers. One victim buffer is kept for probes (EV6 p. 4-40).
- A victim buffer has two valid bits: for the victim and for a probe. A probe of a line whose buffer still holds data for an earlier probe waits, and all behind it (EV6 p. 4-8).
- A probe looks in the victim buffers, too. If WrVictimBlk has been sent, VS says so and the system resolves the race (EV6 table 4-33). If not, the buffer behaves like a cache line,
  and the victim is dropped if the probe leaves it clean or invalid (A52).
- No request is sent for a line in a victim buffer (EV6 table 4-34).
- A request for the right to write is not taken back if a probe makes the line E before it is sent. The answer changes nothing then.
- An answer precedes a probe if its second quadword comes no later than the last transfer of the probe; the probe then waits for the line. In all other cases the probe goes first, and the
  system sends an answer that depends on it only after the response (EV6 table 4-34).
- Masked writes are sent in order. An uncached read, and every WB store behind a write that is not WC, waits until the system has fetched the data (A58).

### 5.5 Addresses (NB table 5)

PA[34] separates the two views of memory. With PA[34] = 0:

| PA[33:0] | Meaning |
| --- | --- |
| block command, any | DRAM |
| 0_0000_0000 to 0_FFFF_FFFF, masked | Memory-mapped devices |
| 1_F800_0000 to 1_FBFF_FFFF | RdBytes: interrupt acknowledge. WrLWs to 1_F800_0000: special cycle |
| 1_FC00_0000 to 1_FDFF_FFFF | I/O ports |
| 1_FE00_0000 to 1_FEFF_FFFF | PCI configuration; the processor itself turns ports CF8h and CFCh into these |

The bus carries PA[34:3], and PA[34] is the view. So 34 of the 36 address bits of the processor reach the system: up to 16 GB (A62).

With PA[34] = 1, masked writes go to DRAM. Masked reads of DRAM do not exist, therefore A54. NB p. 50 gives another base for configuration, 1F-E000-0000h; the table is
used because it agrees with the special cycles in DS table 4.

| Special cycle | Data |
| --- | --- |
| Shutdown; Halt | 0000_0000; 0000_0001 |
| WBINVD; INVD; flush acknowledge | 0001_0002; 0002_0002; 0003_0002 |
| Connect; Stop Grant | 0004_0002; 0012_0002 |

### 5.6 Start and disconnection

CONNECT and CLKFWDRST are sampled, and PROCRDY changes, at the rising edge of SYSCLK (DS table 7).

**Start** (NB table 7, figure 8)

1. With RESET# the system holds CONNECT and CLKFWDRST, the processor PROCRDY. The system leaves its reset first and drops CONNECT.
2. After RESET# the processor drops PROCRDY.
3. The system drops CLKFWDRST for one or more SYSCLK and raises it again.
4. The start bit (CONNECT high), then 27 bits of start values, one per SYSCLK, then CONNECT stays high (A2).
5. The processor raises PROCRDY; the system drops CLKFWDRST; three SYSCLK later both start their clocks.
6. The first command that is not NOP marks bit time 0 for the receiver, in each direction.

**Disconnection** (DS p. 14 to 19). The state machines of DS figures 6 and 7 are used as printed; the numbers are theirs.

| State | Leaves it |
| --- | --- |
| Connect | 1: CONNECT falls, after a Halt or Stop Grant special cycle |
| Disconnect Pending | 2: a wake-up event: Connect special cycle, the disconnection is cancelled. 3: all is answered and all credits are back: PROCRDY falls, the core clock slows down |
| Disconnect | 4: wake-up, or CONNECT rises: PROCRDY rises, full clock |
| Connect Pending 1 | 5: CLKFWDRST falls |
| Connect Pending 2 | 6: three SYSCLK later the clocks run. Connect special cycle if there was a wake-up (A59) |

The system drops CONNECT at least 8 SYSCLK after its last command, and sends no data command for 4 SYSCLK after CLKFWDRST has fallen.

**Clocks.** The core runs at a multiple of SYSCLK in steps of one half (DS p. 1: 500 to 700 MHz, so 5 to 7; the model takes 5 to 10.5). A transfer takes half a SYSCLK. Each group of pins has a clock whose both edges carry data: 13 pins of
SADDOUT# or SADDIN#, and 16 data with 2 check bits each. The clock stops while CLKFWDRST is high. The processor's edges come together with the data ("skew-aligned", DS table 2);
the edges that arrive lie inside the data (300 ps before and after, DS table 7). How they cross into the core clock is ours (A50).

### 5.7 Other pins

RESET#, INIT# (starts at FFFF_FFF0h, caches and floating-point state kept), INTR, NMI, SMI#, STPCLK#, A20M#, IGNNE#, FERR,
PWROK, FID[3:0], VID[3:0], VCC2SEL, COREFB (DS table 2). Model 1 has no APIC pins. Pads are open drain; voltage,
termination and analogue pins are not modelled.

## 6. Local APIC

ID says that the processor contains one, enabled by the BIOS; DS says that its pins are not available on Model 1. What remains is
the timer, self-interrupts and the counter overflow interrupt. It comes last in the plan.

## 7. Decoding

### 7.1 Predecode bits

Each instruction byte has three bits (MPR p. 2), made eight bytes per clock while the line is filled. PAT names them:

| Bit | Meaning here | PAT |
| --- | --- | --- |
| Start | First byte of an instruction | Same |
| End | Last byte | Same |
| Functional | Last byte: 1 for the vector path. Other bytes: 1 for a prefix | Same for direct-path instructions. For the others PAT has the complement: 0 for a prefix, 1 for the rest |

The complement would need the path of an instruction before its mod r/m byte is known, which can lie in the next line (A12).
The opcode is the first byte whose functional bit does not mark a prefix. The end byte of each branch also gets
a kind (conditional, jump, call, return, indirect) for the branch predictor of step 10.

The bits can be wrong: the line may have been predecoded from another entry point, with another CS.D, or before the line in
front of it changed. PAT checks them while scanning. Here ALIGN2 works out length, prefixes and path again from the bytes and compares.
A difference sends **redo** with the EIP of the instruction: fetch again from there, predecode anew, without a prediction for
it. So no predecode bits, whatever they are, can produce a wrong MacroOp. "More than 15 bytes" is believed only if the bytes say so, too. The same answer is given to a prediction that ends in the middle of an instruction or on one that is no branch.

### 7.2 Stages (OPT p. 209, 218, 219)

| Clock | Stage | Work |
| --- | --- | --- |
| 1 | FETCH | A window of 16 bytes with its predecode bits, the first and last valid byte, and a predicted target |
| 2 | SCAN | Splits windows into quadwords; two per clock, at most three instructions end in each. A quadword with more ends is sent again with the rest |
| 3 | ALIGN1 | Three buffers of one quadword; up to three complete instructions leave. MECTL makes the entry point of a vector-path instruction |
| 4 | ALIGN2 | Prefixes, opcode, mod r/m, SIB, length, check of the predecode bits |
| 5 | EDEC | MacroOps |

- An instruction that crosses quadwords, windows or lines costs nothing by itself.
- A line may hold more than one branch that is predicted taken. It carries one target, that of the last such branch. The
  target of an earlier one is the EIP of the next place.
- A vector-path instruction leaves ALIGN1 alone (OPT p. 49, 229). Direct-path instructions in front of it leave first.
- Consequence: three instructions per clock for every mix of lengths up to 16 bytes per three instructions.
- A fetch fault travels as a mark in the place of the first missing byte, in the window of the bytes before it. It counts
  only if the instruction in fact needs that byte.

### 7.3 Path

OPT tables 19 to 24 decide. Forms not in the tables: assumption A13. Rules that are easy to miss:

| Instruction | Path |
| --- | --- |
| LEA | Direct with a 32-bit, vector with a 16-bit destination |
| BT | Vector only with a memory operand and a register as bit number |
| RCL, RCR in memory | Vector unless by 1 |
| PUSH | Direct for registers and constants, vector for FFh /6 and segment registers. Every POP is vector |
| CALL, RET, XCHG, all string instructions, LOOP, JCXZ | Vector |
| MOVD | Direct from and to memory, vector with integer registers |
| FCMOV, FCOMI, FUCOMI, FXAM, all with integer operands except FILD and FIST | Vector |

The tables contain misprints. They are corrected by name in `tb/read_tables.py`, and only there:

| Printed | Used | Reason |
| --- | --- | --- |
| JMP far mem32: EFh /5 | FFh /5 | EFh is OUT, also in this table |
| CALL mem16:16/32: mod 11 | Memory | A far call has no register form |
| LMSW: 0Fh 01h /4 | /6 | /4 is SMSW, printed in the same table |
| MOV with control and debug registers: mod 11 | mod is ignored (A118) | Later manuals |
| XADD: mod r/m 100 and 101 | any register | It has a register operand |
| FSTP mem80: D9h /7 | DBh /7 | D9h /7 is FSTCW |
| FDIVR, FSUBR with registers: D8h /6, /4; DCh /7, /5 | D8h /7, /5; DCh /6, /4 | Printed twice for two instructions |
| FSTP mem32, mem64: FADD/FMUL | FSTORE | FST has FSTORE, OPT p. 213 gives stores to that pipe, and p. 227 counts FSTP as "1 store MacroOP" |

### 7.4 MacroOp

One integer or floating-point operation and one memory operation; `mop_t` in `src/k7_pkg.sv`.

| Field | Rule |
| --- | --- |
| Operands A, B; result D | A is the left operand. If the result is 8 or 16 bits, A also holds the old register, whose other bits stay. B may be a constant |
| Memory | Address from segment, base, index, scale, displacement. Load, store, both, LEA, prefetch. The loaded value replaces A or B |
| PUSH | A store whose address unit also writes ESP; address size from SS.B |
| Flags | A mask of flags read and one of flags written. A count of 0 known at decode writes none; a count in CL reads what it writes |
| Floating point | Registers relative to the top of stack before the instruction; a push has the new ST(0) as its result. Pops 0, 1, 2. MMX registers directly |
| Pipes | FADD, FMUL, FSTORE as in the tables, one bit each |
| Exception | Undefined opcode, unit not available, more than 15 bytes, fetch fault. The MacroOp does nothing and traps when it retires |

## 8. Integer core

The part between the decoders and the load/store unit: `k7_int` with its units.

### 8.1 One MacroOp, up to three operations

| Operation | Where | Who has it |
| --- | --- | --- |
| Address | AGU of the pipe | Everything with a memory operand, and LEA |
| Arithmetic | IEU of the pipe | Everything else, except the two rows below, NOP and prefetches. PUSH, too: its IEU makes the new ESP (FOG: "ALU, AGU") |
| Store data | One path per pipe | MOV to memory and PUSH (A22). An instruction that computes what it stores gives it from its IEU |

A 32-bit MOV from memory has no arithmetic: the loaded value is the result (3 clocks). With 8 and 16 bits the other bits
of the register must be merged, which the execution unit does (OPT p. 55), so it takes 4. FOG measured exactly this; the
tables of OPT print 3 for these forms, too. The measurement is used.

A MacroOp needs at most three registers; that gives the nine read ports of SP. Results have eight ways back, SP's eight
write ports: three IEUs, three LEAs, two loads.

### 8.2 Clocks

| Letter in OPT p. 228 | Stage | Work |
| --- | --- | --- |
| D | 6 IDEC | A whole line at once gets a line of the ICU, its places in the three queues and in LS1. The future file is read |
| I | 7 SCHED | Each queue picks one arithmetic and one address operation. Operands may come from results of this same clock |
| E, & | 8 EXEC | IEU; AGU |
| S | 8 or later | LS1 sends up to two accesses per clock, in program order, in the same clock as & if nothing older waits |
| A, $ | 9, 10 | D-cache. Loaded data are on the result bus in $, so a dependent operation is in I in this clock |
| | 11 RESP | Hit, miss, or fault becomes known |

- **Latency** is the distance of the I of an operation to the first possible I of its user: IEU 1; load 3; LEA 2; load with
  arithmetic 4; RCL and RCR by a constant or CL 5; multiplication 4, with 16 and 8 bits 3.
- **Segment base** other than 0: the address comes one clock later (FOG).
- **A line leaves D** only as a whole (A27): the ICU has a free line, each queue it needs an entry, LS1 enough entries.
- **A queue** has six entries, issues out of order, oldest first (A25). The clock of `INC EBX` in OPT table 7 needs this.
- **Miss.** Users of a load start before RESP. If it reports a miss, what started in $ is void and starts again when the data
  come (A24).
- **Multiplier** at pipe 0, pipelined. A multiplication is two MacroOps (FOG): place 0 holds the operation and gets the low half
  if there are two results; place 1 receives the high half, or the only result of IMUL (A20). Each result takes the bus of
  its pipe; nothing else may start there so that it would end in this clock (OPT p. 212, "result bus bubbles").

OPT tables 7 and 8 are reproduced, except for one contradiction in table 8. `SUB EAX,[EDX+20]` is shown computing its address in
clock 3, in which `DEC EDX` is still computing EDX. Both revisions of OPT print it so. Each other number of the
table is right if instruction 1 changes some other register. The bench tests both: with another register the table as
printed; with EDX instruction 3 and its user, instruction 4, one clock later, and all others as printed.

### 8.3 Registers

- The **future file** has the newest value of each register or the tag of the MacroOp that will make it, the **architectural
  file** the values of retired instructions. 24 registers each: 8 and 16 for microcode (SP, MPR 23 Aug 1999).
- A result enters the future file only if the register still waits for this very MacroOp.
- **Flags** are renamed in groups: S, Z, A and P together; O; C (PAT, where D is a fourth). Every MacroOp writes whole groups.
- Partial registers are never renamed: the whole old register is an operand (OPT p. 55).

### 8.4 ICU

24 lines of three. A line retires when all its MacroOps are complete, one line per clock, in order, and writes the
architectural file. Stores may write the cache after that.

- **Wrong branch.** Found in E. In the next clock fetch gets the right address, and everything younger is removed from the ICU, the
  queues, the units and the load/store unit. An older wrong branch found later does the same again. Dispatch waits until
  the branch has retired; then the architectural file is copied into the future file in one clock (MPR; A23).
- **Exception.** Noted in the ICU. When its line is the oldest and the places in front of it are complete, these retire, the exception
  is reported with the address of its instruction, and everything else is removed. The same copy follows.

### 8.5 Microcode

Every instruction of the vector path is a program of **words**. A word has three MacroOp templates and a sequence field, which
is what KOP describes for K8 and K10 ("triads of three 64-bit microinstructions and one 32-bit sequence word"). Nobody has
published the K7's own format, so fields, operations and addresses are ours (A63). `ucode/k7.uc` is the source, `ucode/uasm.py` the
assembler, `src/k7_urom.sv` its output.

| Clock | Stage (OPT p. 209) | Work |
| --- | --- | --- |
| 3 | MECTL | Entry point of the instruction |
| 4 | MEROM | The ROM of 1024 words is read |
| 5 | MEDEC | The templates get the instruction's registers, address, sizes and constants. From here on one word per clock |

- **Sequence field.** Go on at an address; choose by a mode that is known at decode; wait for a test or a counter that a MacroOp
  computes, then choose; repeat until the counter is used up; end. Microcode does not predict: a test costs the way to the IEU and back (A64).
- **Exits are ordinary branches.** What ends an instruction early (LOOP, JCXZ, the end of a repeated SCAS or CMPS) is a branch to another
  address than the one the fetch follows, found and corrected as in 8.4.
- **A line of microcode retires as a whole or not at all.** An exception in any of its places removes all three. Together with a rule for the source,
  "nothing visible changes before the last operation that can fault", each fault leaves registers, flags and memory as they
  were. Exceptions to that rule: 8.8 and A67.
- **ENTER** writes ESP and EBP with the size of the stack, the frame pointer on the stack with the size of the operand (Intel's pseudocode, which AMD does not contradict).
- **Registers.** 8 to 21 are temporary. 22 holds EFLAGS without the arithmetic flags; 23 holds 1, or -1 while DF is set. So these are renamed like
  EAX, and CLD or STI need not wait for anything. The selectors lie with the other parts of the segment registers (8.6; A65).
- **Subroutines.** The sequencer keeps three return addresses. A word can also set the operand size for the rest of the instruction (gates and
  task state segments have their own), stop the processor (HLT), or name the EIP that belongs to an exception from now on (8.11).
- **Restart after a store into code (9.5)** happens at the end of the instruction, not behind the line with the store.

### 8.6 Special registers and segments

Selectors, segment bases, limits and attributes, LDTR, TR, the level, CR0, CR2 to CR4, debug registers, GDTR and IDTR are not renamed. A MacroOp reads one in the
IEU; one per line is written when its line retires. Behind such a write the next line leaves D only when the ICU is empty.

- **Limit.** The AGU compares the last byte of each access with the limit of its segment. Beyond it nothing goes to the load/store unit; the
  MacroOp gets #SS for the stack segment and #GP for the others, error code 0. An access that runs over FFFF_FFFFh is
  beyond every limit (A66). LEA is not checked, and a prefetch never faults (A76).
- **Operands of two parts** (far pointers, bounds, CMPXCHG8B, the six bytes of LGDT and its kind) are two accesses. The second address is the first
  one plus the size and does not wrap at 64K with 16-bit addresses: behind the limit it is #GP or #SS.
- **Waiting instructions.** MOV to CR and DR, CLTS, LMSW, LGDT, LIDT, INVLPG and IRET wait until everything older has retired and
  all its stores have left the load/store unit and the write buffers.
- **Fixed bits.** DR6 reads FFFF_0FF0h with bits 0 to 3, 13, 14 and 15; DR7 reads 400h with bits 11, 12, 14 and 15 always 0. What they do: 8.15.
- **CS limit.** The IEU compares the target of each branch that is taken: the branch itself gets #GP, and nothing has changed.
  The fetch does not deliver bytes behind the limit. An instruction that needs one gets #GP.
- **Real mode.** Loading a segment register sets the selector and the base (16 times the selector). Limit and attributes stay as they are, but CS
  becomes a writable data segment; only the limit counts (A78). After
  reset the limits are FFFFh and the base of CS is FFFF_0000h.

### 8.7 Exceptions

| Source | Vector |
| --- | --- |
| Division by 0, quotient too large | 0 |
| INT3, INTO (behind the instruction), BOUND | 3, 4, 5 |
| Undefined opcode, unit not available | 6, 7 |
| #SS, #GP, more than 15 bytes, CS limit | 12, 13, 13, 13 |
| Page fault | 14, after the confirmation of 9.4 |

When an instruction traps, decoders and fetch stop, and the sequencer starts at one fixed address. In real mode it reads offset and segment from
IDT base + 4 times the vector, pushes FLAGS, CS and IP in one line, clears IF, TF and AC and jumps. INT n ends in the same
words. A vector behind the IDT limit is #GP. A second fault while the first is delivered follows the usual table: two of the
contributory class (0, 10 to 13), or anything of these or a page fault on top of a page fault, give vector 8; one more while 8 is delivered is a shutdown: the
sequencer stops (8.14).

### 8.8 Strings and I/O

- A repeated string instruction takes its count into a counter of the sequencer. Each element is a unit: count, index registers, memory and
  flags belong together, so an exception finds the state between two elements, as the architecture demands. For the flags of
  SCAS and CMPS: A68.
- Words per element and what OPT table 1 has for long repetitions: LODS 1 (2 clocks), STOS 1 (1 clock), SCAS 2 (5/2), CMPS 2 (10/3), MOVS 4/3 (4/3) if DF is 0
  and source and destination are apart, else 2. Measured from the first-level cache: LODS 1, STOS 1, SCAS 2, CMPS 2 and MOVS 1.5 clocks, because its
  groups of three loads and three stores share two cache ports. Ours are not slowed down to the printed numbers (A69).
- **MOVS** in groups of three: three loads in one line, three stores in the next, then the registers, with one more line. A fault anywhere in
  a group starts the instruction again element by element, and the fault comes at the right one. The destination must not begin 1 to 11 bytes behind the source; with
  16-bit addresses this distance is taken modulo 64K, because the index registers wrap.
- **I/O.** IN and OUT are uncached masked accesses to 1_FC00_0000h + port (5.5), strictly in order. No segment, no
  translation. INS first reads its destination with an access that
  needs the right to write, so that no value is taken from a port and then lost to a limit or a page fault.

### 8.9 Division

`k7_idiv` at pipe 0: one quotient bit per clock, one division at a time. Quotient and remainder leave on the buses of pipes 0 and 1 like the
halves of a product. With the line that writes the registers DIV takes 17, 24 and 40 clocks for 8, 16 and 32 bits, IDIV two more, as in OPT
table 19. #DE comes from the unit.

### 8.10 Protected mode

- **Level.** CPL is a register of its own. EFLAGS.VM and AC count from the architectural file; what changes them is followed by a line that waits.
- **Access check.** Besides the limit the AGU looks at the attributes of the segment: presence (0 after a null selector, A79), read
  and write rights, expand-down segments (valid above the limit, up to FFFFh or FFFF_FFFFh by bit B). A violation is #SS for the
  stack segment and #GP for the others, code 0. With CR0.AM, EFLAGS.AC and CPL 3 an operand that is not aligned to its size
  is #AC, code 0 (A80).
- **Two segments without a register.** 6 is the whole linear space, without a limit; 7 holds the stack of an inner level while a frame is
  written to it. Both are accessed with the rights of the supervisor at any CPL, by microcode only: descriptors, task state segments, inner stacks.
- **Descriptors.** Microcode reads them after a check against the limit of the GDT or LDT, checks them, sets the accessed bit if it is 0, and
  loads base, limit and attributes with one write. The checks and their order are Intel's (PRM, instruction pages): null, table limit, type, level, presence;
  for a transfer then the limit of the new code segment. All of them come before the first visible change.
- **Error codes.** Exceptions that name a selector take it from a temporary register, which an earlier line of the instruction has written. #PF brings the code of 9.4. Bit
  EXT is set if the exception came while another one was delivered (A83).
- **Privileged instructions.** Outside level 0, and in V86 mode, HLT, CLTS, LMSW, MOV with control and debug registers, LGDT, LIDT, LLDT, LTR, INVLPG,
  INVD, WBINVD, RDMSR, WRMSR and SYSEXIT are #GP(0); the decoder decides it. SYSRET looks at EFER first (8.13). In real and V86 mode SLDT, STR, LLDT, LTR, VERR, VERW, LAR,
  LSL and ARPL are invalid opcodes.
- **Transfers.** JMP, CALL, RETF, IRET, INT and exceptions between levels follow PRM: JMP and CALL to conforming or equal code and through call gates, which copy
  up to 31 parameters to the stack of the inner level; RETF and IRET to the same or an outer level, where data segments that the
  new level may not use become null. Frames and parameters are read and written in the order of pushes, the highest address first, so CR2 names that one if two pages are missing.
- **CLI, STI, POPF, IRET, IN and OUT** obey IOPL; the ports also the permission map of a 32-bit task state segment, of which always two bytes are read.
- **LAR, LSL, VERR, VERW** clear ZF for selectors that are null, beyond their table, of a type without that property or not visible.
- **Control registers.** In every mode #GP(0) for PG without PE, NW without CD and reserved bits of CR4. Reserved bits of CR0 are ignored (A74).
- **PAE.** While paging with PAE is on or goes on, a write of CR0, CR3 or CR4 loads the four PDPTEs, physically and in one go;
  a present one with reserved bits is #GP(0) and nothing changes (A95).

### 8.11 Tasks

A switch comes from JMP or CALL to a task state segment or task gate, an exception or INT n through a task gate, or IRET with NT.

1. In the old task: rights, a descriptor in the GDT (else #GP with the selector, after IRET #TS), type (available; for IRET busy), presence and limit of the new segment (67h; 16 bits 2Bh). Then everything that will be read or written in both
   segments and the GDT is touched with the rights that it will need. A fault up to here changes nothing.
2. EIP, EFLAGS, general and segment registers go to the old segment. JMP and IRET clear its busy bit; CALL and events leave it and write the link into the
   new segment. All but IRET set the new one's busy bit.
3. Registers, EFLAGS, TR, the selector of the LDT and CR3 are loaded, CR0.TS is set. From here on an exception belongs to the new task: the sequencer
   takes over the new EIP, and nothing starts the instruction again. So each line waits until the one before has retired and has at most one load, which
   no probe can then send back (9.10).
4. LDT, CS, SS, ES, DS, FS and GS are checked: #TS with the selector, #NP or #SS if not present. Then EIP against the limit, and the error code of an event goes to the new stack, with the rights of the new level (A99).

For the T bit of a task and the local breakpoints of DR7 see 8.15. Assumptions: A87 to A91.

### 8.12 V86 mode, VME and PVI

- Entered by IRETD at level 0 or a task switch to a 32-bit segment, with VM in the image. CPL is 3, segments as in real mode with limit FFFFh.
- Exceptions and INT n leave it only to nonconforming code of level 0, else #GP with the selector. GS, FS, DS and ES are pushed first and become null.
- CLI, STI, PUSHF, POPF, INT n and IRET need IOPL 3, else #GP(0). IN and OUT look only at the permission map.
- **VME**, IOPL below 3: CLI, STI and the 16-bit forms of PUSHF, POPF and IRET use VIF in place of IF; the 32-bit forms are #GP(0). TF in the image, or enabling interrupts while VIP is
  set, is #GP(0). INT n takes the 8086 way if its bit in the redirection map is 0 (A93, A94).
- **PVI**, level 3, IOPL below 3: CLI and STI change VIF; STI with VIP is #GP(0).

### 8.13 SYSCALL and SYSENTER

| Instruction | Rule | Source |
| --- | --- | --- |
| EFER (C000_0080h), STAR (C000_0081h) | EFER.SCE is bit 0, the other bits are 0. Writing 1 to one of them is #GP | SYS |
| SYSCALL | #UD if SCE is 0. ECX gets the next EIP, EIP gets STAR[31:0]; IF and VM are cleared; CPL is 0. CS gets STAR[47:32], SS that plus 8, both flat with 4 GB and 32 bits. No checks, in any mode | SYS |
| SYSRET | #UD if SCE is 0, #GP(0) if CPL is not 0. EIP gets ECX, IF is set, CPL is 3. CS gets STAR[63:48] with a flat code segment, SS that plus 8 with RPL 3; the rest of SS stays | SYS, A96 |
| MSRs 174h, 175h, 176h | CS, ESP and EIP of SYSENTER | SEI, A8 |
| SYSENTER | #GP(0) in real mode, or if bits 15:2 of 174h are 0. VM and IF are cleared, CPL is 0. CS gets 174h with RPL 0, SS that plus 8, both flat; ESP and EIP from the MSRs | SEI |
| SYSEXIT | #GP(0) in real mode, if CPL is not 0, or if bits 15:2 of 174h are 0. CS gets 174h plus 16, SS that plus 24, with RPL 3, both flat for level 3; ESP gets ECX, EIP gets EDX | SEI |

### 8.14 Events between instructions

Pins: INTR and STPCLK# count by level, NMI, SMI# and INIT# by their edge (DS figure 3 and table 2; GUIDE table 8), A20M# by level. All are
asynchronous and go through two flip-flops. `k7_event.sv` remembers the edges and decides.

An event is taken where an instruction, or an element of a string, is complete (GUIDE table 8, note 4). The unit then does this:

1. Nothing new is dispatched behind the last line of an instruction.
2. When the ICU is empty and all stores have left the processor, the event becomes a trap with the address of the next instruction. An
   access to a port is therefore never repeated.
3. The sequencer starts at the entry point of that event: 2047 exceptions and NMI, 2046 INTR, 2045 SMI#, 2044 INIT#, 2043 Stop Grant, 2042
   shutdown, 2041 Halt again.

An instruction that the processor itself sends back to its beginning (order of loads, one element or line at a time, or a page fault that is confirmed with new tables) is completed or raises its exception before the next event
other than a machine check. Otherwise SMI# that comes often could stop a long instruction for ever.

Order if several wait (GUIDE table 8): traps of the last instruction, machine check, SMI#, INIT#, NMI, INTR, STPCLK#, a change of A20M#, and at
last the execution breakpoint of the next instruction.

- **MOV SS and POP SS** hold all events back until the next instruction is complete, **STI** that sets IF holds INTR and SMI# back (PRM; A100).
- **NMI** is masked from its entry until an IRET is complete. In SMM it is masked until an IRET there; RSM brings the earlier state back.
- **INTR** is acknowledged with one RdBytes of byte 0 at 1_F800_0000h, which returns the vector (NB table 5).
- **Special cycles** are WrLWs to the same address with mask 1 (NB table 6):

  | Data | Cycle |
  | --- | --- |
  | 0000_0000 | Shutdown |
  | 0000_0001 | Halt |
  | 0001_0002, 0002_0002 | WBINVD, INVD |
  | 0004_0002 | Connect (5.6) |
  | 0012_0002 | Stop Grant |

  There is no FLUSH# pin and so no Flush Acknowledge.
- **HLT** sends Halt and waits for INIT#, INTR with IF = 1, NMI or SMI# (DS 4.1). **STPCLK#** sends Stop Grant when all older cycles are done; the
  processor goes on when the pin is high again and serves then what was remembered. In Halt it does the same and returns to Halt (DS figure 3; A101).
- **Shutdown** sends its cycle and is left by NMI, INIT#, SMI# and RESET# (A102).
- **INIT#** gives the integer registers, control, segment and debug registers their reset values and starts at FFFF_FFF0h. Caches, CD and NW, all
  model-specific registers, the time stamp, x87 and MMX registers and SMBASE stay (DS table 2; A103). In SMM it waits for RSM.
- **A20M#** low clears bit 20 of all physical addresses of the processor, not of probes, and has no effect in SMM. A change empties the TLBs.

A page fault while an event is delivered is real at once, as after a task switch (8.11): an acknowledged interrupt cannot be found a second time.

### 8.15 Debugging

While TF, or a breakpoint in DR7, is on, one instruction is in flight at a time (**step mode**), and strings go element by element. Rules of PRM chapter
11 (volume 3, chapter 15 of 243192); what they leave open is A104 to A107.

- **Breakpoints.** Execution: before the instruction, if RF does not hide it. Data and I/O (with CR4.DE): after the instruction. Bits B0 to B3 of DR6 also
  show matches that are not enabled. Any enabled match or BS makes exception 1; DR6 is never cleared by the processor.
- **Single step.** TF at the start of an instruction decides.
- **RF** counts for the instruction behind the IRET or RSM that loaded it, until that one is complete.
- **DR7.GD**: access to a debug register is exception 1 with BD; the exception clears GD. **DR4 and DR5** are DR6 and DR7, or exception 6 with CR4.DE.
- **Tasks.** The T bit makes exception 1 with BT before the first instruction; a switch clears L0 to L3 and LE.

### 8.16 System management mode

SMI# enters it, RSM leaves it; RSM elsewhere is exception 6. Entry turns paging off, writes the state map below SMBASE + FFFFh (A6), and starts at
SMBASE + 8000h with the environment of the K6: flat segments of 4 GB with 16-bit operands, CR0 without PE, EM, TS and PG, CR4 = 0, DR7 = 400h, EFLAGS = 2. The
chip has no SMIACT#; how memory of SMM is hidden is a matter of its MSRs (21656) and of the Northbridge, which are not known (A108).

- **I/O instructions.** SMI# that is known when a port instruction ends finds its address, port, kind and the registers before it in the map. With FFh in the
  restart slot, RSM repeats it (A112).
- **Halt.** An entry from Halt says so in its slot; RSM goes back to Halt unless the slot was cleared.
- **RSM with a bad map** is a shutdown: reserved bits of CR4, PG without PE, NW without CD, SMBASE that is not a multiple of 32 KB (GUIDE),
  and with PAE page directory pointers that have reserved bits. Nothing else is checked. EIP beyond the limit of CS is #GP of the program, when it is fetched there.
- **The map** has the revision 0003_0002h. Limits are in pages if the descriptor has them so (A113). CPL after RSM is that of SS (A114). A trap of debugging that waits at the
  entry comes after RSM.

### 8.17 CPUID, model-specific registers, counters and machine check

CPUID gives table 4.1, zeros for functions that are not there (A109). It serializes, and RDMSR and WRMSR are for level 0. An unknown address, a reserved bit
or a type that does not exist is exception 13.

- **Time stamp** (10h): counts core clocks, also in Halt and Stop Grant. CR4.TSD keeps RDTSC for level 0.
- **Counters** (OPT rev. D appendix F): four, with the fields of figure 11. 48 bits; a write gives all of them: EDX has bits 63:32 of a number between -2^47 and 2^47
  (OPT: "64-bit sign extended"; A110). RDPMC at levels 1 to 3 needs CR4.PCE. Table 26
  lists the events; `k7_perf.sv` counts 20h, 21h, 40h to 47h, 64h, 73h (D-cache and L2), 74h, 76h, 79h, 7Ah, 80h to 87h, C0h to C6h, CDh to D3h, D5h, D6h, D8h, D9h and DCh to DFh (A115). Counters overflow without an interrupt until the local APIC is there.
- **Machine check** (A7): MCG_CAP 179h, MCG_STATUS 17Ah, MCG_CTL 17Bh, and control, status, address and miscellaneous registers of four banks from 400h on: DC, IC, BU, LS.
  The bus unit reports (A111): one wrong bit, corrected; two wrong bits in the L2 or from the system; ReadDataError. An error that is not corrected is exception 18 if
  its control bit, MCG_CTL and CR4.MCE are set; if MCE is 0, or MCIP is still 1, it is a shutdown. Only zeros may be written to a status register (243192 volume 3, chapter 13).

### 8.18 WBINVD and INVD

WBINVD removes each line of the D-cache and the L2, modified ones to memory, and empties the I-cache. INVD empties all three at once without writing. Both then send
their special cycle and fetch again. The bus unit sends a special cycle only when its victim buffers are empty, so memory has everything by then. Both are for level 0. Nothing else is in flight meanwhile, and an interrupt waits for the end.

## 9. Load/store unit, caches and translation

Sources beyond section 3: LSP is [US 6473832](https://patents.google.com/patent/US6473832B1/en), AMD's patent on a load/store unit with the
buffers LS1 and LS2 that OPT p. 227 names. It describes one embodiment, so rules that rest on it alone are assumptions.

### 9.1 Path of an access

| Clock | Stage | Work |
| --- | --- | --- |
| 8 | S | LS1 picks up to two in program order, in the clock of the address if nothing older waits. LS2 and the page walker compete for the two ports |
| 9 | A | Translation in the L1 TLB, the address goes to the D-cache |
| 10 | $ | Tags, one row of each of the eight banks, search in LS2, data on the result bus |
| 11 | RESP | Hit, miss, wait or fault becomes known |

- **LS1**: 12 entries, given out at dispatch in program order. An entry leaves for LS2 when it goes to the cache, whatever comes out (LSP).
- **LS2**: 32 entries in program order. An entry stays until it is complete and everything older in LS2 is, too (A29).
- **Both ports** take loads and stores. A bank reads or writes one row per clock: a second access to the same bank with other
  address bits 14:6 waits one clock (A30). Two stores write in one clock only with 32 bits at most (OPT p. 227).
- **Across 8 bytes**: two accesses in two clocks on one port. The value comes one clock later, as OPT p. 8 and FOG say. The
  parts may lie in two lines or pages. A misaligned access inside 8 bytes costs nothing by itself (FOG).
- **Second try.** What missed, waited or was not translated tries again from LS2 when its reason has gone, oldest first.
- **Order of ports**: second part of an access; line fills and removals, which need both ports; page walker; second tries;
  LS1; finished stores. Stores come before second tries if a load or the fetch waits for one, or if LS2 is three quarters full (MPR
  26 Oct 1998 gives the principle, not the limit; A31), or after a dispute (9.3).

### 9.2 Stores and forwarding

- A store goes to the cache early, for its tags and translation only. It is complete for the ICU when address, permission and data are there.
- **Permission to write** comes from the ICU per MacroOp: everything older is complete and has no exception (MPR: "no instruction preceding
  it in program order will take an exception"). The whole line need not be complete: a load of the same line may wait for this store.
- Stores write in program order. If one of them can not write yet, the two clocks behind it write nothing, so that no younger one goes first.
- A store whose permission comes in the clock in which the next place traps stays.
- A load compares itself with all older stores in LS2, by doubleword and physical address. If the page of a store is not known yet, its
  offset decides. The youngest store that touches one of the same doublewords counts:

| Youngest older store in the same doubleword | Load |
| --- | --- |
| Same start, load not wider, both aligned, not from AH, BH, CH, DH, data there | Takes the data, without delay |
| The same, but data not there yet | Tries again when they are |
| Any other | Tries again when this store has written the cache |

The comparison by doubleword follows OPT p. 87 to 90, which advises against any other load from the same doubleword (A32).
A prefetch waits for a store in the same 64 bytes (OPT p. 84).

### 9.3 D-cache

- **Index** is linear address bits 14:6, as the tags are read while the address is translated (MPR 26 Oct 1998: "in parallel"). Bits 14:12 are translated,
  so a line can lie in eight places. A miss therefore looks through all eight in a third copy of the tags, which
  probes use too, and first removes the line from another place (A33).
- **Who may move a line** from one of these places to another: only the *oldest access*, which is the oldest store that is permitted, or
  else the oldest incomplete MacroOp; and the page walker, if the oldest access does not need that line. The others give up and try again.
  Otherwise accesses across two lines, through different linear addresses, can take the lines from each other forever (A38). For
  the same reason the oldest access and the walker
  - find a miss buffer: the last free one is kept for them;
  - say where the line goes if they join a miss of somebody else;
  - are the only ones that get new lines when the oldest access has asked eight times: others may want lines of the same set of the L2,
    and with only two ways the lines of an access across two lines are otherwise replaced in turn, forever, before it has both;
  - do not lose a port twice: if they can not have one, nothing else begins in this clock. Second tries queue up, and after somebody
    has given up, permitted stores come before them.
    A permitted store that nothing waits for still goes last (9.1). This ends, as LS2 frees no place behind it: each younger
    access takes one, and at 24 places stores come first (A31).
  The search for these places serves the six misses in turn.
- **States** M, O, E, S, I. A store needs M or E and leaves M. From S or O it asks for the right to write, without data.
- **Six misses** of different lines at a time. Further accesses to the same line wait for the same miss. Hits go on meanwhile.
- **Fill** in one clock, together with reading the line that goes. LRU chooses, invalid first. A line in M or O goes to
  one of eight victim buffers and from there to memory. A read of this line waits until it is written.
- **Probes** take M to O and E to S, or anything to I. Data are given from M and O. A probe that misses while its line is on the way
  between cache, victim buffers and memory looks again.
- A fill never brings a line that the I-cache holds (9.5).

### 9.4 Translation

| | I | D |
| --- | --- | --- |
| L1, 4 KB | 16, fully associative | 24, fully associative |
| L1, 2 and 4 MB | 8, fully associative | 8, 4-way |
| L2, 4 KB only | 256, 4-way | 256, 4-way |

All LRU (SP). An L1 miss looks into L2, then the page walker reads the tables through the D-cache, one walk at a time.

- **Tables**: 32-bit entries with 4 KB, and 4 MB if CR4.PSE; 64-bit entries with 4 KB and 2 MB if CR4.PAE, from four PDPTEs in registers.
- **Rights**: user and write must be allowed at both levels. The accesses of 8.10 through segments 6 and 7 count as supervisor at any CPL. Supervisor writes ignore the write bit if CR0.WP is 0.
- **Accessed** is set by any walk that ends in a translation, even if the instruction is removed later. **Dirty** is set only when the store is the oldest
  incomplete MacroOp, and for a store across two pages only when both are translated, as the second may fault. Reading, checking and setting is one access to the cache (locked; OPT table 9).
- **Reserved bits** that are 1 give a page fault with bit 3 of the code: bits 21:13 of a 4 MB and 20:13 of a 2 MB entry, bits 63:36 of
  every 64-bit entry (A34).
- **Page fault**: CR2 and the error code of the oldest one are kept. No refusal comes from a TLB: the walker looks again first. The
  first time, the instruction is started again alone, when all older stores are in the cache; only if it
  faults again the fault counts. So a store to a page table entry that makes a page present needs nothing behind it (A35).
- **Flush**: all but global entries; all; the entries of one linear address, of any size. Two of them in one clock both count. A change
  of CR0.PG, CR4.PAE or CR4.PSE comes with a flush of all entries.
- With CR0.PG = 0 linear is physical; the walker makes the entry without reading (9.6).

### 9.5 I-cache and code that changes

- A window of 16 aligned bytes per clock, with predecode bits, from the byte on that was asked for.
- **A miss** asks for its line and for the next one of the same page, if it is not there (OPT p. 207 and 209); two misses at a time.
- **Predecoding** follows the line, eight bytes per clock, from the byte on that was asked for, or on from the line in front if that was the
  last one predecoded. A **redo** of the decoders repeats it in the cache, from the instruction on until the end of its line, and into
  the next one if the instruction goes on there.
- **Exclusion.** A line is never in both L1 caches (LSP; OPT p. 85: "unnecessary castout of code/data"). A miss of
  one cache removes the line from the other, with data if changed (A36). It waits until all accesses in LS2 to this line are complete.
- **Changed code.** Sixteen lines that were fetched last are remembered until their instructions have retired. A store that hits one of them is
  completed as a *sync*: it retires, everything younger is removed, and fetch starts again behind it. A line
  for which LS2 still has a store is not fetched. Together with the exclusion no instruction behind a store executes old
  bytes, whatever the linear address (LSP "SMC check"; A37).

### 9.6 Memory types

Every access has one of the types UC, CD, WC, WT, WP, WB. CD is "cache disabled": uncached, but the caches may have the line (OPT tables 15 and 16).

- **MTRRs** (OPT p. 246 to 259): 88 fixed ranges below 1 MB, if FE and E are set; else eight variable ones; else the default type. With E = 0 all
  is UC. Of several variable ranges UC wins, then WT over WB; all other mixtures are undefined, here UC (A41).
- **PAT**: index from bits PAT, PCD and PWT of the entry that maps the page. A PDE of a table has no PAT bit, as bit 7 is its size bit; PDPTE
  and CR3 neither. With CR4.PAE only PCD and PWT count (OPT p. 252). Tables lie in memory of the type that CR3, or the PDE, and the MTRRs give them.
- **Both together** by OPT table 15; what it does not list is CD. UC from a page and CD probe the caches, UC from an MTRR does not.
- **Memory or device.** RdMem and WrMem say where reads and writes go. OPT table 16 changes the type by them. Of its four groups the first and the last are printed alike;
  note 4 ("cached IO lines") shows that the last one is for devices (A41):

| Type before | Both memory | Reads from memory, writes to devices | Reads from devices, writes to memory | Both devices |
| --- | --- | --- | --- | --- |
| UC, CD, WC | same | same | same | same |
| WT | WT | CD | CD | WT |
| WP | WP | WP | CD | WP |
| WB | WB | CD | CD | WT |
| any, with CR0.CD = 1 | CD | CD | CD | CD |

- **Where they come from** (A40): bits 4 and 3 of the types of the fixed MTRRs, if SYSCFG allows it; else memory below A0000h and devices from there to 1 MB. Above that
  TOP_MEM divides them, if SYSCFG allows it; else all are devices.
- **The type is found when a TLB is loaded, and kept there** (OPT p. 250: the K7 "only caches the mapping for just that 4-Kbyte piece"). A page of 2 or 4 MB
  into which the border of a range falls gets an entry for 4 KB, any other one entry. With CR0.PG = 0 the TLBs hold entries, too, with linear = physical (A39).
  As the hardware does not know which pieces belong to a page, INVLPG removes all pieces of large pages.
- A write to an MTRR, to the PAT or to SYSCFG flushes the TLBs (A39). Reserved bits and undefined types give #GP (OPT p. 251, 257).

| Type | Load, code | Store |
| --- | --- | --- |
| WB | Through the caches | In the D-cache, state M |
| WT | Through the caches, state S only | Changes the line where it is, and goes to memory. No new line (OPT table 12) |
| WP | As WT | To memory only; a cached line keeps its old contents (OPT table 12) |
| WC | Only the bytes asked for; also speculatively | To memory, combined |
| UC, CD | Only the bytes asked for, when it is the oldest MacroOp and all older stores are in memory | To memory, each by itself |

- For WC and CD, and for MOVNTQ, a line that the caches have is first removed from all of them, to memory if changed (A42). Code that is not cacheable: always.
- An access with one part in WC and one in cacheable memory is done in program order as a whole.
- A UC or CD load is done once, unless its instruction faults after it: a split access whose other page is missing, or a read-modify-write.
  The instruction runs again then, and so does the load. Younger cacheable loads may be done before it; 9.10 keeps that invisible. Step 7 settles that an
  external interrupt does not come between the load and its end.
- Nobody tells the I-cache about stores to a line that is not cacheable. So the fetch reads such a line only when no store to it is left, and gives it up when the address of
  one becomes known (A48).
- **Table entries** that are not WB are read like that, too. Accessed and dirty bits are set by one read and one write that nothing comes between.
- **Code** that is not cacheable is fetched by lines. The line is used until the fetch leaves it, and read again the next time (A48).
- Prefetches of uncached memory do nothing. Loads take data from older stores in LS2 only in WB and WT memory; else they wait until these have left (A49).

### 9.7 Write buffers

Four of 64 bytes (SP), sent in order. Each store that is not WB enters one, eight bytes per clock. OPT p. 233 to 235 are the rules:

- **WC** stores combine in any order within one line. **WT** stores combine upwards without gaps within one quadword. **UC, CD and WP** do not combine.
- Only the last buffer is open. It is **closed** by a store that is not WB and does not fit (other line, other type, WT not next), by all 64 bytes valid (WC), by
  byte 7 of a quadword (WT), 16 clocks after the last WT store, by a UC or CD read, by a read of the same line that has to wait for it (WC, or a whole line), by a page walk that sets a bit,
  and by a signal from the core for I/O, locks, serializing and flushing instructions and SFENCE (steps 7 and 9).
- **Commands** for a closed buffer, by OPT table 10: one WrQWs if every quadword is full or empty; else one WrLWs for each half that is not empty, if every doubleword is
  full or empty; else for each quadword that is not empty one WrQWs, WrLWs (exactly one doubleword) or WrBytes.
- **Reads** choose the command in the same way: RdQWs for eight bytes, RdLWs for an aligned doubleword, else RdBytes with a mask (A44).
- **Order** (A43): a read of a line, or a WC read, waits for the buffers that hold part of its line. A UC or CD read waits until all are empty. A WB store waits until no
  buffer holds a UC, CD, WT or WP store, so other processors see these stores in program order; WC stores may be seen late (EXT, SFENCE).
- A WT store also changes the line in the L2, and removes it from the I-cache. If the line lies in another place of the D-cache (9.3), it leaves all caches first.
- MOVNTQ is a WC store in WB, WT and WC memory; in UC, CD and WP memory the type wins (A45).

### 9.8 L2

512 KB, two ways, 4096 sets by physical address bits 17:6, 64-byte lines, LRU. Tags and states on the die, data in RAMs outside (OPT p. 215, MPR p. 4).

- **Inclusive** (OPT p. 215): each line of the L1 caches also has a place in the L2, and leaves L1 if it loses that. So a probe that misses here is answered without
  L1. The L2 can be switched off (A4); then all requests pass by. A store to a line in S or O then does not ask for the right to write, as nothing keeps the line
  for the answer if a probe takes it from L1: L1 gives the line back and reads it to write it.
- **States** M, O, E, S, I are those that the system knows. The L1 may change a line in E or M without telling. If L1 has a line in M or O, the L2's data are old;
  otherwise both are equal. L1 gets S from S and O, else E, or M if it wants to write.
- **A miss** asks the system at once and hands the data to L1 as they come. Meanwhile the old line is removed: from L1, then from the RAMs if its newest
  data are there, to one buffer and from there to memory. Then the new line is written. Only one miss per set at a time (A46).
- **Port to the RAMs** (A5): one quadword with eight check bits per RAM clock, which is 1/2, 2/5, 1/3 or 2/3 of the core clock. Reads take two RAM clocks from address to data;
  one clock lies between a read and a write. Quadwords go in ascending order.
- **Check bits** correct one wrong bit of 72 and detect two (OPT rev. D, counter 74h: "single bit error" of the L2). The code is ours (A47); errors are reported for the machine check (8.17).
- **Probes** (5.2) find the state that the system knows: M or O if L1 or the L2 has changed data. If the next state is clean, changed data of L1 are also written to the RAMs, so that
  only a line in E, O or M can be newer in L1. When dirty becomes invalid but clean stays shared, L1 loses the line in both cases, and the L2 keeps it if it was clean.
- **Lines come in any state.** For WT and WP, L1 gets S instead of E, and O instead of M. Without the L2 nothing else knows the state of such a line, so a probe finds S or O.
- The kinds of traffic are those of OPT rev. D, counter 79h: tag reads and writes; reads for loads, stores and code; writes from the system and the D-cache.

### 9.9 Memory side

Five channels inside, between the L2 and the bus unit, each with one request at a time; answers in any order, eight bytes per clock each way:
read of a line (to read, to write, of code), right to write, read of up to eight bytes, write of parts of a line, write of a line; and probes from the other side.
Each says if it goes to memory or to devices; a line from devices is read with RdQWs. Open until later: APIC space, which is CD (11).

### 9.10 Order of loads

Other processors must not see that loads are done out of order. As in the K7 (LSP: "load hits remain in LS2 buffer 62 for snooping purposes ... may need to be discarded and reexecuted"):

- A load that is done stays in LS2 until it retires.
- When a line leaves the processor's caches, because of a probe, for another line, or for an uncached access, LS2 is searched for loads that are done and touch it. Such a load, if
  an older one is not done yet, is done again: it and everything behind it are removed when it would retire, and the fetch starts at its instruction (A57).
- The probe is answered only after that search. A probe that only shares changes nothing.
- The oldest load is never removed, so a program of direct-path instructions goes on. A microcoded instruction starts again as a whole. If it needs three lines of one set of
  the L2, e.g. a task switch with two task state segments and the GDT, it could lose one in each try. So after such a restart each of its lines waits until the one before has
  retired, until an instruction is complete (A98).

### 9.11 Locked instructions

The bus has no signal for LOCK#: commands are for lines, and who has a line in E or M is its only owner (EV6 chapter 4). So LOCK, and XCHG with memory also without it (PRM), is
a matter of the D-cache:

- The locked load waits until it is the oldest MacroOp, all stores are written and the write buffers are empty; it closes the open one (OPT table 9: "closes write combining before
  starting the lock").
- It needs all its lines in E or M, like a store, a page that may be written, and the dirty bit. So nothing but the store is missing when it is done.
- From then on until the store is written, **no line comes into the L1 caches or leaves them**; probes and misses wait. That takes some ten clocks, and the store needs nothing
  that could wait for a probe: its page, its line and its place in the order are there.
- A trap ends the lock, unless the store is already permitted.
- CMPXCHG8B has two loads. While one of them waits for a line or a translation there is no lock: else what it waits for could never come.
- Only WB memory is locked. With another type the accesses stay apart, as the bus does not offer more (A116). CMPXCHG8B has two loads and two stores of four bytes; the lock reaches
  from the second load to the second store, or from the first one if all are in one line (A117).

## 10. Assumptions

Each gets an `ASSUMPTION:` comment where it is built.

| No. | Assumption | Reason, and how it can be checked |
| --- | --- | --- |
| A1 | AMD's bus has the commands, codes and formats of EV6 in bank-interleave order | NB and DS use the same names, widths and 35 address bits; no public AMD text gives the bit positions |
| A2 | The start packet has 27 bits after a start bit; its value has no effect on the model | NB p. 149 shows SIP[27:1] without meanings |
| A3 | Two-bit counters are indexed by the branch address alone | MPR p. 2. OPT calls the table a "global history bimodal counter" but defines no history |
| A4 | L2 enable, size and speed are reset values of parameters, not MSRs | ID says the L2 must be configured first; the registers are in 21656 |
| A5 | L2 port signals and their clocks are ours: address, 72-bit data, controls, clock ratio (9.8) | The chip's pins to the RAMs are not in DS |
| A6 | SMM state map as on the K6, with identifier for MSR differences | 21656. Checked against an emulator's K7 or P6 map if one is found |
| A7 | Machine check: 4 banks, registers as on the P6 | [Linux `k7.c`](https://elixir.bootlin.com/linux/v2.6.21-rc1/source/arch/i386/kernel/cpu/mcheck/k7.c) calls them "Intel like" and reads the count from MCG_CAP; the count itself is not sourced |
| A8 | SYSENTER and its MSRs 174h to 176h as on the Pentium II | ID lists the feature only |
| A9 | Stepping number 2 | 22557 not available; parameter |
| A10 | Reciprocal tables for division are generated to the bound in DIV lemma 4.2 | The contents are not published; results do not depend on them |
| A11 | Transcendental functions: K6's method of evaluation, latency in the range of OPT table 22 | K7's algorithms are not published; last bits may differ from the silicon |
| A12 | Functional bit of the bytes before the last one marks prefixes on both paths | Section 7.1. Not visible to programs |
| A13 | Path of forms that OPT does not list: INS, OUTS, INT, INTO, IRET, HLT, RSM, moves of CR and DR are vector; FENI, FDISI and FSETPM are direct and do nothing | All need several operations |
| A14 | LOCK does not change the path | OPT is silent. A locked instruction remains one load, operation and store |
| A15 | F6h and F7h with extension 1 are TEST; C0h, C1h, D0h to D3h with extension 6 are SHL; 82h is 80h | As on the K6 |
| A16 | D6h, 0Fh 1Fh, and x87 encodings that OPT table 22 does not list raise invalid opcode | As on the K6. The silicon may run some as aliases. SALC (D6h) would be one |
| A17 | 0Fh 18h with extension 4 to 7 or a register does nothing; 0Fh 0Dh with extension 2 to 7 is PREFETCH and with a register invalid | EXT calls the first "reserved for future use" |
| A18 | 66h, F2h and F3h before MMX and 3DNow! instructions are ignored | The processor has neither SSE nor SSE2 |
| A19 | MOVNTQ, MASKMOVQ and the other MMX extensions obey CR0.EM and CR0.TS as MMX does | EXT describes them as MMX instructions |
| A20 | The only result of IMUL returns through pipe 1 | OPT table 7: in the clock of the product, pipe 0 runs `ADD ESI,EDX`. FOG counts two operations |
| A21 | ESP of a PUSH is ready after 1 clock | FOG: PUSH uses an ALU. Not measured alone |
| A22 | Store data of MOV and PUSH leave the queue on a path of their own; it is shared with the results of the IEU that are stored | FOG: a store needs no ALU |
| A23 | After a wrong branch dispatch waits for its retirement | Follows from the copy that MPR describes for exceptions. PAT describes other ways |
| A24 | After a miss only what started in $ is void | OPT p. 221 gives the clocks, not the method |
| A25 | A queue takes the oldest operation that is ready | OPT table 7 has one such case |
| A26 | Undefined flags: A is 0 after logic, shifts and multiplications; O after a shift by more than 1 follows the rule for 1; S, Z and P after a multiplication are those of the low half | No source. Tests ignore them |
| A27 | A line is dispatched whole or not at all | OPT calls the ICU "fixed-issue" with lines of three |
| A28 | The multiplier starts one operation per clock | OPT p. 211 calls it pipelined. FOG measured 2 to 2.5 clocks between independent multiplications; whether microcode is the reason must be seen in step 7 |
| A29 | LS2 is a ring; its places are free again in order | LSP keeps all accesses, hits too, for the order of loads. Limits only how much waits |
| A30 | Two accesses to one bank conflict unless bits 14:6 are equal | OPT for K8 (25112) states it so for the same organization |
| A31 | Stores get priority at 24 used entries of LS2, and when a line is kept out of the caches for one (9.7) | MPR: "occasionally store priority is boosted" |
| A32 | False dependences are found per doubleword | OPT p. 90 gives the advice, not the comparator |
| A33 | D- and I-cache are indexed by linear address, and one place at most holds a line | MPR: in parallel with translation. The third tag port is documented, its width is not |
| A34 | Reserved bits are checked as in AMD's later manuals | No K7 document lists them |
| A35 | A page fault is confirmed by a second run of the instruction | Method not published. Without it a fault could be reported for a page that an older store has just made present |
| A36 | The exclusion holds for loads as well as stores | OPT names thrashing for any sharing of a line; LSP proposes exclusion |
| A37 | Sixteen lines of code in flight | Number not published. More make the fetch wait |
| A38 | The oldest access has a right of way: only it, or the page walker, moves a line inside the D-cache, nothing keeps it from buffers and ports, and after eight misses only it gets new lines | Not published. Something must end the dispute of accesses through different linear addresses; without it programs stop forever |

| A39 | Memory types are kept in the TLB in all modes; a write to a type register flushes it | OPT p. 250 describes it for large pages. Without paging something must hold the type; a TLB entry costs nothing new |
| A40 | SYSCFG is C001_0010h with bits 18 (RdMem and WrMem of fixed ranges), 19 (they can be seen and written) and 20 (TOP_MEM); TOP_MEM is C001_001Ah | Published for later chips only ([coreboot](https://doxygen.coreboot.org/d2/d52/amd_2mtrr_8h_source.html)). OPT table 16 shows that the K7 has the function. 21656 would tell |
| A41 | The last group of OPT table 16 is for devices; undefined mixtures of MTRRs are UC; the PAT starts as 0007_0406_0007_0406h | Note 4 of the table; the safest type; the value that P6 and later AMD chips have |
| A42 | A CD or WC access removes the line from the caches | OPT table 15 only says that they must be probed. This keeps one valid copy |
| A43 | Stores other than WC are seen in program order | The x86 rule for processors. OPT is silent about the write buffers' part in it |
| A44 | Uncached reads ask only for the bytes of the load | Devices may react to reads. OPT table 10 is about writes |
| A45 | MOVNTQ in UC, CD and WP memory follows the memory type | EXT says only "no write allocate" |
| A46 | L2: one buffer for lines that leave, one miss per set, LRU among what L1 asks for; a line goes to L1 as a whole; requests take turns | Not published. Timing only: a hit is slower than the 11 clocks that MPR (2 August 1999) lists |
| A47 | Check bits of the L2 are a Hsiao code of our own | Neither the code nor the pins are published. Only the RAMs see it |
| A48 | Uncached code is read by whole lines | P6 behaves alike for prefetched code; OPT is silent. A device never holds code that reacts to reads |
| A49 | No forwarding in UC, CD, WC and WP memory | There the memory, not the store, decides what a load gets |
| A50 | A pin changes with the core clock that is next to its ideal time, so up to one core clock late. Arriving words go through a ring of eight per clock group and are counted from the first edge | EV6 p. 4-28 to 4-33 describes multiplexers with presets for one chip. Only the time inside the processor differs |
| A51 | Credits and data delays are parameters with the values that NB p. 148 gives as fixed | The start packet probably carries them, but its bits have no published meaning (A2) |
| A52 | A victim whose WrVictimBlk has not been sent is still part of the caches for a probe | EV6 says only that VS tells if it was sent |
| A53 | SCHECK is the code of EV6 table 8-2 | AMD publishes none. NB passes the bits between bus and DRAM without changing them |
| A54 | Uncached reads of memory are RdBlk, and the line is thrown away | NB: masked reads of DRAM are not supported. EV6 has FetchBlk for it; no AMD text names it |
| A55 | A line that comes with ReadDataError holds ones, enters the caches like a good one, and is reported for the machine check (8.17) | EV6 returns ones, does not keep the line and lets stores fail, which x86 stores cannot. AMD: "all bits equal to 1b" (NB p. 151) |
| A56 | "Read anyway" without a hit moves nothing; next state 111 is 000; CH = 0 and M2 = 0 always | EV6: a hint for tags outside the processor; reserved; modes that a system may leave off |
| A57 | A load is done again only if an older load was not done; the method is a restart from its instruction | LSP names discarding and executing again, not the method |
| A58 | The system does masked commands in the order in which they come, and a write counts as seen by all when its data have been fetched | Not stated. NB describes queues in order |
| A59 | After a reconnection for a probe there is no Connect special cycle | DS figure 7 prints it for each reconnection, but figure 6 would then never disconnect again, as table 3 (Probe state) demands |
| A60 | The system returns credits and fetches victims and written data without waiting for the answer to a probe | Not stated. Else full buffers could stop the probe that would free them |
| A61 | A line that is not kept (A54, code without L2) but arrives M or O goes back to memory with WrVictimBlk. One that answers SharedToDirty for a line that has gone is taken into the L2; without the L2 there is no SharedToDirty (9.8) | Follows from the states; no source describes the cases |
| A62 | PA[35:34] do not leave the processor. Software must not set TOP_MEM or MTRRs for memory above 16 GB; there the addresses repeat. No memory can be at 1_FC00_0000h to 1_FDFF_FFFFh, where the bus has the ports | EV6 has more address bits on this bus, but the packets of DS and NB have no place for them |
| A63 | Words of three MacroOps with a sequence field; everything else about the microcode is ours | [KOP](https://arxiv.org/abs/1910.00948) found this in K8 and K10 and did not look at K7, which was AMD's first with loadable microcode. OPT p. 219 speaks of "microcode lines", too |
| A64 | The sequencer waits for tests and does not guess | No source. OPT's 15 clocks before the first element of a string leave time for it |
| A65 | EFLAGS and the direction are renamed as microcode registers, the selectors are not | OPT gives CLD 1 clock and STD 2, so they do not wait for retirement. Which registers hold them is not known. SP has 16 registers for microcode, and an interrupt through a gate needs 14 temporary ones |
| A66 | An access over FFFF_FFFFh faults even in a segment of 4 GB | AMD leaves it open |
| A67 | ENTER with a nesting level can leave written words below the stack pointer when it faults. PUSHA can only with an odd SP whose frame wraps at 64K: its first line has both ends of the 16 or 32 bytes, but not the word that lies across the limit | The registers are unchanged, so the instruction can start again; memory below the pointer is free |
| A68 | A fault in a repeated SCAS or CMPS leaves the flags of the last complete element | Both orders exist in practice; the instruction does not read these flags when it goes on |
| A69 | Vector-path instructions can be faster than in OPT table 19, never by a rule that a program can see | The number of MacroOps AMD used is only printed for a few |
| A71 | PUSH of a segment register with 32 bits writes a doubleword with 0 above the selector | As the 386 manual says; later processors differ, Unicorn does this |
| A72 | CMPXCHG and CMPXCHG8B always write memory, the old value if the comparison fails | Documented for the locked bus cycle; also done without LOCK |
| A73 | Flags that the architecture leaves undefined: division leaves all as they were; BSF and BSR change only Z; SHLD and SHRD behave as SHL and SHR, but O of SHRD is the exclusive or of the two highest bits of the result, as for ROR. Decimal instructions: S, Z and P follow the result (AAA and AAS: AX as 16 bits) and O is 0; AAM clears C, A and O; AAD has the flags of its addition | Not stated |
| A74 | Writes of bits that CR0 does not have are ignored. Reserved bits of CR4, PG without PE, and NW without CD are #GP(0) in real mode, too | Intel says that CR0's reserved bits are ignored. AMD names the faults without an exception for real mode |
| A75 | SGDT and SIDT store all 32 bits of the base also with 16-bit operands | The manuals say the high byte is undefined or 0; the 386 and its successors store it |
| A76 | A prefetch whose address is behind the limit of its segment is carried out like any other | AMD says only that prefetches do not fault. No program can see it |
| A77 | If both operands of CMPS fault, the fault of the source is reported | The manuals name the source first but do not speak of the order of faults |
| A78 | In real mode the attributes of a segment do not count, only the limit. A load of CS sets them to writable data; the other registers keep theirs | As in the K6. Not stated how a segment loaded in protected mode behaves afterwards |
| A79 | A null selector leaves base and limit in the register and only makes it unusable | AMD's processors up to the first Zen do that ([Linux names it](https://github.com/torvalds/linux/blob/master/arch/x86/kernel/cpu/common.c), `X86_BUG_NULL_SEG`). A program sees it only after it has gone back to real mode |
| A80 | Alignment is checked before translation, so #AC comes before a page fault. An operand of two parts is checked part by part | The order inside one access is not published |
| A81 | RF in the saved flags is 1 for faults and 0 for INT n, INT3, INTO, INT1, JMP, CALL and IRET to a task | As in the K6, after PRM 17.3 |
| A82 | No room on an inner stack is #SS with code 0. Of a 32-bit task state segment bytes 4 + 8n to 11 + 8n must be inside for level n. SP = 0 on a 16-bit inner stack counts as 10000h | As in the K6 |
| A83 | EXT is 1 for every exception with a code during the delivery of another one, except #PF and #DF; INT n does not count as delivery | As in the K6 |
| A84 | INT1 (F1h), INT3 and INTO check the DPL of the gate as INT n does | PRM names INT3 and INTO; F1h is undocumented |
| A85 | RPL of CS behind a call gate to conforming code is the level that goes on | As in the K6 |
| A86 | Null selectors with an RPL in ES, DS, FS and GS become 0 on a return to an outer level | As in the K6 |
| A87 | A switch to a 16-bit task: upper halves of the general registers are FFFFh, those of EFLAGS 0, FS and GS null | As in the K6, from the 80386 |
| A88 | NT is 0 after JMP to a task, whatever its image says | PRM table 7-2 |
| A89 | A bad selector, a busy or a wrong segment behind a task gate is #GP with the selector | Later manuals of Intel and AMD |
| A90 | An old task state segment that is too small to save in is #TS with its selector, before anything changes | Not stated |
| A91 | A switch loads CR3 only with paging on and from a 32-bit segment | Not stated for paging off |
| A92 | POPFD leaves VIF and VIP; IRETD at level 0 and a task switch load them | As in the K6 |
| A93 | The redirection map needs a 32-bit task state segment with a limit of 67h or more; a byte beyond the limit is #GP(0). The table at address 0 is read as supervisor. The port map has the same condition | As in the K6 |
| A94 | INT n on the 8086 way clears TF, RF and IF (IOPL 3) or VIF; NT and AC stay | As in the K6 |
| A95 | PDPTEs are loaded by every write of CR0, CR3 or CR4 after which PG and PAE are 1, and by a task switch. Bits 1, 2, 5 to 8 and those above 35 are reserved | Intel names fewer cases for CR0 and CR4. Loading more often is only seen by a program that has changed the table and not said so |
| A96 | RPL of CS after SYSRET is 3 | SYS only names that of SS |
| A97 | LAR with 32 bits gives bits 8 to 15 and 20 to 23 of the descriptor, the others 0 | As in the K6 |
| A98 | Microcode that lost a load to the order of loads runs line by line the next time | Ours. Something must make sure that it ends (9.10) |
| A99 | The error code of an event that starts a task is pushed with the rights of the new task: at level 3 a page fault there has U = 1, and a supervisor page is one | Not stated. QEMU writes it as supervisor |
| A100 | STI when IF is set already, and MOV SS behind MOV SS | No shadow for the first. Each MOV SS has one, as in the K6. SMI# waits behind STI like INTR: an INTR that comes in SMM would else be served before the HLT of STI, HLT | PRM leaves the second open |
| A101 | Return to Halt from Stop Grant and RSM | With a new Halt cycle | DS figure 3 shows the arrows, not the cycles. The K6 does it after RSM |
| A102 | The address that an NMI saves when it ends a shutdown | The instruction whose exception could not be delivered. STPCLK# waits in shutdown | As in the K6 |
| A103 | INIT# and debug registers; an NMI that waits | Debug registers as after RESET; the NMI is forgotten | As in the K6 |
| A104 | TF and instructions that change it | POPF and IRET that set it make no trap, those that clear it do. INT n, INT1, INT3 and INTO clear it without a trap. A switch by JMP, CALL or IRET traps in the new task | As in the K6 |
| A105 | A trap behind MOV SS | Comes with that of the next instruction; an execution breakpoint there is lost. If that instruction is INT n, it comes at the first one of the handler; if it faults, the trap is lost | As in the K6 |
| A106 | Which accesses meet a data breakpoint | Those through ES to GS and the pushes of exceptions; not tables, task state segments, page tables. LEN = 10b is four bytes | As in the K6 |
| A107 | RF in the flags that exception 1 saves | 1 for GD, 0 for an execution breakpoint: the handler sets it. An event between two elements of a string saves the RF of that string | SDM volume 3, 15.3.1.1. For the events: otherwise a breakpoint on the string would come again |
| A108 | MSRs that move or hide the memory of SMM | Missing: reading or writing them is exception 13 | 21656 |
| A109 | CPUID functions that do not exist | Zeros | As in the K6 |
| A110 | RDPMC and RDMSR of a counter | Bits 63:48 are 0, also for a negative number | OPT describes 48 bits that are kept, and the sign for writing only |
| A111 | Where errors of the L2 and the bus are reported, and the codes | Bank 2 (BU). Status: VAL 63, OVER 62, UC 61, EN 60, ADDRV 58, PCC 57. Codes as on the P6: 010Ah for the L2, 0800h for the system. Control bits 0: L2, 1: system. No address is kept. 179h reads 104h, 17Ah has bits 2:0, 17Bh one bit per bank; the control registers of the other banks read 0 | 21656; names of the banks from OPT table 26 |
| A112 | When an SMI# that a port access causes has to come | So early that it is known when the instruction ends: with our flip-flops a few clocks before the answer of the port | DS has no such time. NB sends it from the access |
| A113 | Segment attributes in the map of SMM | G stays, and the limit counts pages then | The K6 has bytes and no G. AMD's map for the K7 is not published |
| A114 | CPL after RSM | The DPL of SS, 3 in V86 mode | As in the K6: the map has no field for it |
| A115 | What one event of a counter is, and bits of PerfEvtSel without a meaning | Each clock of a condition, each time something happens. A load that waits for its line and asks the D-cache again counts again. Wrongly predicted branches are those that redirect the fetch. Reserved bits are ignored and read 0. 65h, 75h, 88h, 89h, C8h to CAh, D4h, D7h and DAh count nothing yet | OPT has names only |
| A116 | LOCK with memory that is not WB | Load and store in order, past the caches, but another processor can come between them | EV6 has no locked commands. Semaphores belong into WB memory |
| A117 | LOCK CMPXCHG8B with an operand in two lines | The first four bytes are not locked while the line of the second comes | Ours. Operands of the other instructions may cross a line |
| A118 | mod other than 11 in MOV with control and debug registers | Ignored: a register operand without SIB byte and displacement | The PRM of 1999 says that mod is always 11; later manuals of Intel say that it is ignored, and the reference (Unicorn) does so |
| A119 | BSWAP with a 16-bit operand | The register's lower half gets its upper half with the bytes exchanged, as the 32-bit operation has it there | PRM: undefined |
| A120 | Each place of the ICU owns one of the 88 registers | AMD gives no scheme. SP has the number 88, MPR says that there are enough for the results of all 72. A list of free registers would give the same timing |
| A121 | Eight registers for microcode, which are renamed like the stack | 88 - 72 - 8 |
| A122 | Order of the three choices in the scheduler, oldest first | OPT: out of order, one per pipe and clock |
| A123 | A denormal single or double operand is normalized by FSTORE first, 4 clocks, and then its MacroOp starts again | Registers hold normalized numbers, as the 18-bit exponent suggests. No latency is published |
| A124 | The handler for masked underflow is a small sequencer in the unit, not microcode | OBE names a microcode handler. Results are the same; the time is ours |
| A125 | Precision code 01b is 64 bits | Reserved; as on the host and the K6 |
| A126 | Infinities, NaNs, zero divisors and roots of 0 take 11 clocks | OBE gives 11 for powers of two and dividends of 0 |
| A127 | Partial remainder: reduction by 32 + (D mod 32) places | The manuals permit 32 to 63, and software repeats until C2 is 0, so the final remainder is the same. The K6 does this, too |
| A128 | Six read ports, two for each pipe, and five write ports of the registers | Not published. FSTORE needs the second one only for microcode |
| A129 | RESET: control word 0040h, status word 0, all registers zero and not empty. INIT# changes nothing | As on the K6 (its data sheet, table 26); DS has no such table for the Athlon |

A11 and A26 are the only ones that can change a computed result.

## 11. Differences that make a new core necessary

| | K6-2 | Athlon |
| --- | --- | --- |
| Unit of work | RISC86: load, operation, store apart | MacroOp: all in one, in lines of three |
| Decode | 2 short, or 1 long, or ROM | 3 of any direct-path kind, or ROM |
| Window | One scheduler of 24 | Reorder buffer of 72, two schedulers of 18 and 36 |
| Registers | Renamed inside the scheduler | Future file with architectural file; separate 88-entry FP file |
| x87 | One unpipelined unit | Stack map in front of three pipelined units |
| Caches | 32 KB, sectored, 32-byte lines | 64 KB, 64-byte lines, MOESI, 8 banks, L2 tags |
| Bus | Pentium, one address at a time | Split transactions with tags, probes, ECC |

None of the K6's core files can therefore be used. Test programs and reference models are.

## 12. Open questions

1. Addresses and fields of the L2, SYSCFG, IORR and TOP_MEM registers (21656). Until then A40 holds, and IORRs are missing.
2. SCHECK's code: that of EV6 is used (A53). Confirmation would need a trace of a real bus.
3. Errata of steppings C1 and C2 (22557).

Finding 21656 would settle questions 1 and assumptions A4, A6 and A7.

## 13. Floating-point unit

The unit takes the floating-point MacroOps of a line when the line enters the ICU, and tells the ICU when each is complete. Nothing that a
program can see changes before the ICU retires it. Sources: OPT p. 212, 213, 222, 223 and table 22; OBE; DIV; SP. What they leave open is A120 to A129.

### 13.1 Stages

| Clock | Stage | Work |
| --- | --- | --- |
| 7 | STKREN | ST(i) becomes a register R0 to R7 of the stack; empty and full registers are found |
| 8 | REGREN | This register becomes one of the 88 |
| 9 | SCHEDW | The line enters the scheduler |
| 10 | SCHED | The oldest MacroOp whose operands are ready goes to each pipe. Loaded data are in $ |
| 11 | FREG | The registers are read, or a result or loaded data taken from their bus. Single and double numbers get the internal format |
| 12 to 15 | FEXE1 to FEXE4 | An operation of two clocks ends with FEXE2. The result is written, and the ICU informed, at the end of the last clock |

An operation that needs the result of one with a latency of L clocks starts L clocks after it.

### 13.2 Numbers

A register has 90 bits (SP): kind (3), sign, exponent (18, bias 131071) and significand (68, leading bit included). DIV and OBE give the widths 18 and 68.

| Kind | Meaning |
| --- | --- |
| Zero, infinity | |
| Number | Always normalized. Numbers below the range of the 80-bit format have a smaller exponent |
| Denormal | The same, but the operand was denormal in its own format. In the stack: a pseudo-denormal (80-bit exponent 0 with a leading 1) |
| NaN | |
| Unsupported | 80-bit number without leading 1: the 15-bit exponent and the significand as they are |
| Raw | 64 bits: loaded data, an MMX register. As an x87 number: negative, with exponent 7FFFh |

Each pipe makes normal single and double numbers internal within FREG. One that is denormal stops its MacroOp; FSTORE normalizes it first, in four clocks (A123).

### 13.3 Stack map and renaming

- The map has the top of stack, eight empty bits, and the numbers of the 88 registers for R0 to R7 and for eight registers of microcode.
- A MacroOp needs no search for a free register: each of the 72 places of the ICU owns one (A120). 72 and 16 are the 88. The MacroOp writes the
  register of its place. When it retires, the register becomes the one of the stack, and the place keeps the one that it replaces.
- A MacroOp with a memory operand gets the loaded data into the same register first.
- FXCH exchanges two numbers in the map. It goes through a pipe as an operation that does nothing, two clocks long (OPT table 22, note 2).
- The second copy of the map belongs to retired instructions. After a wrong branch or a trap the first one is taken from it.
- Whether a register is empty is known at STKREN. A stack fault is therefore found there, and the pipe makes its result.

### 13.4 Scheduler

Twelve lines of three. A line without floating-point MacroOps takes no space. A place is free when its operation has left and was not called back.
Each pipe takes the oldest MacroOp that may use it, is ready, and whose result meets a free clock of the result bus; FADD chooses before FMUL, and FMUL before
FSTORE (A122). A loaded operand is expected in the clock in which the D-cache is read. If the line was missing, the MacroOp waits again.

### 13.5 Pipes

| Pipe | Operations and clocks (OPT table 22) |
| --- | --- |
| FADD | FADD, FSUB 4; FCOM, FUCOM, FTST, FXAM, FCMOV 2 |
| FMUL | FMUL 4; FABS, FCHS 2; FDIV 16, 20, 24 by precision; FSQRT 19, 27, 35; FPREM, FPREM1 9 + e + n |
| FSTORE | FST 2, FSTP 4, FIST and FISTP 4, FILD 4, constants 4; the conversions of microcode, 4 |
| FADD or FMUL | FLD ST(i), FST ST(i) 2 |
| Any | FLD single and double 2; FXCH, FNOP, FFREE, FINCSTP, FDECSTP 2 |

e is the difference of the exponents of dividend and divisor, n = (s + 1)/2 for s shifts that normalize the result (OPT table 22, note 6).

- **FADD** has a far path (exponents that differ by more than one, or the same signs: a shift to the right first, at most one place to the left after) and a close path
  (the difference first, then a shift to the left).
- **FMUL** (OBE section 3): factors of 76 bits. FEXE1 makes the threefold of one and recodes the other into 26 digits; FEXE2 adds the 26 products in a tree of 4-2
  compressors, and a rounding constant to the sum, once for a product below two and once above; FEXE3 has three carry-propagating adders; FEXE4 selects.

### 13.6 Division and square root

The programs of OBE figures 1 and 2, as DIV has them. The first estimate takes three clocks (OBE 3.2.1), a multiplication four. With these two numbers each multiplication
has a clock, and the totals are those of OPT. Clock 1 is the FEXE1 of the instruction.

| | First clocks of the multiplications | Ends | Next one may start after |
| --- | --- | --- | --- |
| FDIV single | d0 4, n0 5, last 9, back 13 | 16 | 13 |
| FDIV double | d0 4, n0 5, d1 8, n1 9, last 13, back 17 | 20 | 17 |
| FDIV extended | d0 4, n0 5, d1 8, n1 9, d2 12, n2 13, last 17, back 21 | 24 | 21 |
| FSQRT single | t0 4, d0 5, n0 8, last 12, back 16 | 19 | 16 |
| FSQRT double | t0 4, d0 5, n0 8, t1 12, d1 13, n1 16, last 20, back 24 | 27 | 24 |
| FSQRT extended | and t2 20, d2 21, n2 24, last 28, back 32 | 35 | 32 |
| Divisor a power of two, dividend 0 | last 4, back 8 | 11 | 8 |

OBE table 1 has the same pairs 19/16, 27/24, 35/32. In all other clocks the multiplier takes other multiplications (OBE 6.1). The state machine tells the scheduler two
clocks ahead which clocks are taken.

- Estimates: two tables each, with 1024 entries for the reciprocal and 2048 for the reciprocal root, of 16 and 7 bits, added (OBE 3.2.1). `scripts/gen_recip.py` makes
  them, with the index bits of DIV 4.2, and proves for each of the 2^15 and 2^16 intervals that the error is below what the iterations need, 2^-14.75 and 2^-15.2
  (OBE 4.1.2, 4.2), and below DIV lemma 4.2. They have 14.91 and 15.60 bits, the most that is possible over whole intervals. OBE measured 14.94 and 15.84 on AMD's (A10).
- `last` rounds to one bit more than the result has; `back` gives the sign of the remainder; then the table OBE 3 decides between q - 1, q and q + 1.
- Infinities, NaNs and errors need no quotient. They take the 11 clocks, too (A126).

### 13.7 Results that do not fit

- The precision of the control word applies to FADD, FSUB, FMUL, FDIV and FSQRT. The code 01b means 64 bits, as on the host (A125).
- Tininess is found after rounding (OBE 3.1: "the computed rounded result is below the minimum extended precision normal number").
- **Masked underflow.** OBE: the unrounded result goes to a microcode handler. Here the unit finishes it itself (A124): the MacroOp retires, everything behind it is
  removed, FSTORE shifts and rounds the unrounded result, and the decoders start again behind the instruction.
- **Unmasked exceptions** stop the processor behind the instruction in the same way. Invalid operation, denormal operand and division by zero leave registers and stack as
  they were; so do overflow and underflow of a store, and nothing is stored. Overflow and underflow with a register as result give it with an exponent changed by 24576. Inexact results are written.
- Conditions of a compare are written also if the exception is not masked; C1 is cleared. The rule for C1 is that of the K6 (every instruction but the control instructions clears or sets it).

### 13.8 Status

Flags, C0 to C3 and a request to stop wait for each place of the ICU until it retires. Control word, status word, tags and the top of stack change only then.
Instructions that read or write them as a whole wait for an empty ICU, so the control word is constant for everything in flight.

FPREM with a difference of the exponents of 64 and more reduces by 32 + (difference mod 32) places (A127).
