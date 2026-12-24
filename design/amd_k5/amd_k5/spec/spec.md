# AMD-K5 contract

Primary sources, with the short names used here, in the RTL and in the tests:

- **TRM**: AMD, *AMD-K5 Processor Technical Reference Manual*, 18524 Rev. C, November 1996.
  [PDF](https://www.ardent-tool.com/CPU/docs/AMD/K5/18524c.pdf)
- **SDG**: AMD, *AMD-K5 Processor Software Development Guide*, 20007 Rev. E, January 1997.
  [PDF](https://www.ardent-tool.com/CPU/docs/AMD/K5/20007e.pdf)
- **DS**: AMD, *AMD-K5 Processor Data Sheet*, 18522 Rev. F, January 1997.
  [PDF](https://www.ardent-tool.com/CPU/docs/AMD/K5/18522f.pdf)
- **CPUID**: AMD, *AMD Processor Recognition*, 20734 Rev. J, November 1998
- **WA**: AMD, *Implementation of Write Allocate in the K86 Processors*, 21326 Rev. F, February 1999
- **BIOS**: AMD, *AMD K86 Family BIOS and Software Tools Developers Guide*, 21062 Rev. E, 1997 (P-ratings and CPUIDs)

## Chip boundary and names

One RTL design covers the family. The parameter `MODEL` is the CPUID model.

| MODEL | Parts | Core / bus MHz | BF pins | Ratio | Differences in this RTL |
| --- | --- | --- | --- | --- | --- |
| 0 | PR75, PR90, PR100 (SSA/5; first sold as 5K86-P75 and P90) | 75/50, 90/60, 100/66 | BF = 1 (0 selects 2x) | 1.5 | One BF pin, no write allocate, CPUID leaf 1 only, global pages in feature bit 9, other array formats, 261-cell boundary register |
| 1 (default) | PR120, PR133 | 90/60, 100/66 | BF1-0 = 10 or 11 | 1.5 | Write allocate and MSRs 85h and 86h, extended CPUID, global pages in bit 13 |
| 2 | PR166 | 116.7/66 | BF1-0 = 00 | 1.75 | CPUID model, ratio |
| 3 | PR200 (in SDG and BIOS; not in the data sheet) | 133/66 | BF1-0 = 00 | 2 | CPUID model, ratio |

All parts use the 296-pin SPGA package at 3.45 to 3.60 V (DS). Package,
voltage, case temperature and maximum frequency are not expressed in RTL. The
data sheet warns that its table is not a product announcement.

The P-rating is a performance claim, not a clock rate. The K5 is not the Am5x86
(a 486-class part) and not the K6.

## What is new compared with the 486-class Am5x86

None of the 386/486 core RTL, nor of the repository's P5 core, is used here.

| Area | Am5x86 | K5, as implemented |
| --- | --- | --- |
| Bus | 32-bit data, 486 protocol, 168 pins | 64-bit data with eight byte enables, D/P bits, split-line transfers, 4x64 bursts, Pentium-compatible; NA# lets a second cycle start inside the first for the pairs of data sheet 18522F p. 47 and 48; EWBE# holds writes back |
| Pins new to AMD's x86 line | | AP, APCHK#, BE7#-BE4#, BF, BRDYC#, BREQ, BUSCHK#, CACHE#, D63-D32, DP7-DP4, EWBE#, FRCMC#, HIT#, HITM#, IERR#, INIT, NA#, PEN#, PRDY, R/S#, SCYC, TRST#, WB/WT# |
| Execution | In order, one instruction at a time | Out of order: four ROPs dispatched and retired per clock |
| Caches | 16 KB unified, physical | 16 KB instruction and 8 KB data, 4-way, 32-byte lines, linear tags backed by physical tags |
| Predecode | None | Five bits per instruction byte in the instruction cache |
| Branch prediction | None | One predicted-taken branch per 16 bytes of instruction cache, 1,024 in all |
| x87 | Microprogrammed 8087-derived core | Pipelined adder, multiplier and converter with 82-bit registers; transcendentals in microcode |
| Paging | 4 KB pages | 4 KB and 4 MB pages, global pages, 128-entry and 4-entry TLBs |
| Instructions | CPUID, RSM | Adds CMPXCHG8B, RDTSC, RDMSR, WRMSR, MOV to and from CR4, and the resume from SMM with I/O restart |
| Control registers | CR0, CR2, CR3 | Adds CR4: VME, PVI, TSD, DE, PSE, MCE, GPE |
| Model-specific registers | None | Machine check address and type, time stamp counter, array access (AAR), hardware configuration (HWCR), write allocate top of memory and range |
| Debugging | Debug registers | Adds I/O breakpoints, branch trace cycles, R/S# and PRDY, array access |
| Self-test | Not modelled | BIST with signature, IEEE 1149.1 port with boundary scan and RUNBIST, functional redundancy checking |

## Internal architecture (TRM chapter 2)

1. **Fetch and predecode** (`k5_fetch`, `k5_predecode`). Lines from memory pass
   two prefetch lines. A sequential predecoder marks each byte with start, end,
   opcode position and the number of ROPs. Sixteen bytes per clock go to the
   byte queue; a predicted-taken branch redirects fetch in the same clock.
2. **Decode** (`k5_decode`, `k5_fastpath`, `k5_useq`, `k5_urom`). Four fastpath
   converters turn simple instructions into one to three ROPs. All others run
   from a microcode ROM of 3,391 words, assembled from `ucode/` by
   `scripts/k5_uasm.py`.
3. **Dispatch** (`k5_rob`). Up to four ROPs per clock are renamed onto a
   16-entry reorder buffer and sent to reservation stations.
4. **Execute.** Two ALUs (`k5_alu`; shifts only in ALU1, divide only in ALU0),
   two load/store units (`k5_lsu`), a branch unit (`k5_bru`) and an FPU
   (`k5_fpu`, `k5_fround`). Five result buses broadcast to all stations.
5. **Retire.** Up to four ROPs per clock in program order, one store at most.
   A mispredicted branch discards younger work with a three-clock penalty.
6. **Caches and MMU** (`k5_dcache`, `k5_mem`). Two data accesses per clock to
   different banks. A miss goes to the memory unit, which holds the TLBs and the
   physical tags, walks page tables and keeps MESI states. `k5_gone` remembers
   code lines that left the caches while their instructions may be under way.
7. **Bus unit** (`k5_biu`) on CLK; the core runs on the multiplied clock.

`k5_act` holds the time stamp counter, the MSRs and special bus cycles,
`k5_sreg` control, debug and segment registers, `k5_bist` the self-test,
`k5_tap` the test port and `k5_chip` joins core and bus unit. `amd_k5` has the
pins.

## Reset and identification

| Item | Value |
| --- | --- |
| CR0, EFLAGS, EIP, CS base | 60000010h, 2, FFF0h, FFFF0000h |
| EDX | 05Mxh: model M, stepping x (default 4) |
| DR6, DR7 | FFFF0FF0h, 400h |
| x87 control and tag words | 0040h, 5555h |
| Pins at the end of RESET | BF ratio, INIT = BIST, FLUSH# = float outputs, FRCMC# = checker |

INIT keeps caches, x87 registers, the time stamp counter, MSRs and CR0.CD/NW.

## Pins

`amd_k5` has the data-sheet pins; `_n` marks active low. Outputs are
tri-state. `pll_clk` is not a pin: it is the multiplied clock (A1).

| Special cycle | Byte enables | Address |
| --- | --- | --- |
| Shutdown | FEh | 0 |
| Flush (INVD) | FDh | 0 |
| Halt / Stop Grant | FBh | 0 / 10h |
| Write-back (WBINVD, then FDh) | F7h | 0 |
| Flush acknowledge | EFh | 0 |
| Branch trace message | DFh | SDG table 4-4 |

## Inherited x86 rules

Rules that the K5 shares with the 486 and Pentium and that its new core has to
keep. *PRM* is Intel's 486 programmer's manual, *PM* the Pentium manual
(241430-004), *TRM* AMD 18524C. Tests with a dot are checks in `k5fault` or
`k5page` (`tb/k5_programs.py`), or cases (**c**) of
`../../i486_reference/tb/privilege`; a star stands for a group. This list covers
paging, mode changes and x87 errors, where the escaped defects were. It is not a
list of all x86 rules.

### Paging

| Rule | Source | Test |
| --- | --- | --- |
| A page that is not present faults; the error code gives P, W/R and U/S, CR2 the address | PRM 6.8, 9.9.14 | `np.*`, `user.np.*` |
| CPL 3 may not read, write or fetch from a supervisor page, also when its line is in the cache, a prefetch buffer or a TLB | PRM 6.8 | `user.super.*`, `user.super.prefetched*`, **c** `page.user-*` |
| Directory and table entry combine: the stricter one counts | PRM 6.8.2 | `dir.super*`, `dir.ro*`, **c** `page.user-pde-supervisor` |
| CPL 3 may not write a read-only page; CPL 0 only if CR0.WP = 0 | PRM 6.8.3 | `user.ro.store*`, `wp.*`, **c** `page.kernel-writes-read-only-*` |
| Descriptor tables, TSS and inner stacks are accessed as supervisor at every CPL | PRM 6.8.3 | `ldt.user*`, **c** `page.system-table-supervisor-*` |
| V86 mode counts as CPL 3 | PRM 6.8 | **c** `page.v86-reads-supervisor` |
| 4-Mbyte pages follow the same rules | PM 11.3.3, 12.8 | `big.*`, **c** `page.4mb-*` |
| Both parts of a split access are checked before anything is written | PRM 9.9.14 (restart) | `np.split.*`, **c** `x87.page-split-store` |
| Registers and x87 state are as before the instruction; REP goes on where it stopped | PRM 9.9.14 | `keep.*`, `rep.*`, `fpu.*`, `user.push*.esp` |
| A wrong path raises no fault | TRM ch. 2 | `wrong.load` |
| A is set by every access, D by a write that is allowed | PRM 5.3 | `ad.*`, `big.accessed`, `big.dirty` |
| A translation lives until CR3 is written or INVLPG; a global one survives CR3 | PRM 5.3, SDG p. 9 to 11 | `local.*`, `global.*`, `big.invlpg.*` |
| A fault while #PF is delivered is #DF; a fault then is shutdown | PRM 9.9.8 | `double*`, **c** `df.*` |

### Changes of mode and privilege

| Rule | Source | Test |
| --- | --- | --- |
| The new EIP is checked against the new CS limit before the change, FFFFh for V86 mode | PRM IRET, RET, CALL, JMP | **c** `v86.iretd-eip-over-ffff`, `limit.*`, `seg.code-limit-jmp-far` |
| IRETD at CPL 0 enters V86 mode; at CPL 3 it leaves VM and IOPL alone | PRM IRET, 8.3.1 | **c** `ctl.v86-entry`, `xfer.iret-vm-image-at-cpl3`, `iopl0.iret-raises-iopl` |
| A return to an outer level checks SS and clears DS to GS if they are more privileged | PRM RET, IRET | **c** `ret.*`, `xfer.*-outer-nulls-ds` |
| A gate to an inner level takes SS:ESP from the TSS and checks it | PRM CALL, INT | **c** `inner.*`, `xfer.call-gate-*` |
| V86 interrupts push the frame of figure 23-3 and need a CPL 0 handler | PRM 23.3 | **c** `v86.frame`, `v86.int-to-handler-not-ring0` |
| In V86 mode CLI, STI, PUSHF, POPF, INT n and IRET need IOPL 3; code and data stay within 64 Kbytes | PRM 23.1, 23.4 | **c** `v86.*` |
| A task switch reports faults of the new task in that task | PRM 7.5, table 7-1 | **c** `task.*` |
| Privileged instructions fault outside CPL 0 | PRM 6.6.1 | **c** `cpl3.*`, `p5.*-ring3` |

### x87 errors

| Rule | Source | Test |
| --- | --- | --- |
| An unmasked exception is reported at the next waiting x87 instruction or WAIT, never by the instruction that raised it, even if that has several ROPs or both retire in one clock | TRM p. 5-63 | `mf.*` |
| NE = 1: #MF there | TRM p. 5-79 | `mf.*` |
| NE = 0, IGNNE# high: the instruction waits for IGNNE#, INTR, SMI#, NMI or INIT | TRM p. 5-79 | INTR: `ferr.count` in `events`; NMI: `mf.wait.nmi.eip`; **SMI#, INIT and IGNNE# going low during the wait: no test** |
| NE = 0, IGNNE# low: the instruction runs | TRM p. 5-79 | `ferr.*.ignne`, `ignne` in `events` |
| FERR# goes low at that instruction, whatever NE and IGNNE# are | TRM p. 5-63 | `ferr.*.ignne`, `ferr.ne.low` |
| FNCLEX, FNINIT, FNSAVE and FNSTENV end FERR#; so do FLDCW, FLDENV and FRSTOR that mask or replace the exception | TRM p. 5-63 | `ferr.*.after` |
| FN instructions ignore a pending exception | TRM p. 5-79 | `mf.*.status` |
| Invalid, zero-divide and denormal exceptions prevent the operation, the others are found after it | A26, A17 | `tb/test_x87.py` |
| ESC with CR0.EM or TS, and WAIT with MP and TS, raise #NM | PRM 9.9.7 | `nm.*` |
| Segment and page faults on x87 operands | PRM chapter 9 | `fpu.*`, **c** `x87.*` |

## Assumption ledger

AMD's documents leave these points open or contradict each other. The RTL and
microcode carry the same numbers in `ASSUMPTION` comments where one line decides.

| No. | Behaviour | Basis |
| --- | --- | --- |
| A1 | The PLL is outside the RTL; processor clock and CLK edges are aligned | No PLL detail is published |
| A2 | Reserved BF combinations select 1.5x | DS lists only the valid ones |
| A3 | TAP version, bond option and unused bits read 0; stepping 4 | SDG table 4-5 gives X |
| A4 | Boundary-scan control cells after BF move by one on Models 1 to 3, which have one more pin | SDG tables 4-7 and 4-8 |
| A5 | An IDCODE pattern is captured into the instruction register, not binary ...01 | SDG says so; IEEE 1149.1 asks for 01 in the low bits |
| A6 | BIST reports TLB failures in bit 8, and tests the microcode entry PLA by signature | SDG table has no bit for the TLBs |
| A7 | A misaligned access is split at quadwords; two bus cycles with SCYC when locked | TRM describes the split only for the bus. A locked operand in two lines is translated, checked and evicted as a whole before LOCK# (TRM p. 5-73, 5-93) |
| A8 | A load or fetch miss goes to the bus only when it is the oldest work | TRM: no speculative bus reads of uncacheable memory; the RTL applies it to all data reads |
| A9 | Predecode encoding: the opcode-map bit marks predecoded bytes in the other bytes of an instruction | SDG shows five bits, not every code |
| A10 | The WB bit of the data-tag array (E1h) shows a line in write-back state | SDG names the bit only |
| A11 | Model 0 keeps the same 32-byte line organisation as the others; only its test formats differ | SDG tables A-3 to A-14 |
| A12 | The multiplier takes four clocks instead of six when either significand has 32 zero low bits | Fits the SDG latencies |
| A13 | The FPU station holds two pairs of ROPs; the second half of a 64-bit x87 operand is read one clock after the first | Fits SDG table 2-3 |
| A14 | Trigonometric arguments are reduced with 192 bits of pi/2 | SDG claims accuracy but no method |
| A15 | F2XM1 outside -1 to +1 returns its operand | Undefined in the SDG |
| A16 | FFREE, FINCSTP, FDECSTP and FXCH clear C1 | x86 practice; checked against the host processor |
| A17 | An unmasked overflow or underflow on a store sets neither PE nor C1 | As the host processor |
| A18 | Faults push RF = 1 | As on the 386 and 486; not in AMD's documents |
| A19 | DP7-DP0 float with the data bus in reset; the TRM reset table prints 00h | Electrically the bus is not driven |
| A20 | The first interrupt acknowledge cycle drives BE4#, the second BE0#, address 0 | TRM table 5-13 |
| A21 | EADS# is accepted from two clocks after AHOLD or BOFF#, or with HLDA | TRM table 5-1 |
| A22 | A store into instructions that are cached, prefetched or on their way ends on the bus first; then everything younger is discarded and fetched again, with or without a jump | Data sheet 18522F sec. 8.4 promises this for cacheable code; the TRM asks for a jump |
| A23 | An I/O read is never the first cycle of a pipelined pair | TRM p. 5-96; the data sheet's lists name no such pair |
| A24 | NA# is ignored while two cycles are under way | The manuals show no third cycle |
| A25 | EWBE# high at the end of a snoop writeback also holds the next write | TRM p. 5-62 speaks of writes in general |
| A26 | An unmasked invalid, zero-divide or denormal exception prevents the operation and leaves the other flags alone; FSCALE returns zero or infinity when even the adjusted exponent is out of range | As the host processor |
| A27 | FERR# goes low at the next *waiting* x87 instruction; FNSTSW and the other FN instructions leave it high | TRM p. 5-63 says "the next floating-point instruction or WAIT" and p. 5-79 does not settle it |

## Not modelled

- **Equality of timing with silicon.** Instruction timing follows the SDG
  tables for 145 of 153 tabulated instructions tested; bus wait behaviour and
  arbitration inside the caches are my own design.
- **The slower first core.** *Microprocessor Report* (25 March 1996) says the
  later core removed bottlenecks of the first one: slow long-latency
  instructions, prefetch and internal bus contention. AMD published only one
  timing table, so Model 0 here runs at the later core's speed.
- PLL lock time, voltage, temperature, drive strength and AC timing.
- The dual-voltage parts that AMD's note 19766C prepares for (H, J or K in the
  ordering number): they differ in the core supply.
- Errata.

No equivalence with AMD silicon is claimed.
