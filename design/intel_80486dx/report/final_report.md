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

The Windows fixture passes Bochs POST, boots the master and volume
boot records, and runs PC DOS through `WIN /S`. The loader passed SMSW,
ENTER, SIDT and LTR with a 16-bit TSS. It reached the first protected
16-bit IRET at `0002AE00h` and continued in ring 3. With readable
code selectors supported for data reads, DOSX relocated itself above
1 MiB and passed LSL at `0011097Ah` and protected-mode PUSHA at
`001121F9h`. It read 683 sectors and passed the 16-bit indirect
far call at `0009ADB5h` after the offset-width fix. Windows then
executed an intentional invalid opcode at `00028A75h` and entered
its exception handler. The handler's far return at `00028AA1h` selected
`00E0:140Ch` from ring 3, a deliberate general-protection trap used
by the DPMI host. The call-gate fix let Windows continue through
driver probes and passed the memory-source IMUL at `007F0BACh`.
It read 1,538 sectors, passed the protected indirect far jump at
`0002EED0h`, and reached a far call to nonpresent selector `06E7h`.
Windows uses that fault to load a discarded code segment. The
Program Manager paint event remains open.

`scripts/run_sim.sh` checks nonidentity 4 KiB paging, accessed and dirty
updates, read-only page handling with CR0.WP set and clear, absent-page
rejection, invalidation and user-page permissions. A separate ROM checks the exact software INT
and IRET addresses, the FLAGS/CS/IP stack frame and IF in both contexts.
The same ROM exercises near and far calls, PUSHA and POPA, register
XCHG, ENTER and LEAVE, signed IDIV, REPNE SCAS and repeated 16-bit port transfers.

The IRQ gate test checks 16-bit and 32-bit interrupt frames, exact IRET state,
trap-gate IF preservation, the exception error-code frame, IDT bounds,
gate DPL, protected far call and return frames, and both directions of
a ring-0/ring-3 transition.
The task-switch test checks rejection of a busy destination, the exact
saved EIP and context, activation and descriptor updates, two CR3
reloads and round-trip register restoration. Yosys structurally checked
the IRQ gate and task-switch sequencer as standalone modules.

General segmentation privilege checks, complete architectural fault
delivery and native pin timing remain open. The complete CPU was simulated with Verilator.
The Yosys results cover the modules listed above.
