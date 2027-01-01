# Test plan: Pentium Pro

| Area | Test | Expected values from |
|---|---|---|
| Identification | CPUID leaf 2 in both package capacities, exact four registers from reset and SAT check for arbitrary prior MSR state | V2 table 11-10 and first-member example |
| Predictor | Branch patterns of period 2 to 5 without error, loops of 5 and 6, calls from several places | FOG 3.3; independent C++ model |
| Rename, reorder buffer, station | Random micro-ops with random latencies, faults and mispredictions | Sequential model |
| Memory order buffer | Random sizes, overlaps, late store addresses, misses and snoops | Sequential memory |
| Integer units | One million operations of all kinds and sizes | The x86 processor the test runs on (`tb/alu_vectors.c`) |
| Instructions | Random 16- and 32-bit programs, registers and flags after every instruction; jumps into the middle of instructions | Unicorn |
| Decoders | Micro-ops per instruction | OPT appendix C |
| Fetch and lengths | Random bytes, prefixes, predicted jumps, cache waits and missing pages (`tb/tb_fetch.sv`) | Sequential model with a one-step decoder, `tb/p6_predec_ref.sv` |
| Pipeline | Clock in which the first instruction after a restart is in each stage (`tb/test_front.py`) | Twelve consecutive clocks, OPT fig. 2-3 |
| Decoders | Every opcode, register field and operand form (`tb/tb_decode.sv`) | The first decoder, `tb/p6_flow_ref.sv` |
| x87 unit | A million operations of 20 kinds at random precision and rounding, started back to back, cancelled at random; stack faults; latencies (`tb/tb_fpx.sv`) | The Intel processor the test runs on (`tb/fp_vectors.c`) |
| x87 in the core | Random programs with loads, arithmetic, FXCH, compares and stores in loops and behind branches on results (`tb/test_fp.sh`) | Unicorn: integer registers, x87 registers, TOP and tags, memory. No exception flags; no stack faults |
| x87 | Recorded processor vectors and random programs | Intel processor, Unicorn |
| Second-level cache | Random requests, evictions and writes of a model of the first-level caches, instruction fetches, snoops of a second processor, random memory; also with two sets (`tb/tb_l2.sv`) | Every chunk and snoop answer against the last value written |
| Paging unit | Random tables, controls and requests on three ports, table changes with their flush, directed races (`tb/tb_mmu.sv`) | A page walk written from V3 chapter 3 |
| Paging in the core | Random programs behind scattered, large and PAE tables, with missing and read-only pages; programs that map pages and use them at once (`tb/test_paging.sh`) | Unicorn: registers, flags, memory, dirty bits, CR2. Supervisor mode only; error codes are checked by `tb_mmu` |
| Exceptions | Random order of faults, software interrupts, gate and privilege errors, demand paging, self-remapping and IRET, at levels 0 and 3, flat and paged (`tb/test_exc.sh`) | Vectors and error codes worked out in `tb/gen_exc.py` from V3 chapter 5; Unicorn raises each exception and runs the handlers and IRET; the bench builds the stack frame |
| Hardware interrupts | The exception programs with INTR and NMI at random clocks, STI shadow, HLT, interrupted string instructions (`tb/test_exc.sh`); random take and shadow in `tb/tb_ooo.sv` | The bench builds the frame from V3 chapter 5; Unicorn runs the handlers |
| Segment registers | Protected mode: loads through every form, bad descriptors, far transfers and returns to outer level in the exception programs. Real mode: random loads, stack changes and far transfers (`tb/test_real.sh`) | Unicorn |
| Real-mode interrupts, IRET, POPF | INT n, INT3, divide error, invalid opcode, INTR and NMI through a vector table, in the real-mode programs (`tb/test_real.sh`) | The bench builds the frame; Unicorn runs the handlers, IRET and POPF |
| System | Directed programs in `tb/test_protection.py`, including TSS save/restore, nested return, busy bits, task gates and selector faults | V3 |
| New instructions, PAE, MTRR, machine check | Directed programs | V2, V3 |
| Bus | Protocol monitor, random wait, snoop, retry and defer | V1 chapters 3 to 5 |
| Timing | One program per row of the latency and penalty tables | OPT table 2-1, 2.2.3 |
| Speed | Each feature on and off, same program and memory | A feature that does not save clocks where the source says it should is a failure |
| Software | DOS, Doom, Quake | QEMU frames, Unicorn |

