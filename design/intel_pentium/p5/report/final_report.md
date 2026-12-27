# P5 PC DOS boot and Doom startup

Run `design/intel_pentium/p5/scripts/run_all.sh` from the repository root.
The following checks passed locally with Yosys 0.52 and Verilator 5.048.

| Check | Observed result |
|---|---|
| `run_formal.sh` | Code-read controller, decoder, INT and direct far CALL frame sequencing, Yosys SAT, 10 steps, no counterexample to the [bounded properties](../plans/formal_plan.md) |
| `run_word_ea_formal.sh` | [16-step ADD/SUB proof](../formal/p5_word_ea_proof.md) passed for all ModR/M bytes. All 64 addressing examples and five directed cases were reachable. Both deliberate addressing faults produced counterexamples. |
| `run_imm_packet_formal.sh` | [Immediate packet proofs](../formal/p5_imm_packet_proof.md) passed with 10 profiles, 9 coverage cases and 2 rejected mutations. |
| `run_add_lea_formal.sh` | [ADD and LEA proofs](../formal/p5_add_lea_proof.md) from #478 passed at 22 steps. All ten witnesses were reachable and both deliberate faults were detected. |
| `run_sim.sh` | Verilator lint clean, [32 combinations](../plans/testplan.md) passed, including consecutive transfers and waits. Partial fill abort and uncached retry passed. |
| `tb_fetch` via `run_sim.sh` | Passed reset vector, stalled byte output, crossing quadwords and sets, LRU conflicts, fill suppression, redirects and reset invalidation |
| `run_synth.sh` | Bus controller synthesized to 368 generic cells without ABC. Integrated fetch passed coarse synthesis with four memory cells for tags and data. Scalar integration also passed coarse synthesis. All structural checks reported zero problems. |
| `run_scalar.sh` | Verilator lint clean. The Unicorn 2.1.4 and Intel manual oracle matched both BIOS paths with and without VGA and 1,663 instructions across 66 directed runs. |

See the [setup](../README.md) and [oracle methodology](../plans/testplan.md).
CMOS port 71h responses 00h and 0Dh take different paths to F000:E0A3.
Each BIOS path emits `BIOS BUILD DATE: 11/28/26` and a newline through
port 0402h, then initializes the interrupt vector table. Each
completed nine keyboard commands, consumed six responses and programmed
both PICs. The fixed RTC time yielded 000C9569h at physical 046Ch.
The empty PCI bus returns all ones at the requested width. There are
249 configuration address writes before VGA entry and four more on the
path to the boot menu.

| Configuration | Cold / alternate traced retirements | Data transfers per run | Terminal instruction |
|---|---:|---:|---|
| No VGA image | 324,871 / 324,873 | 186,977 | F000:0C47 HLT (missing-video error path) |
| Pinned VGA ROM | 607,374 / 607,376 | 369,457 | F000:0C47 HLT (no bootable device) |

The VGA run reads the entire 32 KiB image, accepts the checksum and
calls C000:0003. It emits both VGA and VBE identification strings to
port 0500h, installs C000:0147 in vector 10h, enters that handler
and writes 43 bytes to port 03C0h. Both traces match all 768 DAC bytes,
16,384 sequential 0720h stores at B8000h through BFFFEh, and mode 3
with 80 columns in the BIOS data area. The cursor path reaches a nested
INT 10h. The font loader writes 256 glyphs, each with 16 bytes at a
32-byte stride. All 4,096 writes match the source at C258Ah and the
expected offsets from A0000h. This checks memory transactions only.
The harness has no VGA plane logic or display output.

The test checks eight text rows, including attributes, as C000:0146
returns to F000:A209. The system BIOS then sets mode 3 again. The same
palette, clear and glyph checks run a second time. Firmware installs
INT 13h at F000:E3FE and selects master and slave on each of four IDE
channels. All eight probes see absent devices. The final text checks
cover the system BIOS build, options, F12 prompt and no-device message.
The traces exclude the terminal HLT, which the bench retires separately
and checks for a stable halt with post-instruction IP 0C48h.

The VGA path includes 55 HLT wakeups at F000:0869. The harness presents
vector 08h after four idle clocks at each halt. Each handler calls INT
1Ch, sends an EOI to port 20h and returns to F000:086A. The BIOS tick
count advances from 000C9569h to 000C95A0h. The directed wake test
also exercises vector 31h and checks that a masked request cannot wake
the CPU. Acknowledge timing is a test interface assumption. Interrupts
during normal execution and PIT scheduling are still open.

The oracle uses manual-derived INT entry, normalizes PUSHA order and
checks return IP against the saved stack word as detailed in the test plan.

### PC DOS disk path

The additional cold run with VGA and a read-only 21,411,840-byte
DOS disk matched 1,501,869 instruction retirements and 1,611,637 data
transactions. The local image SHA-256 was
`5f33e86c4609e0a48179fb3c9273f7843863254dad1aad78c1716b7e6a91d378`.

The BIOS issued IDENTIFY and read CHS 0/0/1. At 0000:7C00 the MBR
executed CLI and relocated 512 bytes to 0600h using F2 A5. The active
partition read via INT 13h selected CHS 0/1/1. The bench compared the
original and relocated MBR and all 512 volume bytes with the disk.
The volume loader compared both IBMBIO.COM and IBMDOS.COM names in
the root sector at LBA 100. It loaded 44 sectors from LBA 132 at
0070:0000. The harness verified all 22,528 bytes. The IBMBIO loader
then read the FAT, followed the cluster chain and replaced the original
entry code. At the second 0070:0000 entry the bench compared 22,033
bytes from offset 01EFh of the disk extent. The opcode changed from
CLI to a near jump to 0070:2AB8. The bench checked the original
INT 13h and INT 19h entries and their saved copies. DOS installed
0070:0F7A and 0070:18E0 respectively. It read the BIOS configuration,
made four serial and three printer BIOS calls and copied the 11-byte
diskette parameter table to 0000:0522. INT 12h returned 639 KiB and
DOS recorded segment 9FC0h. With the fixed 12-hour CMOS fixture,
INT 1Ah returned CX=0034h and DX=5600h with CF clear. The clock
routine exercised DIV BL. DOS wrote 26h and 00h to RTC registers
A and B. The BIOS read these values back and returned CX=1994h,
DX=1231h with CF clear from INT 1Ah function 04h. DOS checked the
BCD digits and converted them to decimal fields 19, 94, 12 and 31
at physical 2238h. The test fixture holds time and date fixed.

