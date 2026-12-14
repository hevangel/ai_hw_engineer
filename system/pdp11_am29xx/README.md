# DEC PDP-11/20 (KA11) — Am29xx bit-slice reconstruction

**PDP-11/20 delivered: April 1970** ("April: The PDP-11/20, the first of
DIGITAL's 16-bit family of machines, is delivered", DEC 16-bit timeline
hosted by the Computer History Museum,
[16-bit.htm](https://archive.computerhistory.org/resources/text/DEC/dec.digital_(DEC)_timeline_1957-1997.102630354/16-bit.htm)).
The 11/20 introduced the PDP-11 architecture: eight general registers with
the PC and stack pointer among them, eight addressing modes usable with
every operand, byte addressing, and devices addressed as memory on the
asynchronous UNIBUS.

This system rebuilds the KA11 processor on **four AMD Am2901 four-bit slices
and one Am2910 microsequencer**, the chip set of the PDP-1, PDP-7, PDP-8 and
PDP-10 reconstructions next door. The 16-bit word is exactly four slices
wide. Every add, subtract, logical operation, shift and address calculation
goes through the slice ALU; the Am2910 sequences a 194-word, 87-bit control
store, entered through four mapping PROMs (opcode, special group, source mode,
destination mode). The PSW, instruction register, memory address register,
condition-code logic, trap requests and devices are glue logic.

The original was built from DEC modules before the Am2900 family existed.
Nothing here claims electrical or timing fidelity to the 1970 machine; the
behavioural reference is SIMH's `PDP11` with `set cpu 11/20`, except where
DEC's own diagnostic shows the hardware differs (see the assumption ledger
in [the specification](spec/spec.md)).

## Status

| Area | State |
| --- | --- |
| Instruction set (11/20: double and single operand, byte and word, branches, JMP/JSR/RTS, EMT/TRAP/BPT/IOT, RTI, HALT/WAIT/RESET, CC operators, SWAB) | microcoded; identical to SIMH instruction by instruction, PSW included |
| Addressing modes | all eight, source and destination, byte and word, PC and SP special cases |
| Traps | odd address, bus timeout, reserved instruction (incl. SOB, SXT, XOR, MARK, RTT, EIS, FIS), floating-point (FIS, 244), yellow-zone stack limit, T bit |
| Real software | DEC MAINDEC-11-DCQKC instruction exerciser runs error-free and identifies the CPU as an 11/20 (and, built as DEC wrote it, as an 11/40 on the 11/40 build); **First Edition UNIX (1972) boots from the TUHS restoration disk images and its C compiler builds and runs "hello, world"** |
| Console teletype (KL11) | output and keyboard interrupts, SIMH's 100-count output time |
| Line clock (KW11-L) | BR6 interrupts from a host tick |
| Line printer (LP11) | CSR and buffer, SIMH's timing (CR, LF, FF 100 counts), interrupts; printed output identical to SIMH's (bench `--lpt FILE`) |
| Paper tape (PC11) | reader and punch with interrupts; DEC's Absolute Loader loads the CQKC tape identically to SIMH |
| KE11-A arithmetic element | multiply, divide, normalize, shifts, stepping one bit at a time through one 17-bit adder as the 1970 unit did (divide up to 21 cycles, multiply 16, shifts up to 33), holding the processor meanwhile; results as SIMH `pdp11_ke.c` |
| Disks (RF11, RK11) | RF11 with two RS11 platters and RK11 with an RK05, NPR transfers (the processor is held during a burst), SIMH's seek and rotational timing |
| DC11 | eight lines with modem control; terminals on the bench's line ports: UNIX login on line 0 next to the console, transcripts identical to SIMH's |
| DECtape (TC11, TU56) | units 0 and 1: search, read, write, read all, write all both ways, errors, SIMH's motion and timing through counters and a serial divider, NPR data; a directed test matches SIMH instruction by instruction with both tape images identical, and UNIX's `tap` writes, lists and extracts files on a blank tape exactly as on SIMH |
| Verilator lint | clean (`-Wall`, documented waivers) |
| Synthesis | 60,511 cells (TC11 30,077; disks 7,575; DC11 5,993; KT11-D 4,081; KE11-A 1,656), 288 latch bits (the four slices' A/B latches), 2,901 flip-flops, Yosys 0.33, memory as a stub |
| Web front panel | lamps (address, data, IR, PSW), 16 switches, HALT/ENABLE, LOAD ADDR, EXAM, DEP, CONT, START, single instruction, teletype, microcycle waveform, instruction trace |
| PDP-11/40 build (option) | the 11/40's instruction set (SOB, SXT, XOR, MARK, RTT, MFPI/MTPI) and its rules for the older instructions, with a KT11-D: kernel and user modes, eight pages each, relocation to 18 bits (up to 124K words), aborts through 250 with MMR0/MMR2. MAINDEC-CQKC's 11/40 version runs error-free; directed tests and 200 random 11/40 programs match SIMH's 11/40 instruction by instruction |
| KJ11-A stack limit (11/40 option) | limit register at 177774, yellow and red zones; MAINDEC-CQKC finds the option (OPT.CP 105404) and runs error-free; directed test matches SIMH's 11/45 instruction by instruction |
| KE11-E EIS (11/40 option) | MUL, DIV, ASH, ASHC stepping one bit per microcycle through the slices (AC:Q pair, Q0/QB-controlled ALU source, Am2910 counter for the shift count); MAINDEC-CQKC finds the option (OPT.CP 141404) and passes its EIS tests; a 223-case directed test and 200 random programs match SIMH's 11/40 with EIS instruction by instruction |
| KE11-F FIS (11/40 option) | FADD, FSUB, FMUL, FDIV on the two-word floating-point numbers at (R): the 27-bit guarded fraction stepped one bit per microcycle (alignment with a sticky bit, add/subtract with a carry flip-flop, normalize, round; 24 shift-add steps for FMUL, 27 restoring steps for FDIV), overflow, underflow and divide-by-zero traps through 244; an 876-case directed test and 200 random programs match SIMH's 11/40 with FIS instruction by instruction |

## Web interface and waveform

![PDP-11/20 web front panel running the demo program](assets/web-interface.png)

The screenshot shows the panel after **LOAD DEMO**, **START**, typing two
lines at the teletype (each echoed reversed with its length), then **HALT**
(404,592 instructions, 2,640,092 microcycles). The program is halted in its
keyboard wait loop (`TSTB @#177560` / `BPL`). Below the lamps and registers
are the waveform of the last 96 microcycles (microcode address, Y bus, MAR,
IR, PSW, instruction-start marker) and the last 64 instructions,
disassembled.

```bash
sh scripts/run_panel.sh
```

Open <http://127.0.0.1:8111/> (`PDP11_PORT` overrides the port), press
**LOAD DEMO**, then **START**. The demo prints a banner and a table of
powers of two in octal, reverses each line typed at the keyboard, and counts
clock ticks into the display register. Set HALT and press **CONT** to step
one instruction at a time.

The panel waveform is a recent-history view. A full waveform is written as
an FST file and opened in Surfer or GTKWave:

```bash
sh scripts/build_sim.sh
```

```bash
python3 scripts/pdp11asm.py tests/demo.s work/demo.img
```

```bash
work/obj/Vpdp11_am29xx --image work/demo.img --max-micro 20000 --fst work/waveform.fst --fst-cycles 4000
```

## First Edition UNIX and C

`scripts/run_unix.sh` boots the TUHS restoration of First Edition UNIX
(the unix-jun72 disk images of 2008, fetched at test time and checked by
SHA-256) with the configuration UNIX was restored on: 16K words, RF11 root,
RK05 /usr, KE11-A, DC11. The boot ROM at 073700 reads the kernel from the
RF11; UNIX starts init, which prints the login prompt. That boot (about
837,000 instructions) is compared with SIMH instruction by instruction.

The script then logs in as root and types a session at the console. The
2008 images lack the C runtime start-off `/usr/lib/crt0.o`, so the session
enters `crt0.s` (from the restoration's `src/lib`) with ed, assembles it
and installs it, then writes and compiles a C program with the 1972
compiler (`cc` runs `c0`, `c1`, `as` and `ld`):

```text
# ed hello.c
?
a
main() {
	printf("hello, world\n");
}
.
w
38
q
# cc hello.c
I
II
# a.out
hello, world
```

SIMH runs the same script through a pseudo-terminal and must produce the
same transcript. The RTL run takes about 116 million microcycles (3.2
million instructions), 95 seconds under Verilator.

```bash
SIMH_PDP11=/path/to/BIN/pdp11 sh scripts/run_unix.sh
```

To use UNIX interactively on the RTL, convert the boot ROM with
`scripts/abs2img.py`, add `start 073700`, and run the bench with
`--sw 173700 --memk 32 --rf rf0.dsk --rf-platters 2 --rk rk0.dsk
--tick-every 100000 --kbd-every 200000` and a `--script` of `expect` and
`send` lines (see `tests/unix_cc.script`). The disk images are written
back when the run ends.

## Running

```bash
SIMH_PDP11=/path/to/BIN/pdp11 sh scripts/run_all.sh
```

`scripts/oracle.py tests/NAME.s` assembles a test with `scripts/pdp11asm.py`
(a MACRO-11 subset), runs it on the RTL and on SIMH, and compares SIMH's
`show cpu history` (PC, SP, PSW) with the RTL's instruction trace row by
row, then the final registers, PSW and memory. `--tape FILE` mounts a tape
on both readers and `--punch` compares the punched output.
`scripts/run_cqkc.sh` and `scripts/run_ptload.sh` fetch DEC's diagnostic and
loader listings from public transcriptions at pinned commits; they are not
stored in this repository.

- [Specification and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
