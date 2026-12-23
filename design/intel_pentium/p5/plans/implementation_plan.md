# Original Pentium build order

1. Establish the 64-bit code read and 32-byte line fill first. Both a
   cache-disabled boot fetch and later two-pipeline supply need it. Check
   Intel's timing diagrams and all burst rotations before adding tags.
2. Add reset state, physical fetch at FFFFFFF0h, redirect cancellation and
   the 8 KiB two-way code cache. Trace exact byte addresses across boundaries.
3. Implement instruction alignment, D1 pairing and D2 address generation.
   Start with U-only retirement, then legal U/V pairs, dependencies, flag
   forwarding, branch prediction and precise second-instruction faults.
4. Integrate segmentation, paging/TLBs, split write-back data cache, write
   buffers, snoops and the remaining bus protocol. Add pipelined x87 and
   P5 system instructions with a D1 errata ledger. Keep later MMX separate.
5. Compare retired state, exact next EIP and next instruction with an
   independent emulator and run historical software in a separate harness.
   Require that regression in run_all before claiming CPU verification.

### First scalar checkpoint

Separate the D1 byte collector from scalar writeback. Use a completed
packet as the stall boundary for port I/O. Redirect physical fetch on
taken branches and compare BIOS retirement against Unicorn before
introducing a second decode slot or overlapping writes.

### Data access checkpoint

Decode 16-bit addressing, then connect segment state, stack and string
operations to a stalled data interface. Check each accepted transaction
against emulator memory hooks before integrating a data cache.

### BIOS formatter

Exercise two-access instructions with stalled RAM, ROM data reads and
16-bit I/O port addresses. Compare each branch and firmware output byte
to the independent trace before tackling operand-size overrides.

### Remaining chip and system gates

* Continue independent firmware traces through keyboard, timer, PIC and
  disk initialization. Introduce a separate machine harness for the
  motherboard and attached media. Keep processor RTL in issue #414.
* Exercise native pairs, stalls, branch recovery and precise faults before
  claiming superscalar operation. Check protected and virtual-8086 modes,
  descriptor and paging faults, interrupts, x87, cache coherence and bus
  timing against the member specification. Record unsupported errata.
* After chip verification, retain distinct machine runs for DOS boot and
  command output, Doom E1M1 gameplay, Windows 3.1 Program Manager and a
  Windows 95 desktop. Record media hashes, commands, logs and smoke-test
  evidence. Use copies of authorized disks and exclude media from Git.
  Results from other CPU models cannot satisfy these checks.

### Keyboard and interrupt-controller checkpoint

Exercise full DX byte input, independent keyboard response queues, RTC
conversion and PIC programming. Use the exact delay loops in both BIOS
paths. Check port direction, number and value against the emulator, plus
explicit command sequences and arithmetic edge cases.

### PCI and ROM signature

Check the complete absent-device probe with width-qualified I/O,
32-bit stack round trips and the real VGA ROM header. Keep peripheral
responses in the testbench. Require an exact stop at the ROM checksum
routine when the optional ROM is present.

### VGA entry

Check the 32 KiB checksum loop, PUSHA/POPA and far transfers under
memory stalls. Route fetches to the separate option ROM and verify
VGA initialization writes and the installed INT 10h vector. Keep a
separate missing-ROM regression.

### First software video interrupt

Use a manufacturer-derived INT entry oracle, Unicorn handler execution
and exact stack/IVT transactions. Follow VGA mode selection into the
attribute register writes. Check IRET with the no-video BIOS stub.

### VGA palette and text buffer

Use the existing bus wait-state checks on palette loads, string reads and
the text fill. Verify palette I/O count and the initialized text cells
before relying on cursor bookkeeping. Check that immediate TEST performs
a single read and preserves the destination for all displacement lengths.

Exercise cursor arithmetic through the start of nested INT 10h font
selection. Compare signed IMUL boundary cases and high-byte shifts.

### VGA font transfer