DOS wrote 5,478 days since January 1, 1980 to physical 2254h and 0CDAh.
The bench checks 15 years of 365 days plus four leap days minus one.
The INT 13h function 08h request for drive 80h entered 0070:0F7A and
called the saved handler at F000:E3FE. DOS saved and restored the
geometry result and returned via RETF 2 with SP restored to 0700h.
CX=6691h and DX=0301h encode one disk with 615 cylinders, four heads
and 17 sectors per track. DOS then set floppy fallback parameters of
40 cylinders, two heads and nine sectors per track.

DOS reread the MBR to physical 7E00h and the volume sector to 7C00h.
The bench compared both 512-byte buffers with the disk and checked
the type 04h partition spanning LBAs 17 through 41,751 inclusive.
The DOS entry matched the volume parameters including four sectors
per cluster, 512 root entries, 41,735 sectors and 41 sectors per FAT.
The original diskette parameter table at 7C2Bh was overwritten by
the volume read, so the bench checks the relocated copy against bytes
saved at relocation.

DOS followed the list from 0070:0482 to 0070:04D4, appended the drive
at 0070:1B5A and terminated it with FFFFh. It reread the MBR and
checked all four slots for an extended partition. The resident driver
requested 41 sectors at CHS 0/1/2. The bench compared all 20,992 bytes
at physical 9AA00h against the first FAT at LBAs 18 through 58.

The second root entry describes IBMDOS.COM (30,159 bytes). The bench
checked clusters 13 through 27 and the FFFFh end marker. DOS requested
60 sectors at CHS 2/2/7. All 30,720 bytes including cluster padding
matched LBAs 176 through 235 at physical 05B90h. The loader relocated
8,118 bytes from 03B90h to 9DC40h and returned to 9DC4:0942. A forward
REP MOVSW copied 40,960 bytes to 023A:0000, overlapping the source.
The bench rechecked the kernel against the disk at its new entry.

The far call through SS:[07F8h] entered 023A:0000. IBMDOS.COM jumped
to 023A:7211, switched stacks and installed INT 2Ah at 023A:7210.

The kernel issued 12 initialization requests through the device
strategy and interrupt routines. The bench checked the 26-byte
request header at 023A:0306, saved pointer, completion status 0100h
and SP restoration. The fifth request returned three block units and
a BIOS parameter block pointer array at 0070:18A4. DOS constructed
three 32-byte drive parameter blocks starting at 023A:75A6. Each
reported 512-byte sectors. The hard disk block specified four sectors
per cluster, 41 sectors per FAT, root sector 83 and first data sector
115 relative to the volume. The next offsets were 7440h, 7460h and FFFFh
before DOS moved the table. DOS installed INT 20h at 023A:143F and
INT 21h at 023A:1460. The bench checked the initial PSP at 0271:0000,
including its allocation limit, handle table pointer and interrupt
stubs, then compared all 256 bytes at 0983:0000. DOS resolved the
first inherited handle through the system file table at 023A:009E
to device 0070:016E. The child PSP recorded parent 0271h and a table
at 0983:0018 with three entries set to zero and 17 unused entries.
DOS created a final free memory control block at 0982:0000 with
963Dh paragraphs and returned to IBMBIO.COM at 9DC4:096F.
IBMBIO built three 81-byte current directory structures at 9DA3:0000.
The bench checked each root path, flags, drive parameter pointer and
trailing fields. A direct far CALL to 0070:1AA6 saved the old INT 2Fh
handler at 0070:18D8 and installed 0070:180C. DOS function 50h switched
the current PSP to 9DB4h. Function 25h installed INT 24h at 9DC4:1C09.
The dispatcher used a memory XCHG and an SS-relative near CALL.
The bench checked the scalar lock indication through stalled reads
and writes. External LOCK# and competing bus masters remain untested.

The FFFFh paragraph request failed with carry set, AX=8 and BX=963Dh.
The retry returned 0983h with carry clear and assigned the block at
0982h to PSP 9DB4h. DOS selected drive C with directory 9DA3:00A2,
returned '/' as the switch character and entered INT 21h AH=3Dh
with AL=0 and DS:DX pointing at `\CONFIG.SYS`. DOS reserved handle 3
in PSP 9DB4h for system file table slot 1 at 023A:00D3. INT 2Fh
AX=1123h chained through 0070:1AEC to 023A:172F and returned carry
set and AX=1. DOS continued with local lookup. The 15-byte media
check request for unit 2 specified F8h. The driver returned status
0102h and media state 1 (unchanged).
DOS requested one sector at volume offset 1. The bench compared all
512 bytes at 095B:0010 with disk LBA 18, the first FAT sector. The
build-BPB request returned 0070:1B60. DOS rebuilt the drive parameters
with 512-byte sectors, four sectors per cluster, 41 sectors per FAT,
root start 83 and first data sector 115.

DOS updated the C directory cluster from FFFFh to zero. The bench
checks the initial value at directory setup and the root value during
lookup. It also checks `CONFIG  SYS` at 023A:04E6 and `C:\CONFIG.SYS`
at 023A:0360. CALL BX dispatched to 023A:367A with DS:SI pointing
at the reserved file table entry. Twelve REPE CMPSW searches rejected
device names. The following far call returned AX=FFFFh with carry set.

The block driver read volume sector 83 via CHS 1/1/16. All 512 bytes
at 095B:0010 matched disk LBA 100. The system file table recorded
directory slot 3, starting cluster 0C7Ah, length 22 and position zero.
INT 21h returned AX=3 with carry clear. Seeking to the end returned
DX:AX=0000:0016h and rewinding returned zero. Both positions matched
the file table. The loader requested 22 bytes into 9DB1:0000 via
INT 21h function 3Fh.

