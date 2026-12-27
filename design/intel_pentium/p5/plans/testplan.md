# Code-read simulation

Cross four starting quadwords with both values of internal eligibility,
both KEN# levels at the first transfer, and continuous or delayed BRDY#.
Use Intel 241428-003 tables 6-10 and 6-12 as the oracle, transcribing
the four permutations directly. Vary KEN# after acceptance and drive
distinct beat payloads. Check T1, T2, completion timing, address stability,
single-word placement and the entire line on a fill. Abort a partial
fill, then issue a cache-disabled read at the reset address.

Drive p5_fetch through its bus pins. Check the reset vector, exact bytes,
stalls, line and quadword boundaries, hits with fills disabled, replacement
of three colliding addresses, KEN# denial, reset and redirects during a miss.

## Scalar retirement

Generate independent traces with Unicorn 2.1.4 in 16-bit mode. Its initial
real-mode CS base is F0000h, so alias only the first oracle fetch from
FFFF0h to the P5 physical FFFFFFF0h. Both fetch the same ROM bytes. The
far jump reloads the ordinary real-mode base. Check every retired physical
PC, opcode, next PC, CS:IP, eight low register words, FLAGS (ignore AF on
XOR), and port writes. Require the exact following opcode at every step,
including the terminal HLT or unsupported instruction. Stall I/O before accepting it.

Use port 71h responses 00h and 0Dh for two BIOS paths. The directed
fixture checks high-byte registers, overflow, a backwards rel8, a near
jump and refusal to load CS via MOV. No motherboard is simulated.

## Data and stack checks

Use Unicorn memory hooks to record instruction index, direction, byte
address, size and value of each data transfer. Group repeated STOSW
iterations into one retirement. Compare DS, ES, SS and the cumulative
transfer count after each instruction. Hold the RTL data port stalled for
two clocks per transaction and check its request throughout. Return reads
from testbench RAM populated by accepted writes.

The stack fixture includes distinct segments, unaligned words, PUSH/POP SP,
descending and empty string operations and a call/return pair. The address
fixture stores and reloads a word through all 24 memory ModR/M combinations,
including signed disp8, wrapped offsets and direct disp16. It also checks
segment moves through memory and signed ADD overflow.

## Formatter and vector table

Use the same pinned ROM for data and instruction reads. Compare full DX
port addresses and every emitted byte, including the BIOS build date on
port 0402h. Check the upper halves of all eight registers and 32-bit writes
from REP STOSD. The oracle tracks flags with undefined results across
subsequent instructions until they are defined again. The conditions
fixture checks short and near branches against arithmetic flag patterns,
INC/DEC carry preservation, overflow and masked shift counts.

## Keyboard, RTC and PIC

Run all 8,191 keyboard delay iterations without patching the ROM or
skipping retirements. The Python oracle responds to port commands, while
the RTL testbench independently checks a nine-command sequence and queues
six response bytes. Require all responses consumed. Verify every I/O
event against the trace, including the DX port and returned value. Require
the ten PIC programming writes in order. Model RTC time 12:34:56 BCD and
check the resulting tick count via the memory trace. Separately test
signed and unsigned multiply, shift counts, register halves and DX input.

## PCI and optional VGA header

Compare byte, word and dword I/O widths and payloads. Both traces probe
an empty PCI bus using CF8h and CFCh. With P5_VGA_ROM set, load the
pinned 32 KiB ROM as data at C0000h in both memories. Check both signature
comparisons and entry to the checksum routine. Without it, check the
missing-signature branch. The VGA execution checks below extend this probe.

## VGA execution and stack frames

The VGA run now checks 32,768 consecutive byte reads in the checksum
loop and follows the far call into C000:0003. Verify the four bytes of
the installed vector at 0040h, the INT 10h transfer to C000:0147 and
43 attribute-controller writes. With the ROM absent, exercise the
system BIOS IRET stub and follow the missing-video error path.

