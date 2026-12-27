# Intel i486DX pipeline verification

The two reset ROM runs passed on Verilator 5.048.

- The normal ROM jumped from physical `FFFFFFF0h`, discarded a pending
  wrong-path fetch, and retired 35 instructions through HLT. Twelve
  NOPs and four dependent register ADDs retired on consecutive clocks.
- The instruction queue reached 32 bytes during a stalled load. The
  base-register dependency introduced one address-generation stall.
- The write buffer reached four entries, drained six writes in order,
  and the load after those writes returned the last stored value.
- The second ROM stopped on an unsupported instruction with the older
  retirements and faulting instruction pointer intact.

```sh
design/intel_80486dx/scripts/run_sim.sh
```

Yosys 0.52 synthesized and passed structural checks on the prefetch
queue, write buffer and page walker.

```sh
for block in prefetch write_buffer page_walk; do
    yosys -p "read_verilog -sv design/intel_80486dx/src/intel_80486dx_$block.sv; synth -noabc -top intel_80486dx_$block; check -assert"
done
```

## Unified L1 verification

The integrated cache ROM retired 14 instructions. It read reset CR0
`60000010h`, enabled cache fills, and read an instruction-cache line
through the data port. The trace matched 16 external data read beats
across four fills and three enabled-byte write beats for two stores.
It exercised unaligned accesses, a cache-hit write-through, and a write
miss with no allocation. A second bench passed four-way tree
replacement, CD/NW, snoop, rejected final-beat KEN, and flush checks.

Yosys 0.52 passed hierarchy and structural checks on the L1 controller
with the shared tag and storage array.

```sh
yosys -p 'read_verilog -sv design/i486_reference/src/i486_reference_cache.sv design/intel_80486dx/src/intel_80486dx_l1.sv; hierarchy -check -top intel_80486dx_l1; proc; opt; check -assert'
```

## OS bring-up

`scripts/run_boot_probe.sh` checks fixed instruction and machine-state
checkpoints using the archived Linux kernel and Bochs system BIOS.
The Linux checkpoint requires the ten PIC writes, the expected initial
page directory and page-table endpoints, the loaded CR3, paging enabled
and the exact branch into the C kernel entry point. The BIOS checkpoint
requires the cold-start DMA and CMOS I/O, clearance of seeded BIOS
data-area RAM, the final string registers and the first POST call target.

`scripts/run_os_boot.sh` connects the pipeline to the existing Linux
motherboard and the Windows POST, VGA and ATA fixture. Both runs keep
their existing end-to-end checks for Linux user-space tests and the
Windows 3.1 Program Manager paint event. The standalone Intel pipeline
passed the Linux 1.2.13 user-space checks at 35,999,744 clocks with
1,045 timer interrupts, 455 disk interrupts and 452 sectors read. The
kernel confirmed supervisor write protection, loaded its task register
and completed hardware task switches. It mounted the Minix root, ran
the syscall, demand-paging, fork and copy-on-write tests, and executed
the original Slackware shell. The shell printed `LINUX BRINGUP OK`.
The separate Intel 386DX fixture passed the same checks at 83,279,872
clocks with 2,272 timer interrupts, 455 disk interrupts and 452 sectors.

The Windows 3.1 fixture passed Bochs POST, booted the master and volume
boot records and ran PC DOS through `WIN /S`. DOSX brought up protected
mode and DPMI. The loader resumed after code and data segment faults
and initialized the display. Program Manager received `WM_CREATE` at
11,739,463 retired instructions and `WM_PAINT` at 11,876,222 retired
instructions. The fixture recorded 95,834 VGA writes.

`scripts/run_sim.sh` checks nonidentity 4 KiB paging, accessed and dirty
updates, read-only page handling with CR0.WP set and clear, absent-page
rejection, invalidation and user-page permissions. A separate ROM checks
the software INT and IRET addresses, the FLAGS/CS/IP stack frame and IF
in both contexts. It also checks far-pointer widths, a protected far
jump through a 32-bit pointer, a round trip through immediate task
jumps, and PUSHAD and POPAD on a paged 16-bit stack. The ROM checks
writes across noncontiguous physical pages and
verifies that an absent second page raises #PF before the first half is
written. Existing checks include descriptor queries, memory-source IMUL,
#UD and #NP fault delivery, x87 fault retry, and repeated 16-bit port
transfers.