Reuse the two-access latch for MOVSB. Advance the indices on accepted
writes only. Follow the firmware's CS-relative jump table and check
font transfers at A0000h. Stop at POPF before returning from INT 10h.

### Option ROM return

Retire REPNE as one instruction while accepting reads individually.
Follow the mode-setting interrupt through the VGA banner, then RETF
to system firmware. Check the text cells and return address.

### System BIOS disk probes

Check the VGA banner on RETF before system firmware reselects mode 3.
Exercise the empty IDE channels and firmware keyboard check, and stop
on the first HLT in the BIOS delay loop. No disk is attached yet.

### Timer wakeup

Hold the decoded halt until reset or a completed interrupt entry.
Reuse the INT stack sequencer with a latched vector and post-HLT IP.
Compare BIOS IRQ0, INT 1Ch, EOI, IRET and tick counter before extending
the firmware delay arithmetic.

Follow the entire firmware timeout with a deterministic wakeup at
each enabled HLT, then trace the empty boot device path.

### Primary master PIO

Keep the empty machine regression. Add an optional read-only primary
master with 615 cylinders, four heads and 17 sectors per track. Exercise
IDENTIFY and one-sector PIO reads, through the first MBR instruction
boundary. Keep media outside the repository.

Execute the DOS MBR in RAM through relocation to 0600h and active
partition selection. Read the volume boot record at LBA 17 via INT 13h.

### DOS volume bootstrap

Support track-bounded multisector CHS reads. Run the volume boot code
and follow both system file name checks to the IBMBIO.COM entry.

Follow IBMBIO through its FAT16 cluster walk, copying the resident code
down over the initial loader and jumping back to the replaced entry.

Extend the scalar decoder and reuse the stalled two-transfer path for
byte updates during resident DOS vector installation.

Widen the real-mode packet by one byte, extend CS-relative stores and
rotate handling and exercise the RTC through DOS date conversion.

Reuse the word read-modify-write path with CS addressing, and the
two-transfer string copy path for unprefixed MOVS.

Reuse stalled word updates for drive flags and extend the ES decoder
for the signature comparison and partition reads.

Extend pointer loads and memory arithmetic with segment overrides.
Follow resident drive linking and extended partition enumeration.

Allow the read-only ATA fixture to cross CHS tracks while rejecting
invalid starting coordinates and ranges past sector 41,819.

Share word arithmetic and multiplication for segment overrides.
Extend disk verification through the DOS loader relocation.

Extend the real-mode segment override paths and reuse the indirect
branch redirect to run driver strategy and interrupt routines.

Reuse the immediate compare subtractor for 83 /5 register destinations
and the ES direct offset path for 26 A3 during DOS PSP setup.

Share the CS pointer sequence with ES and use the segment immediate
extractor for TEST, distinguishing F7 /0 from unsigned MUL /4.

Share SS pointer reads between LES and LDS. Select width and direction
from A0..A3 and share byte increment arithmetic for CS and SS.

Use the existing far CALL stack write phases for 9A without indirect
pointer reads. Supply the immediate pointer on the unused EA input.

Reuse the two-transfer data sequencer for memory exchange and SS
near indirect CALL. Keep source registers unchanged until the write
completes, including when an exchanged register supplies the address.

Share unprefixed word logical writeback with immediate memory forms.
Use the existing segment compare paths for SS and extract the last
byte of each prefixed immediate regardless of displacement length.

Share the existing segment TEST flag update and byte compare datapath
with SS. Retain the SS base and one byte data request.

Generalize SS register MOV width selection and the signed immediate
comparison path. Reuse paired reads for the CS far pointer and
publish the redirect only on acceptance of its second word.

Use existing segment addressing and the two-phase exchange path for
byte operations. Keep the register unchanged until the write completes.

Share the existing byte logic read and write phases and word compare
flags. Extend the paired pointer reader to explicit DS addressing.

Reuse the accumulator AND result for TEST without register writeback
and share the prefixed PUSH stack phase between CS and ES.