Unicorn 2.1.4 delegates INT to its caller. The oracle implements the
real-address entry procedure from Intel 241430-004 ch. 25 and records
the three pushes and two table reads. The rest of the handler is run by
Unicorn. The oracle normalizes PUSHA's eight writes into descending
stack order because the emulator reports them from lowest address up.
The directed frames case verifies the saved SP, skipped POPA slot,
far call and RETF. Unicorn single-stepping can pop the correct return
words but leave IP on RETF. For real-mode RETF and IRET the oracle reads the saved
IP before stepping and restores it only when the emulator leaves the old
IP unchanged. Any other mismatch fails. These cases rely on the manual
as well as the emulator.

For the VGA path, count 768 accepted DAC bytes and verify each of the
16,384 text words cleared to 0720h in order. Compare the mode byte
and width in the BIOS data area. Run directed TEST and LODSB fixtures,
signed IMUL cases with and without overflow and byte shifts including
a masked zero count. Ignore undefined flags until overwritten.

Check overlapping forward copies, reverse copies and zero count under
wait states. Verify an indirect jump reads CS and skips a sentinel.
Expect 256 glyphs of 16 bytes each with 32-byte spacing, comparing the
destination addresses and bytes to the ROM in addition to the trace.

Check POPF round trips, NOT flag preservation, ADC carry and overflow,
OR high-byte destinations and SHR carry. Compare REPNE SCASB with
Unicorn on zero count, early match, exhausted search, backward traversal
and a first-byte match. Check the banner bytes and attributes directly
in RAM at the first system firmware checkpoint after VGA RETF.

Check the INT 13h vector and ATA device selections. Compare directed
JCXZ, LES, STOSB, carry and interrupt flags, XOR and byte OR results,
including paired data accesses with two stall cycles on each request.

Retire HLT, wait with no request, then inject a single vector 08h.
Change the vector bus after acknowledgment. Compare the five interrupt
frame transfers as a prefix to the first handler instruction's data
trace. Compare handler execution with Unicorn and require one PIC EOI,
increment at 046Ch and IRET to F000:086A. Test a different vector in
a directed STI/HLT case, plus masked halt and reset. Check dword INC
overflow, carry preservation and wraparound.

Repeat the IRQ0 checks through the timeout. Verify one EOI and tick
increment for each wakeup, then a stable final halt. Exercise SS
overrides with DS different from SS and incoming CF for SBB.

Run a separate disk trace with CMOS hard disk first and boot menu delay
disabled. Compare two independently implemented task files. Stall each
PIO word and memory write. Check IDENTIFY, CHS sector one, 256 input
words per command, and the physical 7C00h image against sector zero.
Unicorn 2.1.4 reports a zero write probe before each INSW data write.
Require and remove only that probe after checking its address and size
and the real write's value against the I/O event.

Compare the first sector before execution and after relocation. Require
a second read of CHS 0/1/1 and compare the new contents of 7C00h with
the volume boot sector before executing its first instruction.

Check the LBA 100 root sector, IBMBIO.COM and IBMDOS.COM entries,
and all 44 sectors from LBA 132 at 0070:0000 against the original
image. Compare each PIO transfer and the final CS:IP. Validate the
two earlier sectors before the loader reuses RAM.

Directed cases cover equal, unequal, reverse and zero-count CMPSB,
memory arithmetic, sign extension, and divide faults with a stalled
memory operand. For faults compare the one divisor read and require
a stable stop at the faulting PC with no repeated data request.

At the second 0070:0000 entry, verify the resident image matches the
disk from byte 01EFh of IBMBIO through its cluster padding. Check
execution of the new near jump and the following IVT read.

Check saved BIOS vectors against the original IVT, replacement vectors,
equipment and configuration service results and port initialization.
Exercise rotate, memory updates, reverse STOSW and exchanges separately.

Verify conventional memory reported by INT 12h and the time returned
by INT 1Ah before DOS programs the RTC.