Every block test is also run against deliberate errors in the RTL. An error it misses is a gap to close or to report.

## System and x87 directed checks

Run `scripts/build_core.sh core`, then `python3 tb/test_protection.py work/core/lockstep`.
Each image checks its own results or exception frame before HLT. Failed assertions
execute UD2 without an installed handler. Include both successful and faulting transfers,
same-line and split code writes, monitoring instructions, virtual-8086 interrupts,
single stepping, deferred #MF, environment pointers, packed decimal limits and
single-precision samples of the serial arithmetic operations. Run `scripts/run_formal.sh`
for the separate [control properties](formal_plan.md).

## Bus transactions and debug

`tb/tb_bus.sv` tests one and four queue entries, stalled addresses, retry,
deferred completion while the queue is full, reordered responses, writeback
and snoop intervention under backpressure. For the integrated path run
`scripts/build_core.sh bus -GBUS=1` then
`python3 tb/test_protection.py work/bus/lockstep`. Include execution breakpoints
across IRETD, aliases with both CR4.DE values, GD and a watchpoint spanning
the end of an unaligned write. Check that a skipped load cannot raise #DB.

## Package startup and I/O

`scripts/run_reset.sh` assembles `tb/reset.S` into a ROM and runs it through
`p6_chip` with a delayed bus agent in `tb/reset.cpp`. Check the first line address,
the sequence and widths of all four port transfers, and final HLT. A failure in
the ROM halts before all four transfers. The directed core tests also check
partial-register inputs, TSS bitmap boundaries, access denial, I/O breakpoints,
control-flow single stepping and the last branch and exception register pairs.

## Physical memory behavior

Run `python tb/test_protection.py work/bus/lockstep` after building the
BUS=1 variant. The WC, WT, WP, uncached alignment and cross-page tests
check the direct transaction sequence in addition to architectural state.
The self-modifying cases replace a prefetched instruction, span a cache
line and use a second mapping of the physical code page.

The C program comparison in `scripts/run_core.sh` includes BUS=1. Each
program ends with WBINVD and HLT. The compiled-program watchdog allows
30,000 clocks without retirement for the L2 scan and dirty writebacks.
The ordinary lockstep watchdog stays at 3,000 clocks.

## External x87 error service

The legacy test (`ferr_wait`) runs with CR0.NE clear. The bench waits
64 clocks of asserted FERR# before driving IGNNE# low. WAIT must then
complete, FNSTSW must still report divide-by-zero, and FNCLEX must
release FERR#. The native case (`mf_ignne`) holds IGNNE# low from reset
and requires #MF with NE set. The 64-clock delay is a test stimulus.

## FreeDOS through the command prompt

Use the pinned Floppy Edition archive as described in the README. The
core tests stop at the verified kernel entry, the kernel version banner
and the prompt following VER. The shell fixture supplies keystrokes
only after the first prompt. It must see the FreeCOM version after
Enter and before the second prompt. A failure halt has a different EIP.
The `-tty` option mirrors printable INT 10h teletype output. In free-run
mode the bench retains the last ten retired offsets for diagnostics.

Run `scripts/run_reset.sh` and then `scripts/run_freedos.sh --package`
for a separate startup test. Check the first uncached fetch at the reset
alias, the firmware's read of sector zero, line reads and writebacks,
port E9h console output and the designated HLT. The loader and shell
execute with delayed grants. The synthetic BIOS and compact disk
exercise a fixed path, with a scripted keyboard and no PC timer IRQs.