Share the TEST flag path and two-phase stack transfers. Select the
default effective address for unprefixed memory POP. Select CS and
a wrapped BX+AL offset for the two-byte XLAT packet.

Use the existing stack push and redirect paths for FF /2 register
targets. Share the low flags representation with LAHF and SAHF.

Reuse the CMPSB two-read sequence, selecting the word subtractor and
its zero result for word comparisons. Update indices only after
the second transfer is accepted.

Reuse the byte logical read/modify/write phases for SS overrides,
selecting the trailing immediate after the displacement.

Extend U-path byte logic and word rotate for the CONFIG.SYS directory lookup.

Reuse the U-path arithmetic, memory updates and unsigned divider for
DOS file reads. Verify the read data before close.

Extend the locked word exchange path to ES for DOS file close.

Use the existing memory subtraction sequence for DEC m16. Commit flags
only after the write and leave the stack pointer unchanged.

Extend segment overrides on the existing comparison and memory
update paths for DOS table allocation.

Extend byte/word arithmetic and segment overrides for COMMAND.COM loading.

Use the existing indirect far pointer and string paths for shell startup.
Check batch dispatch and the external program entry.

Decode SMSW separately from near Jcc and exercise the DOS extender
x87 initialization probe before CPU identification.

Model ID and AC separately from low FLAGS. Verify CPUID against Intel
241430-004, overriding the generic Unicorn model signature.

Reuse paired data transfers for near CALL m16 and the word stack
path for non-nested ENTER. Extend the real-mode system register probe.

Read the descriptor tables through the stalled data port and load CS
from its descriptor. Gate protected execution to verified forms.
Route cached bases to address generation and stack sequences. Reuse descriptor reads for LLDT and data selectors.
Sequence same-CS interrupt gate reads before stack writes, then publish handler state.
Read descriptor access rights via the paired data port. Select SS for EBP-relative addresses.
Use shared disp8 address generation and a two-transfer byte update.
Cache DS limit and check DS-relative accesses before starting a data request.
Stage the popped selector before GDT reads. Reuse the dword frame sequencer for POPAD and IRETD.
Enable the protected register increment and descriptor stores used by DPMI function 0007h.
Share 16-bit addressing and string execution across modes. Use descriptor limits for the implied SI and DI addresses.
Separate PE changes from the far CS reload and reestablish real-mode base calculation on each segment reload.
Reuse the stalled string sequencer to transfer blocks between conventional and extended RAM.
Use the existing register CALL target mux for register JMP without a push.
Reuse the POP segment selector stage for MOV from memory.
Stage the return frame with the word stack sequencer, then reuse the GDT code lookup before redirecting.
Use the staged protected code selector and offset for both stack and memory far transfers.
Extend the scalar address and data paths for protected stack arguments and flat ES transfers.
Reuse staged segment lookup for LES and LDS with a pending accessed-bit write.
Reuse the word rotator with a reversed count for immediate ROR and the locked XCHG memory path at CPL0.
Reuse the paired memory sequencer and word shifter for immediate memory SHL and arithmetic register shifts.
Use the string store sequencer for protected ES clearing and check each repeated access.
Share accessed-bit handling across validated data descriptor loads.
Latch the interrupt or return selector and build its code base across stalled GDT reads. Commit CS with the frame and redirect.

Reuse the paired word read/write path for 83 /0 and /2, selecting the immediate after the displacement.

Use the existing effective address, comparison, paired subtraction and ES test paths for the protected descriptor scan. Check SS word bounds before a request.

Use the existing segment PUSH read/write path and SS loads for the protected stack helper. Permit protected register ADD/ADC through the same ALU as the memory-source forms.

Reuse the byte ALU for protected OR AL,imm8. Apply the existing wrapped stack word check to PUSH CS and verify the register LMSW path through the next helper entry.

Keep full stack write comparisons. Select zero for undefined AF on nonzero word shifts to make saved FLAGS deterministic.