Check byte DIV with a high-byte divisor, largest valid quotient,
divide by zero and the first overflowing quotient.

Use a fixed BCD date of 1994-12-31 on the disk path. Check RTC register
A/B writes, the INT 1Ah date result and the converted binary fields.
Exercise both carry inputs and all CS immediate displacement lengths.

Compare DOS days since 1980 against calendar arithmetic and require
INT 13h function 08h to enter the installed DOS handler. Exercise
CS arithmetic overflow and carry, and both directions of single MOVS.

Verify BIOS geometry on return through DOS RETF 2, with the original
SP restored. Check disk count, the floppy fallback parameters and
a separate RETF with an immediate larger than two.

Check the two floppy entries, the DOS hard disk request and the
entire reread MBR against the disk. Exercise displaced memory OR,
byte XOR and ES reads with all displacement sizes.

Check the partition ending LBA, encoded CHS request and the 512-byte
volume sector. Cover sign extension, carry and borrow at bit 4, signed
overflow and ROR with the independent instruction oracle.

Save the diskette table at the copy boundary because the DOS volume
read reuses the boot buffer. Verify the preserved copy at completion.
Check returned hard disk parameters after the partition scan.

Check drive list termination and the second DOS MBR scan. Verify
single CMPSB with zero and nonzero CX, displaced INC/DEC, word ADD
and CS LES independently of the boot stream.

Validate the DOS FAT read request at the boundary between the resident
driver and the BIOS and compare transferred bytes with the disk.

Follow the FAT16 chain for IBMDOS.COM, verify loaded bytes before
relocation and check the return into high conventional memory.

Check the kernel image after its overlapping forward copy, the far
call target and the kernel stack and INT 2Ah vector.

Check the DOS device request header, strategy and interrupt calls,
completion status and stack restoration. Exercise SS distinct from
DS with both immediate widths and high-byte moves.

Check all three drive parameter blocks and the largest sector size.
Cover NEG zero and signed minimum, address overrides and carry.

Check sign extension at both byte boundaries, signed overflow and
borrow. Verify ES direct AX stores with a nonzero segment and an odd
offset. Check the DOS vector table and program segment prefix (PSP).

Exercise both TEST widths, direct and displaced forms, and ES pointer
loads with different source and destination segments. Follow DOS
through its inherited handle table lookup and device checks.

Check ES INC with carry set and both signed overflow and wrap to zero.
Verify the inherited handles, parent link and the first DOS memory block.

Exercise SS direct byte and word loads and stores with nonzero SS,
high offset bytes, and a preserved AH. Check SS INC carry preservation,
overflow and wrap. Validate each DOS current directory structure.

Run a direct far call and RETF across distinct code segments with a
wrapped stack. Check INT 2Fh installation and the INT 21h PSP switch.

Exercise word exchange with register aliasing and an odd memory address
based on the source register. Check lock throughout both stalled data
cycles. Verify SS indirect CALL with the target overlapping its return
slot, CS decrement overflow and carry preservation, and INT 24h setup.

Test SS byte and signed immediate word comparisons, segment loads,
and both word logical memory operations with displacements. Check
INT 21h AH=48h failure size, successful retry and block ownership.

Exercise SS TEST byte and CMP high byte with DS distinct from SS.
Check drive C selection and the switch character returned by DOS.

Check SS high-byte stores and word reloads, ES negative immediate
comparisons with both displacement widths, CMC in both directions,
and CS indirect far JMP to a distinct segment with no stack writes.
Track the first free DOS file table entry and the INT 2Fh chain.

Exchange low and high bytes through distinct SS and ES bases and
check both the lock and neighboring bytes. Verify the DOS media check
packet, strategy pointer and completion status independently of the
initial device requests.

Check register and memory byte AND, reversed compare operands and DS
pointer loads with BP and distinct SS. Check the DOS block read request
and compare the transferred sector with the disk.