The IRQ gate test checks 16-bit and 32-bit interrupt frames, exact IRET state,
trap-gate IF preservation, the exception error-code frame, IDT bounds,
gate DPL, call-gate parameter copying, both directions of a ring-0/ring-3
transition, and privilege checks when a far jump names an available TSS.
The task-switch test checks rejection of a busy destination, the exact
saved EIP and context, activation and descriptor updates, two CR3
reloads and round-trip register restoration between rings 0 and 3.
Yosys structurally checked
the IRQ gate and task-switch sequencer as standalone modules.

The original DOS POV-Ray 3.1g release booted through PC DOS in the Bochs
fixture and rendered a self-contained sphere at 8 × 6 pixels. The
renderer returned successfully after 31,158 x87 instruction completions
and zero rejected x87 opcodes. Its Targa file matched the DOSBox
reference byte for byte, with SHA-256
`32779813bfb1952fa91d70e9eb4d2a801c5e5ff079f159696b98c393b18d99d2`.
A separate run of the bundled `TORUS1.POV` scene reached parsing and
completed 15,807 x87 instructions within 120 million cycles.

Quake 1.06 shareware under FreeDOS initialized 320 × 200 VGA, began
`demo1.dem` playback and loaded the Necropolis. The original DOS
executable ran with `-mem 8 -nosound -nomouse -nojoy -nocdaudio -condebug
+timedemo demo1`. The 400-million-cycle run completed 146,723 x87 instructions
with zero rejected opcodes. It stopped during demo playback before printing
a timedemo score. The DOSBox reference run completed 969 frames.

A 16-bit far jump through a TSS had previously substituted the upper
half of the old ESP for the incoming EFLAGS. Correcting that writeback
left CWSDPMI in the mode specified by the task. The fixture delivers
vector `88h` after CWSDPMI reprograms the master PIC, supplies a
latched PIT count and handles chain-four VGA addressing. Directed tests
cover virtual-8086 task entry, an extended interrupt frame and IRETD,
and one allowed and one denied I/O port. The Linux 1.2.13 and Windows
3.1 boot regressions passed with these changes.

Native pin timing remains open. Verilator ran the complete CPU. The Yosys results
cover the modules listed above.

## Numeric errors (2026-12-23, issue #601)

An audit of the x87 family found that the pipeline never reported an unmasked
numeric error. `tb/fpu_rom.s` now checks vector 16, FERR#, IGNNE#, blocked stores
and the instruction and operand pointers in real, protected and virtual-8086
mode. It passes.
[Failure note](../../../failure_notes/2026-12-23-x87-intel-table-and-exception-gaps.md)

## Protection (2026-12-23, issue #602)

A protection audit found that rings did not protect anything in this pipeline.
The table shows the result before and after the rework, with Verilator 5.055.

| Check | Before | After |
| --- | --- | --- |
| Audit cases, 32-bit protected and virtual-8086 mode | 68 of 174 | 174 of 174 |
| Debug, x87 operand and exception cases | not run | 30 of 30 |
| Directed benches (`run_sim.sh`) | pass | pass |
| Linux 1.2.13 to its shell and user-space checks | pass | pass, 36,024,320 clocks |

The Windows 3.1, Doom, POV-Ray and Quake runs above are from before this rework.
Their disks and ROMs were not available, so they need to be run again.
[Failure note](../../../failure_notes/2026-12-23-protection-audit.md)

## Bus arbitration (2026-12-27, issue #623)

The pipeline now has a lock output, `mem_lock`. Before, locked instructions were not
atomic on a shared bus, and updates of Accessed, Dirty and Busy bits undid changes that
another master made to the entry.

| Check | Result |
| --- | --- |
| `../i486_reference/scripts/run_arbitration.sh 486dx` | 14 of 14 runs pass |
| The same with the instruction lock disabled | 12 runs fail, some with a lost count under the `XCHG` spin lock |
| The same with the page-walk and task-switch locks disabled | 4 runs fail: 997 and 1118 page-table updates undone in two, 533 and 545 descriptor updates in the others |
| `scripts/run_sim.sh`, with new checks of the locks | pass |
| `../i486_reference/scripts/run_privilege.sh pipe` | pass |
| Linux 1.2.13 to its shell and user-space checks | pass, 36,032,512 clocks |
| Yosys synthesis of the L1, page walk and task switch | pass |

The Windows, Doom, POV-Ray and Quake runs were not repeated. Yosys cannot read the whole
pipeline, so the core and the top level were not synthesized.
[Failure note](../../../failure_notes/2026-12-27-x86-second-bus-master.md)