Cluster 0C7Ah starts at volume sector 12883 (115 + 4 × (3194 − 2)).
The driver read CHS 189/2/15 and the bench compared the full sector
at 095B:0010 with disk LBA 12900. On return, carry was clear, AX and
the file position were both 22 and every byte at 9DB1:0000 matched
the sector prefix. The loader requested close of handle 3 via INT 21h
function 3Eh. DOS exchanged the file table reference count under
lock, released handle 3 and cleared the count. Close returned with
carry clear. The loader tokenized FILES=30 and BUFFERS=80 into ten
bytes. The parser decremented the remaining length at 9DC4:084Fh
twelve times and backed up the cursor twice using a CS override.
The bench checked zero bytes remaining, cursor 10, FILES=30 at
9DC4:0811h and BUFFERS=80 at 9DC4:080Fh. DOS reused the initial
PSP area for 25 additional file entries and linked 79 new buffers
back to the original buffer at 095Bh.

### DOS shell and Doom

COMMAND.COM entered at 14FC:0100 with DS, ES and SS equal to CS
and SP=FFFEh. The bench compared 49 full sectors against LBA 236
onward. AUTOEXEC.BAT printed `DOOM BOOT START` on VGA text row 6
and launched DOOM.EXE. The 121-sector load from LBA 3317 matched
RAM at 15F3:0000 before relocation. The loader transferred control
to 17B0:2372 with SS:SP=1714:0340 and PSP 15E3h. The 44-byte argument
string was ` -warp 1 1 -skill 2 -nosound -nomouse -nojoy`.

The real-mode startup code checked SMSW and used FNINIT, FNSTSW and
FNSTCW to detect the FPU. This exercises initialization and environment
access only. It toggled EFLAGS.ID and AC and ran CPUID. Intel 241430-004
pp. 25-73–74 supplies the target CPUID values in the reference model.
The bench checked signature 0517h and EDX=01BFh. These values describe
the target silicon. Several advertised features still lack execution RTL.
The disk fixture supplies 16 MiB of address space with A20 enabled.
CMOS 17h/18h and 30h/31h report 3C00h KiB above 1 MiB. The earlier
fixture returned zero at 30h/31h and the reference run printed DOS/16M
error 40 during startup. Port 92h is unmodeled. The extender continued through
its A20 probe under those conditions.

LGDT and LIDT installed tables at 167F0h and 15FF0h with limits 02FFh
and 07FFh. LMSW set CR0.PE. The far jump to 0018:0334 fetched from
185E4h. SS, DS and ES loaded selector 0020h with base 15F30h. LLDT
loaded selector 0068h. After POPA and RET the extender jumped to
0070:5401 and issued INT 31h with AX=0006h and BX=0070h.

Unicorn delegates software interrupt entry to a hook. The protected
hook uses Intel 241430-004's same-privilege procedure for a 32-bit
interrupt gate targeting the current code segment. The bench checked
the IDT and GDT reads and dword pushes of EFLAGS, CS and return EIP.
Unicorn resumed at 0070:448E. The handler saved registers, tested the
stack width with LAR and BT, and dispatched the selector lookup.
DS=0008h mapped the first 160 bytes of the GDT. The handler read 9Bh
from the access byte of selector 0070h. POP ES loaded the short segment
0050h for a byte lookup. The handler placed the base in the saved ECX
and EDX slots and restored DS and ES. POPAD skipped the saved ESP slot.
IRETD returned to 0070:540B with SP=1544h, CX:DX=0001:FFC0 and carry clear.

The next INT 31h requested function 0007h for selector 0060h. The handler
updated its descriptor using one word and two byte stores. The bench
checked both descriptor halves at 16850h and 16854h, the restored stack
pointer and carry clear.

The extender loaded DS=0060h and built 17 entries spaced 28 bytes
apart starting at 241A5h. The bench checks the entry offsets, code
selector and vector numbers. After reloading FS and GS, the extender
read CR0 and cleared PE with MOV CR0,EAX. The far transfer to
182B:28AB reloaded CS. The extender restored SS, DS and the real-mode
interrupt table and returned to 182B:01E7. The directed mode test reads
the same DS offset before and after a real-mode DS reload to distinguish
the inherited descriptor base from the selector-derived base.

INT 15h returned AX=3C00h with carry clear. DOS/16M used repeated
protected-mode entries to copy test data into and out of extended RAM.
It wrote A5h, 0Fh, F0h and 5Ah at 00FFFFF0h and read all four bytes back.
The disk trace includes 2,015 executions of MOV EAX,CR0 at 0018:287F.
The second and third pairs of DPMI calls used SP=152Ch and SP=14CEh.
The bench checks each
return against the stack pointer captured at its own INT 31h.

After BP-relative loads of DS and ES, RETF at 0018:0DD4 read the
return address 0018:1996 from the protected stack at 1744Eh.
The oracle now leaves protected RETF to Unicorn and restricts its
SS shifted left by four workaround to real mode. An indirect far jump
through DS:[0AF2h] transferred control to 0070:3E5E. The extender
loaded selector 0038h into ES, read words at 00100000h and 00100002h
and copied 00010038h from SS:1504h to ES:00100000h using MOVSD.
It rewrote selector 0060h with base 00015F30h and access byte 92h.
LES BX,[BP-4] at 0070:228C read both pointer words and both GDT
dwords, then changed the high dword at 16854h from 9201h to 9301h.
The following ADD and ADC left 000EFFC8h at 15FD4h. After ROR BX,4
and two locked exchanges around a reload of SS, the extender returned
to real mode. SHL word [BP-0Ah],4 at 182B:56F6 read 0007h at
1746Ah and wrote 0070h. In protected mode, selector 0068h now
describes an LDT at 00100010h with limit 02FFh. REP STOSW cleared
383 words and STOSB cleared the next byte through 0010030Eh.
Back in real mode, the loop at 182B:27A4 shifts the DX:AX pair
using SAR DX,1 and RCR AX,1. The real-mode loop runs 396 iterations.
The separate `tb/run_word_shifts.sh` regression checks the decoder
and compares 4,750 retirements with Unicorn and an independent flag model.