Check TEST AX with sign and zero results, ES indirect pushes with
distinct SS, and the build-BPB request following the FAT read.

Test ES masked words, SS push and memory pop with independent
segments and CS XLAT with wrapping and AH preserved. Check DOS
8.3 name padding and the reconstructed CONFIG.SYS component.

Check SAHF with reserved bits set, OF preserved, and LAHF readback.
Use CALL SP with a known target and verify the return to sequential IP.
Check the DOS indirect file-open dispatch and its filename argument.

Exercise equal, high-byte mismatch, reverse, zero-count and single
word comparisons. Check the device name search against the padded
filename before DOS passes control to its filesystem lookup.

Check SS logical operations with DS distinct, short and long
displacements and initial carry set. Verify DOS local filesystem
fallback after the device name search.

Exercise ROL counts 0, 1, 16, 31 and 32, NOT on both byte halves and
register and memory AND. Check the root directory transfer and DOS open.

Compare CONFIG.SYS data with the external disk at cluster 0C7Ah.
Check both borrow inputs, ES addressing, carry propagation, unsigned
division and a faulting ES divisor with a single accepted read.

Check the lock and both exchanged values for an unaligned ES word
with distinct DS and ES. Verify close and file table release.

Check DEC m16 at zero, one, a nibble boundary and signed overflow, with
both carry inputs, BP addressing and CS and ES overrides. Trace DOS
consuming the CONFIG.SYS tokens and storing FILES and BUFFERS.

Check CS compare and SS word updates with distinct segment bases.
Trace the DOS file table extension and disk buffer list.

Check the implicit lock on DOS memory block signature exchange.

Verify COMMAND.COM reads against disk, including the partial final sector,
and run a directed segment override and arithmetic test.

Check unprefixed SCASB at zero CX, LOOPNE with ZF set and clear, and
indirect far transfer. Check the disk contents and command line at EXEC.

Check ADC and SBB with carry, SMSW and x87 control-word round trip
followed by FNINIT. Verify the extender takes its FPU-present path.

Check saved and restored ID and AC bits, both defined CPUID leaves,
and the processor signature observed by the DOS extender.

Exercise frame allocation, indirect CALL, FS/GS round trips and memory
SMSW before the first protected-mode descriptor table load.

Check GDTR, IDTR and PE, read both descriptor halves, and verify the
linear address of protected execution with Unicorn.
Check cached bases independent of selector values, LLDT, POPA, near return and a second protected jump through the first DPMI INT.
Compare the DPMI interrupt gate reads and full dword frame with the Intel INT procedure and the handler prologue with Unicorn.
Verify LAR, BT, SP extension and the saved CS read in the DPMI handler.
Compare frame masks, flags update, CS-relative dispatch and saved selector reload with Unicorn.
Verify a short DS covering the GDT and read its bound and the selected access byte.
Read the last byte of DS, then attempt a word read there and require a precise stop.
Round trip the directed gate with POP DS/ES, POPAD and IRETD. Verify the returned CX:DX base and SP in the first DOS extender request.
Check both carry-clear returns and the updated base of selector 0060h in the GDT.
Exercise signed IMUL at the signed boundaries and check 17 handler entries and the protected FS/GS reloads against the disk trace.
Compare the protected to real transition, IDTR restoration and return to the original caller. Verify BTR and CR0 with a directed mode round trip.