DOS/16M loaded a GDT at 00100010h. POP ES at 0018:66EF loaded
selector 0008h, read the descriptor at 00100018h and changed its high
dword from 9210h to 9310h. A later MOV ES,BX loaded that same descriptor
with limit 02FFh. At 182B:32DA a word ADD changed F2A4h to F2D4h
at physical 1710Ah. ADC left the high word at 1710Ch zero.
At 0018:126A the SS override comparison read 0001h from 17406h.
The branch after CLI fell through to STI. DOS/16M then compared a
stack local with 0080h, tested a byte through ES and executed 80
word subtractions at physical 19E51h. The word_sub fixture checks
signed overflow in both directions without modifying BP.

At 0018:1ACF (physical 19D7Fh), PUSH word ES:[BX] read 006Fh from
100060h and wrote it to 173FCh. CALL saved 1AD5h at 173FAh. The
helper at 0018:11DD read its argument through SS:[BX+2], added 10h,
rotated through carry, shifted right and returned to 0018:1AD5 with
AX=0007h and SP=14CCh.

The eight standalone tests from PR #463 cover the helper, wrapping SP,
ES and stack limits, SS loads, CALL, RET and an unsupported prefix.
The two successful paths each checked 14 retirements and five transfers.
The six negative cases stopped before issuing a test transfer.

DOS/16M executed ADD AX,BX and ADC DX,CX in protected mode. The
protected_carry fixture checks both carry inputs and signed overflow.
The shift loop at 1AA54h ran eight more times under selector 0018h.
The disk bench now admits code fetches in the 512-byte regions 112h
and 113h used by the extended memory routines.

At 0018:143B, OR AL,01h changed AX from 0010h to 0011h. LMSW AX
retained PE. RET read 1BEDh at 17406h and restored SP to 14D8h.
The following CALL, PUSH CS and CALL saved 1BF0h, 0018h and 11C5h
and entered 0018:0D80. The PR #465 regression checked 39 retirements
and five transfers in its main case. It also checked stops for PUSH CS
across the stack limit, memory LMSW and an unsupported CPL3 transfer.

The first extended replay diverged on the FLAGS write at physical
17410h for INT 21h at 15F3:0B56. Four SHL CX,1 instructions left
AF undefined. The RTL retained AF and saved 0A96h, while Unicorn
saved 0A86h. The model now clears AF on nonzero word shifts. This
is a deterministic choice for replay. The shift_flags fixture seeds
AF, checks that SHL by 32 preserves it, then compares the full saved
FLAGS after SHL by one.

After the DOS resize call (INT 21h, AH=4Ah), REP MOVSW at physical
16ABBh copied 6A78h words backward from DS=182Bh to ES=1A2Ch.
Execution continued in the relocated code. The bench admits the
additional 512-byte code regions identified in the reference archive.
After the 15-sector read at CHS 50/2/5, the extender requested two
more 16-sector reads at CHS 50/3/3 and 51/0/2. The ATA task-file writes
in the trace confirmed these counts before the bench totals were updated.

With #467 the RTL executed ADD [BP+6],SI at 0018:3AD8, changing
0080h to 00B0h at 1741Ch. The following ADD and SUB produced 23B0h
at 17100h and zero at 1741Eh. With #468 four single MOVSW instructions
at 0018:345F copied eight bytes from 100090h to 17114h.

The [confirmation tool](../tb/README_confirm_replay.md) from #469
found the first unsupported instruction at index 1423349 in the
1,501,890-row archive. A second run passed all disk checks on the exact
prefix, advancing the checkpoint by 447 instructions and 355 transfers.
The Batch 5 stop was 0018:35F0 (physical 1D8B0h), before
`MOV byte ptr ES:[BX],01h` (26 C6 07 01). The reference writes 01h
at 104020h. This write was outside the Batch 5 prefix.
A fresh oracle run matched the exported trace, ordered memory log and
both ROM hex files byte for byte.

All seven protected arithmetic cases, thirteen single-copy cases and
twelve confirmation-tool tests passed. The scalar run passed 68 fixtures
with VGA. The protected SS comparison, memory PUSH, OR/LMSW and existing
formal regressions also passed.

For #470, a separate sensitivity test suppressed decoder valid for
ModR/M 0Fh in a temporary RTL copy and fixed the instruction to
`01 0F` (ADD [BX],CX). The original assertions passed despite the
missing packet. Requiring completion at cycle 12 under the fixed
input and stall schedule caught the fault. The production decoder
passed the stronger assertions.

Batch 6 added 19 immediate ES store cases (#472) and six protected
TEST cases (#471). The existing scalar TEST paths handled both Doom
branches. The memory TEST read 05h at 1711Bh and took JZ. The word
TEST of SI against 000Fh fell through.

The [archive window](../tb/README_archive_window.md) from #473 captured
1,024 instructions starting at index 1423349 while recording 1,501,890
rows. Both ROM files, the trace and the memory log matched the previous
archive byte for byte. Joining the window to the replay identified
`8E 46 08` (MOV ES,[BP+8]) at index 1423407. The first run stopped
after reading the selector and descriptor, so the exact-prefix checker
correctly rejected the additional operand read. This intermediate stop
was never used as a checkpoint.

The descriptor at 100090h was present writable data with DPL 3. For the
supported CPL 0 and RPL 0 case, DS and ES can load this descriptor.
The MOVSW regression now exercises nonzero data DPLs, the accessed-bit
writeback and rejection of a DPL 3 stack.

The [immediate packet proof](../formal/p5_imm_packet_proof.md) from
#474 exposed overfetch on unimplemented F6/F7 forms. The decoder now
stops after their ModR/M and displacement bytes without consuming a
spurious immediate. All ten 22-step proof profiles and nine coverage
cases passed. Both deliberate decoder faults produced counterexamples.

After these fixes, the exact disk replay advanced by 13,520 retirements
and 65,068 transfers. The RTL loaded ES=0080h, changed the descriptor
high dword at 100094h from F210h to F310h and continued past the copy.
The Batch 6 stop was 0018:3697 (physical 1D957h) at
`ADD word ptr [BP-18h],08h` (83 46 E8 08). The reference reads 0080h
at 17456h and writes 0088h. Batch 7 verified both accesses.

### Batch 7 protected arithmetic and DOS interrupt

With #475 the ADD at 1D957h updated the stack word before CMP and JA.
The next two stops were SUB CX,1 at 0070:3F82 and DEC word ptr
[BP-1Eh] at 0018:374F. Enabling the existing register SUB and memory
DEC paths let the loop finish. The DEC changed 0000h to FFFFh at
17450h, preserving CF. Directed cases cover signed immediates, carry
preservation, overflow and DS/SS limit stops.

With #476 the two LEAs at 1BD57h and 1BD5Bh computed offsets 14D4h
and 14DCh without reading operand memory. The three following stack
writes stored 14D4h, 14DCh and 14DCh. The replay entered the INT 21h
handler and executed SUB SP,6. The exact prefix stopped at 0070:0CA1
(physical 22C71h) before PUSHA, opcode 60h. Its eight stack writes
are outside this verified prefix. This advances the checkpoint by
65,000 retirements and 218,082 transfers. Gameplay remains unverified.

### Protected 16-bit PUSHA and POPA

The RTL now admits 16-bit PUSHA (60h) in protected mode. It reuses the
real-mode stack sequence: eight word stores through the SS base, AX
first at SP-2 and DI last at SP-16, with SP published at the last
store. 16-bit POPA was already admitted. Both now stop precisely,
before any transfer, when the 16-byte frame would wrap the 64 KiB
stack: PUSHA with SP below 10h and POPA with SP above FFF0h. Intel
241430-004 lists #SS for a frame outside the stack limit. The exact
Pentium behavior on a wrapping 16-bit SP is not modeled, so the RTL
stops instead of guessing. Unicorn does not fault here, so the wrap
stops are checked against this assumption only.

`tb/run_protected_pusha.sh` builds four Unicorn fixtures. The handler
case places selector 0018h code at base 21FD0h, so its PUSHA sits at
the replay stop address 22C71h after SUB SP,6. It runs three PUSHA and
four POPA frames, including odd SP, SP=0010h and POPA at SP=FFF0h,
under stalled transfers. The bench compares every address, direction
and stored word with the documented order, checks that no register
changes before retirement and compares all 16 register halves and
FLAGS with Unicorn. The real case repeats the sequence in real mode.
Register values are synthetic. The disk replay was not rerun for
this change because the PC DOS image was not available, so the next
unsupported Doom instruction is still unknown.

Removing 60h from the admitted list made the handler case stop at
22C71h. Removing either wrap check made its case retire instead of
stopping.

The extended 1,700,000-row reference contains 1,848,227 transfers.
Its first 1,501,890 instruction rows, corresponding memory log and
ROM images matched the prior archive. A fresh default run also matched
the exported 1,501,869-row prefix, memory log and both ROM images byte
for byte. The fetch check includes the
additional 512-byte regions visited by that reference. The final
68 firmware cases, 12 arithmetic cases and four LEA cases passed.

The standalone SS comparison tests from PR #460 checked 22 retirements
each and stopped precisely on a word crossing the segment limit and
an unsupported form. The seven window tests cover repeated PCs,
interrupt entry, stop reasons and counting only committed REP INSW
writes. With the previous disk checkpoint at 1951Ah, the updated
oracle reproduced the prior trace, memory log and ROM byte for byte.

The word_carry fixture uses a low word of FFF0h and a high word of
7FFFh. Adding 30h propagates carry to the high word and sets OF on
the ADC. The fixture also checks negative immediates and displacements.

The [window command](../README.md#inspect-a-reference-trace-window) from PR #462 followed INT 21h
at 0018:272A after 1,501,867 instructions. The hook read IDT entry
160F8h and code descriptor 100080h. It saved EFLAGS 202h, CS 18h
and return EIP 272Ch before continuing at 0070:0C9E. The Batch 7 RTL replay matched
these reads, stack writes and transfer of control.

The cross_gate fixture changes the INT 31h target to 0018:0140
(base F0100h) and checks IRETD back to 0008:0210 (base F0000h).
The bench compares the descriptor reads, stack frame, CS:IP and next
instruction fetch against the oracle. Six standalone Python tests
exercise the protected interrupt reference model from PR #457.

The protected fixture independently exercises the same-ring gate
and nonzero stack base through IRETD. It returns with RETF imm16 to a
different code base and jumps back through a memory pointer. It checks
ROR counts 1, 4, 16 and 32 and loads the same descriptor twice with LES.
Only the first load writes the accessed bit. The fixture copies a dword
to 1 MiB and reads it back as two indexed words.
A second fixture reads a byte at the inclusive
DS limit and checks that a crossing word stops without a memory request.
Two further cases stop before the first transfer when the last selector
byte of an LES pointer exceeds DS or a MOVSD destination at FFFFFFFEh
would cross the 4 GiB limit.
Unsupported descriptor forms stop the model. Privilege transitions,
architectural fault delivery and paging remain open.

The directed far CALL and RETF test starts at SP=0000h. At SP=0002h
Unicorn 2.1.4 returned to segment zero despite a saved F000h segment
at offset zero. The bounded CALL properties include that SP value.
The RETF crossing of offset zero remains unverified by Unicorn.

The primary master accepted one IDENTIFY and 54 CHS read commands.
These delivered 607 blocks including IDENTIFY, or 155,392 PIO words.
The [ATA audit](../tb/README_ata_replay.md) from #477 accounted for nine
additional 16-sector reads. The final one began at CHS 53/0/10. The
BIOS uses E0h for IDENTIFY, which requires no sector address. The audit
now accepts this selection and retains the device register on reset.
The bench independently checked transfer counts and data.
The read-only fixture accepts consecutive sectors across track boundaries.
Three Python ATA tests cover crossing a cylinder, reading the last sector
and rejecting invalid coordinates or out-of-range transfers. The disk test
uses the firmware option to skip the F12 delay.

The testbench supplies I/O and data RAM. Full POST, unified external
bus arbitration, data cache, dual issue and silicon timing remain open.
The bounded properties cover bus and decoder control, not execution.
The DOS command prompt, Doom gameplay and usable Windows 3.1 and
Windows 95 desktops remain unverified.

### Reusable disk replay

The [archive and export workflow](../README.md#reuse-a-long-reference-run)
from PR #464 recorded 1,501,890 reference retirements and 1,611,659
memory transfers. The trace, memory log and both ROM hex files matched
the earlier extended reference run byte for byte. Exporting 1,396,659
rows took 5.9 seconds locally, excluding recording and RTL simulation.
All four exported files matched the ebc9034 baseline. Verilator replay
passed with 1,241,451 transfers and the expected stop at 19D7Fh.
The remaining reference rows extend beyond verified RTL execution.

Eleven replay tests passed, including rejection of inconsistent PCs
and an archive ending with an interrupt immediately after HLT. The
seven window tests, six interrupt tests and three ATA tests also passed.

### Replay diagnostics

The 1,422,902-row disk fixture passed against the instrumented scalar
bench. Running the same build against the longer archive deliberately
triggered the first unsupported instruction. The [diagnostic tool](../tb/README_replay_diagnostics.md)
selected index 1422902 from the Verilator log. Both PCs and opcode
matched. The log showed retire low and unsupported high. A fresh
Unicorn window confirmed bytes 01 76 06 and the reference read and
write at 1741Ch. All 14 diagnostic tests and the 27 existing Python
tests passed. This instrumentation leaves CPU behavior unchanged.

### Rebuilt disk and generic protected ModR/M forms

The original disk image was not available. `tb/prepare_doom_disk.py`
rebuilds an equivalent image from the PCjs PC DOS 3.30 disk
(`PCDOS330-WIN310-VGA.json`, SHA-256 `5eecfba3…`) and `doom19s.zip`
(SHA-256 `cacf0142…`). It keeps the MBR, boot sector, IBMBIO.COM,
IBMDOS.COM and COMMAND.COM in place. DOOM.EXE starts at cluster 798,
so its load image begins at LBA 3317. DOOM1.WAD follows, and the
22-byte CONFIG.SYS lands in root slot 3 at LBA 12900. The local result
had SHA-256 `d002bdfd…`. The default Unicorn run stopped at the same
PUSHA (22C71h) after 1,501,427 retirements instead of 1,501,869. The
442-row difference is consistent with a different AUTOEXEC.BAT and
root directory. The cause was not traced.
All bench disk checks passed on this image.

A 3,000,000-row reference (3,494,456 transfers) ran to its budget. The
confirmed replay first passed the PUSHA and stopped 14 instructions
later on SUB DI,0180h. Instead of enabling one form at a time, these
changes cover classes of instructions:

- **Register ModR/M forms.** ALU, group 1, TEST, XCHG, MOV, shifts,
  group 3 and INC/DEC with a register operand use the real-mode path
  at CPL0. Accumulator immediates, CBW/CWD, LAHF/SAHF, the decimal
  adjusts and the flag operations are also admitted.
- **Memory ModR/M forms.** The same opcodes with a memory operand use
  the cached DS or SS base. Each byte of the operand must lie within
  the DS limit, the 64 KiB SS limit or the ES limit. Otherwise the RTL
  stops before any access.
- **Segment overrides.** For those forms, the decoder removes an ES, SS
  or DS override when the unprefixed form is implemented. It passes the
  segment to the address unit. The PC, length and reported first byte
  still describe the raw packet. Forms whose unprefixed version is not
  implemented keep their dedicated prefixed paths. CS overrides keep
  their earlier admission. Decode length moved to `p5_decode_length.sv`,
  which is instantiated for the raw and stripped views.
- **Segment loads.** MOV DS/ES/SS from memory accepts CS, SS and ES
  overrides. LES/LDS accept overrides. DS and ES accept a null selector
  without a descriptor read and readable code segments. A later DS or ES
  reference through a null selector stops. So does a ModR/M store through
  a code segment, before any access. ASSUMPTION: for other forms, the
  code-segment store check stops at the write.
- **Other instructions.** The RTL now supports 32-bit PUSH CS (66 0E,
  zero-extended dword, matching Unicorn) and single MOVSD with 16-bit
  addressing (66 A5).

The rebuilt-disk replay then matched 1,505,350 retirements. It stopped
on IRETD (66 CF) at 0018:028E, physical 1A54Eh. Its target is selector
0080h, with base 104820h, limit 5E3Fh and access byte 9Ah, which is not
yet accessed. The RTL only accepts pre-accessed code descriptors with a
64 KiB limit. The bench's ATA totals are written for the PUSHA
checkpoint, so `confirm_replay.py` rejects an exact replay of this
longer prefix (the trace ends before the IRETD frame reads). This
advances the replay by 3,923 retirements. Doom's 32-bit flat code is
not reached.

`tb/run_protected_modrm.sh` draws 300 seeded random instructions over
these opcodes, ModR/M modes and overrides. It runs them after protected
mode setup with DS limit 0FFFh, ES limit 7FFFh and SS limit FFFFh, and
uses a null DS or a code-segment DS in one sixth of the cases each.
Unicorn supplies each transfer and the final registers. FLAGS are
compared under the defined-flag mask. The bench requires a precise stop
when the reference model violates a limit, null selector or read-only
rule. With the default seed, 136 forms retired with exact transfers and
state, 102 stopped as required and 62 decoder-rejected forms stopped
precisely. Replacing the ES limit with FFFFh, or offsetting the ES
base by two, made the bench fail.

The earlier boundary scenarios that stopped on forms now admitted were
moved to forms still outside the subset: SBB and XOR memory immediates,
SBB m8, LSL, NEG m16, IDIV r8, SS: DIV m8 and REP MOVSD. The 68 firmware
and directed cases with and without VGA, all protected benches, the
word shift suite, 70 Python tests, all four proof scripts and synthesis
(0 problems) passed. The decode length whitelist proof now also allows
ES, SS and DS overrides on word immediate forms.

### General 32-bit core runs Doom E1M1

`p5_core` replaces the per-instruction admission of `p5_scalar` with a
general IA-32 integer core (see [spec](../spec/spec.md#general-core-p5_core)).
Results with the rebuilt disk image, Verilator 5.055 and Unicorn 2.1.4:

- An 8,000,000-row reference without timer replayed with no mismatch,
  including the first 1.3M instructions of DOS/4GW's 32-bit code.
- A 150,000,000-row reference recorded with `--timer` (1,828 IRQ0
  deliveries, 78,772,959 transfers, 124 minutes) replayed with no mismatch
  in 37 minutes. Every row compared PC, next PC, opcode, ordered memory
  transfers, I/O, CS:EIP, all general registers, DS/ES/SS and FLAGS under
  the defined-flag mask. The bench captured 126 VGA page flips; the last
  show E1M1 with the status bar (ammo 50, health 100%).
- 20 seeds of the randomized flat 32-bit fixture (`test_core32.py`, about
  2,200 retirements each) passed. It found word SHLD/SHRD with counts above
  16 and byte/word RCL errors, which were fixed.
- `p5_core` lints clean with `-Wall` and synthesizes with Yosys to the
  fine stage with 0 check problems (6,903 cells before mapping).

An earlier 100M timer run ended with a DOS/4GW double fault. The cause was
the reference timer model: the 8259A in-service register always read zero
when polled, so DOS stopped issuing EOIs and IRQ0 stopped after six ticks.
The RTL reproduced that run exactly. The oracle now answers IRR, ISR and
mask reads, accepts specific EOIs, and alternates VGA input status 1.

Limits: the timer is a deterministic model (8 instructions per PIT clock),
not cycle timing. Keyboard, mouse and sound are absent, so no gameplay
input is verified. Paging, VM86, CPL other than 0, task switches,
exceptions and x87 arithmetic are not implemented; each stops the core.
Doom 1.9 does not use them on this path. The Pentium's dual issue, branch
prediction and data cache are not modeled.

### Source audit of the general core

A read of `p5_core` against Intel 241430-004 found and fixed defects in
fetch faults, undefined encodings, interrupt shadows, task switches, signed
bit offsets and decimal adjust. The
[failure note](../../../../failure_notes/2026-12-22-intel-p5-core-audit.md)
lists them. The "Limits" paragraph above describes the core as it was at that
milestone; the [specification](../spec/spec.md#general-core-p5_core) lists
the current scope.

`scripts/run_core.sh` on the audited RTL: lint clean, 73 directed checks,
22 randomized fixture seeds, 20,000 FPU vectors and 4,000 transcendental
vectors, all passing. The scalar suite without a disk, the directed
protected-mode benches, the unit tests, the fetch benches and the four
default formal proofs also pass.

### Pentium features

The core now has the U and V pipes, branch prediction, split caches with the
MESI protocol, the P5 bus, the system features and full x87 exceptions listed
in the [specification](../spec/spec.md#general-core-p5_core). Results of
`scripts/run_core.sh`, 2026-12-22, Verilator 5.055, Unicorn 2.1.4:

| Check | Expected values from | Result |
|---|---|---|
| Lint `-Wall`, without and with APIC | | clean |
| 9 directed programs: arch, events, debug, vm, fpu, fpuirq, cache, tlb, apic (73, 68, 88, 199, 70, 4, 21, 22, 99 checks), each in 2 or 3 bus modes | Intel manuals | pass |
| 30 randomized fixtures, each in 6 cache and bus modes, 2 of them with a second bus master | Unicorn | pass |
| x87, 12,000 recorded vectors | Intel processor | pass |
| x87 with `FP_REF = 1`, 24,000 vectors | Unicorn | pass |

A separate run compared 240,000 fresh x87 vectors with the host processor
without a mismatch. Transcendental results may differ by two units in the last
place there; everything else must be equal.

Of 13 deliberate errors in the snoop, HOLD, fill and self-modifying-code logic,
the randomized fixtures with `+snoop` detected 12. The one missed grants HOLD
only when no request waits, which delays HLDA but does not break a program.

PC DOS and Doom startup, 8,000,000 instructions with a timer: no mismatch in PC,
registers, flags, memory and I/O. The core took 48.8 million clocks, issued
1.49 million pairs and mispredicted 10% of 1.52 million near branches.

Quake startup, 20,000,000 instructions, with paging, ring 3, the task switches of
CWSDPMI and 68,881 x87 state checks: no mismatch, in 63.2 million clocks.

Quake to its first 3D frames: 17 windows, 92,000,000 instructions in total, no
mismatch in PC, registers, flags, memory, I/O and 11,663,939 x87 states, with
175 timer interrupts. The core took 415 million clocks, issued
20.5 million pairs and mispredicted 11% of 16.6 million near branches.

![Start map of Quake drawn by the RTL](assets/quake_first_frame.png)

- Each window starts from a checkpoint made by the oracle's fast-forward, not
  from the end of the previous window, so this is not one continuous RTL run.
- The windows start every 4 million instructions from 20 to 80 million, and the
  last runs 28 million from 84 million. Half of the shorter ones used
  write-through caching and random BOFF#.
- The picture is the end of the last window. The display started blank there
  (`+blank`), so the core wrote every pixel. The palette, the loaded map and
  Quake's other data came with the checkpoint.
- The oracle's fast-forward checks against its own exact path only on generated
  programs (`tb/test_checkpoint.py`), not on Quake itself.

Interrupts inside x87 instructions hung the shared 386/486 core in Quake (see
`failure_notes/2026-12-22-i386-x87-store-interrupt-deadlock.md`). This core does
not have that defect: it accepts an interrupt only between instructions, and an
ESC instruction changes TOP and retires in the same clock. The `fpuirq` program
now tests this with about 150 interrupts at random clocks. It passed with 40
seeds in three bus modes, and failed on a mutant that restarts a completed store.

Synthesis: all 16 modules reach the fine stage of Yosys 0.71 with 0 problems and
no latches (`scripts/run_synth.sh`, 11 minutes). No timing or area target was
checked. AAM uses a single-clock divider, which would limit the clock.
The script needs the slang frontend of Yosys, which the project's Docker image
does not have; there it stops with a message.

`scripts/run_scalar.sh`, for the older `p5_scalar` core, passes without a disk and
fails with the rebuilt one: the archive ends at a PUSHA that this core has since
learned to execute (step 1,501,427, PC 22C71h). The same failure occurs on the
commit before this work.

### Protection audit

An external audit ([issue #602](https://github.com/hevangel/ai_hw_engineer/issues/602))
found four defects, now fixed:

- Far CALL, RET, IRET and call gates used the ring-3 stack with supervisor rights.
- A task switch ignored the granularity bit of the new LDT.
- Code could run past offset FFFFh in virtual-8086 and real mode.
- A task switch did not load VIF and VIP.

`../../i486_reference/scripts/run_privilege.sh p5` now runs in `run_all.sh`. All
311 cases match: 172 32-bit, 30 debug and x87, 78 16-bit and 31 Pentium cases.
[Failure note](../../../../failure_notes/2026-12-23-protection-audit.md)

### FPU pipeline

2026-12-24. The common x87 instructions run through the pipeline of the
[specification](../spec/spec.md#fpu-pipeline); before, `p5_fpu` took them one at a
time through the sequencer, about 9 clocks for an FADD.

| Check | Expected values from | Result |
|---|---|---|
| `fpclk`: clocks of 33 sequences | Intel 241430-004 appendix F, 241428-003 sec. 3.6 | exact |
| 12,000 recorded vectors, 5,069 of them through the pipeline | Intel processor | pass |
| 20,000 vectors, 3,846 of them through the pipeline | Unicorn | pass |
| `x87pipe`: 1.2 million random instructions at full rate, 58,214 paired FXCH | sequential path of `p5_fpu` | pass |
| `fpipe`: 8 hot-loop programs, 6 cache and bus modes | Unicorn | pass |
| `p5_fpu_pipe.sby`: map, write ports, write order, unsafe hold | induction, any data | proven; all covers reached |
| `run_core.sh`, all jobs | | pass |
| Quake, 112 million instructions (below) | Unicorn | pass |

Quake was replayed again with new recordings of the same 17 windows and the
startup: no mismatch in PC, registers, flags, memory, I/O and x87 state.

| Quake window | Clocks before | Clocks now | Change |
|---|---|---|---|
| First 3D frames, 28 million instructions from 84 million | 113,483,975 | 61,919,496 | -45% |
| From 80 million | 10,648,447 | 6,782,003 | -36% |
| From 76 million | 14,396,699 | 11,642,390 | -19% |
| From 68 million | 17,318,558 | 9,860,963 | -43% |
| From 36 million | 23,240,161 | 18,232,086 | -22% |
| Without x87 (20, 24, 28 million) | | | identical |

In the 3D frames 4.9 million x87 instructions used the pipeline and 1.2 million
FXCH paired.

While the pipeline is busy its status is not final, so the replay bench
compares the x87 state whenever the FPU is idle. In that window it compared
1.5 million states directly; the results of another 5.1 million instructions
were compared with a later state. Stored values and FNSTSW are compared at once.

Of 16 deliberate errors in bypasses, stalls, the unsafe hold, FXCH and the stack,
`x87pipe` detected 15. The first version missed three about
unmasked exceptions, so it now also checks that the instruction behind
one is refused. The last, a wrong divider length, is invisible there because both
units divide the same way; the Intel vectors detect it.

The work also corrected the instruction pointer after FNOP and FNSTSW AX
([failure note](../../../../failure_notes/2026-12-24-p5-fip-fnop-fnstsw.md)).

All 16 modules synthesize with 0 problems. E holds a cache read, the format conversion and
the operand checks, and WF normalizes and rounds in one clock. The critical path
was not measured.

### Limits

The model is not cycle-accurate. The specification lists the timing
differences and the absent test features. The local APIC was tested with one
processor and a message agent in the bench, not with a second processor. The
protection cases are independent of the author of the RTL. The tests of the other
system features were written from the manuals by that author.

## Bus arbitration (2026-12-27, issue #623)

`LOCK#` now stays low from the locked read to the end of the locked write, and only the
write-back of a snooped line can come between them. Updates of Accessed, Dirty and Busy
bits are one locked read and write.

| Check | Result |
| --- | --- |
| `../../i486_reference/scripts/run_arbitration.sh p5` | 23 of 23 runs pass. Before: 8 of the first 20 failed, one with a lost `LOCK INC` |
| `scripts/run_core.sh` | all jobs pass |
| `../../i486_reference/scripts/run_privilege.sh p5` | pass |
| Lint and synthesis of the 16 modules | pass |

The replay bench compares transfers with a QEMU log, which has one descriptor write and no
second read. `tb/tb_replay.sv` accepts the locked read and the one-byte write in its place.

HOLD is now acknowledged while BOFF# is low, and a snoop that hits a line already being
written back causes no second write-back (findings 9 and 10). The two `+pins` runs check
both. On the RTL before this change they saw 278 and 314 second write-backs, and HLDA
came late about 2000 times in each. `p5_biu` and `p5_dcache` synthesize again.

Open limits:

- The operating-system and game runs were not repeated.

See the [failure note](../../../../failure_notes/2026-12-27-x86-second-bus-master.md).