The initial harness reported zero extended memory at CMOS 30h/31h.
Provision 16 MiB in the disk fixture and report 15360 KiB extended RAM
at both AT CMOS pairs. Check the BIOS query and reject accesses extending
past the RAM array. Leave the no-disk firmware fixtures unchanged.
Check the alternating protected transfers against the independent trace including RAM above 1 MiB. Test near return with stack cleanup.
Check JMP BX and RET 4 with an unchanged caller stack after two arguments.
Check BP-relative selectors after the extended memory test and validate the protected far return.
Use Unicorn for the protected return without the real-mode IP workaround. Compare the stalled stack and descriptor reads and the cleanup of arguments.
Check the DOS extender indirect far dispatch through selector 0070h and the following register jump.
Compare stack loads, SIB addressing above 1 MiB, MOVSD transfers and both updated indices with Unicorn.
Check the GDT high dword write on LES and absence of a repeat write on a second load.
Check ROR by 1, 4, 16 and 32, preserving defined flags. Compare both protected exchanges against the trace.
Reject a far pointer crossing the DS limit and an overflowing 32-bit MOVSD destination before any bus transfer.
Check displacement and immediate decoding separately, including BP-relative and direct SHL, and negative SAR results against Unicorn.
Validate the extender clearing 767 bytes at 00100010h and the earlier shift and descriptor state before that selector is reused.
Run the SAR DX,1 and RCR AX,1 loop and verify the first POP ES from the relocated GDT writes 9310h over 9210h.
Compare same-selector and cross-selector gate entry and IRETD, including the cached code base, stack frame and descriptor transactions, against the protected interrupt oracle.

Compare memory ADD and ADC with Unicorn across carry, sign extension, signed overflow, and direct, register, disp8 and disp16 addressing.

Run the protected SS comparison harness, including stalled reads and unsupported forms. Compare the DOS/16M descriptor scan with the oracle and check REP INSW counts both inside and outside an exploration window.

Exercise the protected memory PUSH helper, SP wrapping and precise stops with tb/run_protected_memory_push.sh. Test register ADD/ADC in protected mode with a carry into signed overflow and a second pair without carry.

Run tb/run_protected_or_lmsw.sh for OR flags, upper EAX, CR0 at retirement, stalled stack transfers and the protected RET/CALL/PUSH CS/CALL sequence. Check precise stops for a stack limit crossing, memory LMSW and unsupported privilege transfer.

Seed AF with ADD. Verify PUSHF retains AF after a masked-zero shift and saves zero after SHL by one. Compare the full interrupt frame during disk replay.

Run tb/run_protected_pusha.sh for protected 16-bit PUSHA and POPA at the DOS/16M INT 21h handler address. Compare each stored word and its order, the skipped POPA slot, odd SP, both frame edges, stalled transfers and all register halves with Unicorn. Check precise stops for PUSHA below SP=10h and POPA above SP=FFF0h. Rerun the disk replay past 0070:0CA1.

## General core

`scripts/run_core.sh` runs all of these in parallel:

- Replays against Unicorn: random 32-bit code, ring 0/3 system code, x87
  and paired code with hot caches.
- Directed programs from the manuals: architecture, external events and SMM,
  debugging, VM86 and gates, x87 exceptions, cache control, TLBs, local APIC.
- x87 unit vectors from an Intel processor and from Unicorn, each through the
  sequential interface of `p5_fpu` and through its pipeline.
- `fpipe`: random x87 and integer code in hot loops against Unicorn. The x87 state
  is compared whenever the FPU is idle, the other state after each instruction.
- `x87pipe`: random streams on two `p5_fpu`, one instruction at a time and
  pipelined at full rate with FXCH pairs. Registers, tags, status and pointers
  must agree, with special operands, FLDCW and unmasked exceptions.
- `fpclk`: clocks of 33 x87 sequences against Intel's appendix F and data book.
- `formal/p5_fpu_pipe.sby`: for any data, the register map stays a permutation,
  and register writes neither collide nor pass each other.
- `fpuirq`: INTR at random clocks during x87 loads, stores and environment
  transfers; values must survive and the x87 stack must end empty.
- `resume`: the core starts from a checkpoint in the middle of a program.
- `+snoop`: a second bus master takes the bus with AHOLD, HOLD or BOFF#,
  inquires lines and keeps shared copies. It checks HIT#, HITM#, HLDA, the
  write-back order and that no shared line changes without a bus cycle.
  The programs that count bus cycles or clocks run without it.
