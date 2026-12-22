# Verification report — PDP-11/20 (KA11) Am29xx reconstruction

Date: 2026-12-11; First Edition UNIX added 2026-12-13; KT11-D memory management 2026-12-13; the 11/40 instruction set 2026-12-14. Issue [hevangel/ai_engineer#470](https://github.com/hevangel/ai_engineer/issues/470).

## Reference

Two independent references:

* **SIMH** `PDP11` (`set cpu 11/20`; `pdp11_cpu.c`, `pdp11_stddev.c`,
  `pdp11_pt.c`, `pdp11_ke.c`, `pdp11_rf.c`, `pdp11_rk.c`, `pdp11_dc.c`), a C implementation sharing no code with this RTL.
  `scripts/oracle.py` runs a program on both and compares SIMH's
  `show cpu history` rows (PC, SP, PSW at each instruction) with the RTL's
  instruction trace row by row, then R0-R7, the PSW, every 64-word block of
  memory the image touches, and, with `--punch`, the punched tape. SIMH's
  history holds 262,144 rows; longer runs compare the last 262,144 and are
  repeated with a shorter limit to compare the beginning.
* **DEC's MAINDEC-11-DCQKC** instruction exerciser (revision D, the
  [jks-prv/MAINDEC-CQKC](https://github.com/jks-prv/MAINDEC-CQKC)
  transcription at commit `834712b`, assembled for the 11/20 by
  `scripts/txt2abs.py`), which checks its own results and reports errors on
  the teletype. It is fetched at test time, not stored here.
* For the 11/40 build the same oracle runs SIMH as an 11/40
  (`oracle.py --kt11`: `set cpu 11/40`, `set cpu 128K`, `set cpu noeis`),
  comparing the user stack pointer in user mode. CQKC, assembled as DEC
  wrote it for the 11/34, 11/40 and 11/45, is the 11/40 build's real
  software.

DEC's PDP-11 Absolute Loader (DEC-11-UABLA-A-LA, VA07.00) is taken from the
listing in [jaylogue/pdp11-absolute-loader](https://github.com/jaylogue/pdp11-absolute-loader)
at commit `12ddee6`, also fetched at test time.

First Edition UNIX is the TUHS unix-jun72 restoration (`images-20080625.tgz`
from the TUHS archive, SHA-256 `af9db728…d58e`: RF11 root, RK05 /usr, the
m792low boot ROM), fetched at test time.

## Results

`SIMH_PDP11=.../BIN/pdp11 sh scripts/run_all.sh` ran every row below and
ended with "regression complete" and exit status 0.

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented waivers) |
| Directed tests vs SIMH | `scripts/oracle.py tests/NAME.s` | all PASS (table below) |
| Random programs vs SIMH | `sh scripts/run_fuzz.sh 200 300` | 200 / 200 identical |
| MAINDEC-CQKC on the 11/40 build | `sh scripts/run_cqkc.sh 30000000 40` | PASS: OPT.CP = 101404 (memory management, KW11-L, console, CPU type 11/40), 2 error-free passes in 30 M microcycles. A planted SXT Z error is reported (VPC 023642 and others); a SOB that never stops on zero prevents any pass |
| 11/40 random programs vs SIMH | `sh scripts/run_fuzz.sh 200 300 m40` | 200 / 200 identical |
| KJ11-A vs SIMH 11/45 | `scripts/oracle.py tests/kj11.s --kj11` | 97 instructions, records, the red-zone words at 0-2 and the stack area identical |
| CQKC with the KJ11-A | `sh scripts/run_cqkc.sh 30000000 40kj` | OPT.CP = 105404, 2 passes, no errors |
| EIS vs SIMH 11/40 | `scripts/oracle.py tests/eis.s --eis --check 40000-42470` | 1,707 instructions, 223 cases (669 recorded words) identical |
| EIS random sweep | `sh scripts/run_fuzz.sh 200 300 eis` | 200 programs identical to SIMH |
| FIS vs SIMH 11/40 | `scripts/oracle.py tests/fis.s --fis --check 40000-64462` | 4,526 instructions, 876 cases (11,482 words: blocks, records, trap counts) identical; 62 floating-point traps, 4 reserved-instruction traps |
| FIS random sweep | `sh scripts/run_fuzz.sh 200 300 fis` | 200 programs identical to SIMH |
| CQKC with the EIS | `sh scripts/run_cqkc.sh 30000000 40eis` | OPT.CP = 141404, 2 passes, no errors |
| Line printer vs SIMH | `scripts/oracle.py tests/lp11.s --lpt --check 4000-4176` | 818 instructions, records and the 28-character printout identical |
| 11/40 instructions vs SIMH | `scripts/oracle.py tests/m40.s --kt11 --check 4000-5176` | 161 instructions, 45 recorded words and the checked memory identical |
| MAINDEC-CQKC | `sh scripts/run_cqkc.sh` | PASS: OPT.CP = 001402 (KW11-L, console, CPU type 11/20), 3 error-free passes in 12 M microcycles; a separate 200 M-microcycle run completed 56 passes |
| Absolute Loader loads CQKC from tape vs SIMH | `sh scripts/run_ptload.sh` | 1,741,907 instructions; last 262,144 identical, first 262,000 identical; 6,920 memory words identical; halts at the loader's 157710 HALT |
| Tape copy vs SIMH | `sh scripts/run_ptload.sh` | 6,929 instructions identical; 300-byte punched tape equals the input |
| KE11-A vs SIMH | `scripts/oracle.py tests/ke11.s --check 20000-21776` | 1,410 instructions identical; 104 operations (56 operand sets, word and byte writes) and their 312 result words identical |
| KE11-A stepping unit vs reference | `sh scripts/run_ke11_unit.sh 2000000` | 2,000,000 random and corner-case operations identical (20,000,000 in a longer run); divide 13.3 steps on average, 22 at most; planted divide errors caught |
| Keyboard, clock, console | `sh scripts/run_devices.sh` | echo, clock, console PASS |
| First Edition UNIX boot vs SIMH | `sh scripts/run_unix.sh` | 837,230 instructions identical (boot ROM, kernel load from the RF11, start-up, init, login prompt), 98 clock interrupts (the count varies by a few hundred instructions between runs with SIMH's wall-clock ticks); `:login:` on both consoles |
| UNIX C session vs SIMH | `sh scripts/run_unix.sh` | transcripts identical (59 lines): crt0.o built with ed and as, `cc hello.c`, `a.out` prints "hello, world"; RTL run 116 M microcycles, 3.2 M instructions |
| UNIX DC11 terminal vs SIMH | `sh scripts/run_unix.sh` | console (29 lines) and line 0 (66 lines) transcripts identical: login on tty0, messages both ways between tty0 and the console, `ls /bin`, logout and a new login; RTL run 194 M microcycles, 2.4 M instructions |
| TC11 DECtape vs SIMH | `sh scripts/run_tc11.sh` | 1,480,126 instructions; the last 262,144 identical (a separate chunked run: all identical); per-step records and checked memory identical; both tape images identical |
| UNIX DECtape vs SIMH | `sh scripts/run_unix.sh` | `tap rc`, `tap t`, `tap x` on a blank tape: transcripts identical (43 lines), tape images identical (30 blocks) |
| KT11-D vs SIMH 11/40 | `scripts/oracle.py tests/kt11.s --kt11 --check 30000-30776` | 615 instructions identical (kernel and user mode); 107 recorded words (registers, MMR0/MMR2 after 15 aborts, stacked PC/PSW, user SP) and the checked memory identical |
| Synthesis | `sh scripts/run_synth.sh` | 60,511 cells (TC11 30,077, disks 7,575, DC11 5,993, KT11-D 4,081 with 474 flip-flops for its 32 page registers and MMR0/MMR2, KE11-A 1,656), 288 latch bits (the four slices' A/B latches), 2,901 flip-flops, `check` clean, Yosys 0.33 |
| Mutation check | SWAB made to leave V unchanged | CQKC reports an error at VPC 011144; RTL restored |

| Directed test | Covers | Instructions compared |
| --- | --- | --- |
| `traps` | 18 traps: odd address, unanswered address and JMP to a register (004), illegal instruction (010), BPT and trace (014), IOT, EMT, TRAP, yellow-zone stack, trace set by RTI, odd PC fetch | 118 |
| `ttyint` | interrupt-driven KL11 output, WAIT, priority | 147 |
| `ttwait` | polling through a 100-count KL11 wait, both loop phases | 428 |
| `rsv` | SOB, SXT, XOR, MARK, RTT, MUL trap through 010 on the 11/20 | 22 |
| `m40` (`--kt11`) | SOB, SXT, XOR in every mode, MARK, RTI/RTT with T, SWAB V, JMP/JSR (R)+, PSW high byte, explicit T, 11 still-reserved instructions | 161 |
| `kt11` (`--kt11`) | KT11-D registers, relocation, every abort kind, freeze, MFPI/MTPI/MFPD/MTPD, a user program with TRAP, protected RTI, RESET, HALT, aborts and an interrupt | 615 |

The random generator (`scripts/gen_fuzz.py`) builds programs from blocks:
double and single operand instructions in all modes (byte and word), branch
chains, subroutines through JSR/RTS with every link register, JMP in every
legal mode, stack operations, EMT/TRAP/BPT/IOT with handlers, PSW writes and
T-bit traps. Data lives at 20000, a pointer table at 21000 feeds the
deferred modes, and an odd-address or timeout trap resumes at a recorded
address so the program continues.

## First Edition UNIX

The devices UNIX needs follow SIMH's sources: the KE11-A (A12), RF11 and
RK11 (A13, A14) and DC11 (A15); the TC11 DECtape (A17-A19) goes beyond them for `tap`. A disk transfer holds the processor's clock
and moves the whole word count through a second memory port, so the burst
and the DONE interrupt land between the same two instructions as SIMH's
event service. The disks count time as SIMH's `sim_interval` does
(instructions and idle WAIT passes); the RF11's rotational position is
`(time / 10) mod 2048` from a prescaler and a counter.

**KE11-A.** The first version did each operation in one combinational
step (15,432 cells, 44% of the design). It is now built the way the 1970
unit worked: AC and MQ form a 32-bit shift register, SC counts, an operand
register holds the divisor or multiplier, and one 17-bit adder/subtractor
serves every step. Divide checks for overflow through the adder, makes the
operands positive, runs 16 restoring steps (one quotient bit each) and
fixes the quotient and remainder signs; an overflowing divide takes one
hardware step and stops with SC = 15, which is what SIMH reports. Multiply
is 16 Booth steps; normalize and the shifts move one place per step and
accumulate the carry and overflow tests as they go. The unit holds the
processor clock while it steps (A12), so the instruction stream is still
SIMH's. The one-step model is kept as the reference for a unit test
(`tb/ref/pdp11_ke11_ref.sv`); `tests/ke11.s` checks the unit against SIMH
directly. The unit is now 1,638 cells (the whole design was then 21,401).

**Boot lockstep** (`scripts/unix_lockstep.py`). SIMH steps 30 million times
in chunks of 250,000 with its history cleared between chunks, which records
every instruction (idle WAIT passes leave no row). SIMH's line clock follows
the host's wall clock, so the count of instructions between ticks changes
from run to run; the script finds each entry into the clock handler (the
0100 vector) in SIMH's history and ticks the RTL's KW11-L at that
instruction (`--tick-insts`). Every row then agrees. The first attempt
diverged at instruction 7: SIMH's time is 16,667 when the first instruction
runs, so the RF11 platter starts 1,666 words round and the boot ROM's read
takes 3,812 instructions instead of completing at once. The RTL now starts
its time at the same value (A16).

**Session.** The bench types `tests/unix_cc.script` (expect and send lines)
at 200,000 microcycles a key with a tick every 100,000; `scripts/pty_drive.py`
types the same script into SIMH through a pseudo-terminal. Each ed session
waits for ed's reply and its newline so typed characters never interleave
with output, which would make the transcripts depend on timing. The bench
prints the console like SIMH's default 7P mode: UNIX sends fill characters
(0200-0377) after CR and NL, which SIMH suppresses.

The 2008 disk images lack `/usr/lib/crt0.o`, which `cc` links into every
program; the session types it from the restoration's `src/lib/crt0.s`.

**Terminals.** The third stage puts a terminal on DC11 line 0 next to the
console. On SIMH the line is a raw TCP socket (`attach dci PORT;notelnet`,
`set dco 7b` as the restoration configures it), driven by `pty_drive.py`;
on the RTL it is the bench's line port. The console script's `connect 0`
step dials in once the console shows `:login:`. Connecting earlier hangs
line 0 on both machines: UNIX's open routine sets DTR and then sleeps
waiting for carrier, and with a terminal already connected the carrier
interrupt arrives between the two, so its wakeup is lost. SIMH avoids that
only because its socket connects late in wall-clock time. Two expect lines
wait for `echo`'s trailing space and newline: `echo` writes them with a
separate system call, so a reply typed at once could land between them.

**DECtape.** The TC11 (A17-A19) follows SIMH's `pdp11_tc.c`, which models
the tape by position in lines and schedules an event for the next thing that
happens on a unit. The RTL keeps the same state per unit and the same
equations without a multiplier. Counters advance with the instruction count
since the position was last brought up to date: lines at speed (one per 12
counts), and the two acceleration and deceleration quotients, each a
quotient and remainder stepped by the numerator's increment. A serial
divider turns the line into a block (10 steps by 1,596) and a word (9 steps
by 6). While the control works it holds the processor, as the disks do.
Getting the tape timing to match SIMH needed one more rule (A19). SIMH
processes due events at the top of its instruction loop, so an event that
falls due during an instruction lands after it. The TC11 therefore starts a
tape event only while the processor waits at its service check before the
next fetch. `tests/tc11.s` records how many 3-instruction polling passes
each step takes, so a one-count shift shows up as a different record. The
fourth UNIX stage runs `tap` on a blank tape. SIMH is told to quit at the
end (`pty_drive.py --quit`) so it writes its tape back, and the two tape
images are compared byte for byte.

**Memory management.** The KT11-D (A20, A21) is an option of the same
processor (`mmu_i`). The PSW grows its mode fields; the user stack pointer
lives in slice register 14, so the register-address multiplexer swaps it in
for R6 in user mode (or for a previous-mode reference by MFPI/MTPI). Each
microword names an address space (current, previous or kernel), so trap
vectors are read in kernel space and MFPI/MTPI reach the previous mode.
`src/pdp11_kt11.sv` holds the 32 page registers and relocates in the cycle
the address leaves the processor: a 12-bit add of PAR and VA<12:6>, and
the length compare. An abort kills the reference like a bus error and
queues trap 250 between the odd-address and non-existent-memory traps,
SIMH's priority. The directed test checks each abort's MMR0 and MMR2 and
runs a user program copied above 64K. Its first version passed with two
length cases that never aborted: a page length field of 3 allows four
blocks, not two, and both machines agreed; the records showed it, and the
lengths were corrected.

**The 11/40.** The same build then gained the rest of the 11/40's
instruction set. SOB, SXT, XOR, MARK and RTT are a few microwords each
(two new D-bus sources: the 6-bit MARK/SOB offset doubled, and N copied
into every bit for SXT). Each starts with a jump to the reserved-instruction
trap on the 11/20 build. SOB tests the decremented register in the same
microword through the existing Y-zero condition. The 11/40 also changes
some 11/20 instructions: SWAB clears V, JMP/JSR (R)+ use the register
before the increment, and the PSW answers its high byte at 177777. A byte
write there must still land the instruction's own condition codes in the
low byte (`CLRB @#177777` sets Z); the directed test caught the first
version, which let the PSW write win. On an 11/40, an RTI that returns
with T set traps at once, and an explicit PSW write cannot set T, so the
random generator's 11/40 mode returns from handlers with RTT and traces
through RTT/RTI.

CQKC's own listing is DEC's 11/34/40/45 exerciser. Built without the 11/20
adaptations it identifies the build as an 11/40 (OPT.CP 101404). SIMH's
11/40 gets 105406 (an 11/45 with a stack-limit register) and fails three
CQKC tests per pass. The first run on the RTL failed one CQKC test, the
stack-overflow test, and so does SIMH: both applied the 11/20's stack
limit. The listing's comments spell out the 11/40's rule, which checks
destination writes in modes 1, 2, 4 and 6 and nothing else (A22). With
that rule CQKC runs error-free.

**The KJ11-A.** The stack limit register is a second 11/40 option
(`kj11_i`, bench `--kj11`). The yellow test compares the high byte of the
address with the register, `addr<15:8> <= limit`, which for a limit of 0
is the fixed 400 boundary, so the 11/20 and the 11/40 without the option
share the comparator. SIMH has no 11/40 with the register; its 11/45 has
one, and `oracle.py --kj11` runs the directed test against it (with its
stop on red-zone traps turned off). The first CQKC run with the option found
it (OPT.CP 105404) and reported one error per pass in the stack-limit test.
The test sets the limit to its own address and clears a word at the limit
+ 336, expecting a red-zone abort: no write, SP = 4, the old PC and PSW at
0 and 2. The yellow-only first version took a yellow trap instead. The
red zone now aborts the write like a bus error; a microcode condition in
the trap entry loads SP with 4 before the push (A23). CQKC then runs
error-free.

**The EIS.** The KE11-E works the way an Am2901 machine multiplies and
divides: AC (a slice register) and Q form a 32-bit pair, shifted one place
per microcycle, with a bit of state choosing the ALU source in each step
(the trick AMD's Am2900 application notes use). The changes to the
datapath:

- Q15 takes bit 0 of the result on a down shift (RAMQD).
- RAM bit 0 takes Q15 on an up shift (RAMQU).
- A `csrc` field selects AB when Q0 (multiply) or the QB flip-flop
  (divide) is 1, and ZB when it is 0.
- New fills: the true sign of the sum (N xor V), for multiply steps, and
  QB, for quotient bits.
- QB can also serve as a carry-in.

MUL is sixteen add-or-not steps with an arithmetic right shift of AC:Q; the
last step subtracts, because Q0 is then the multiplier's sign. DIV works on
magnitudes. A compare of AC with the divisor first detects a quotient too
large for 16 bits. Then sixteen restoring steps run, each a compare that
leaves its carry in QB and a subtract-or-not that shifts QB into Q. The
divisor is at most 100000, so the shifted remainder always fits in 16 bits
and no seventeenth bit is needed. ASH and ASHC load the Am2910's counter
from the ALU (a new `disp` source on its D inputs) and repeat a single
shift word. Each left step ORs a sign change into a V flip-flop, and the
last bit out goes to C. SIMH's rule "the bits shifted out differ from the
result's sign" is the same thing.

The first run of the directed test got the multiply wrong: the low word was
off by one bit position. The cause was simulation, not the design. The
Am2901 model writes its RAM in the low clock phase. At the rising edge its
read latches open on the word just written, and F changes in the same
evaluation in which Q clocks. Q15's input, alone among the Q inputs, comes
from F (bit 0 of the sum), so Q sampled the next step's bit. On the chip,
Q's setup time ends before that edge. A falling-edge flip-flop in the
glue then held F0 for Q15, as the glue already does for Y. After that the
223 cases matched SIMH, and CQKC built for an EIS machine found the option
and passed its EIS tests (873 EIS instructions per pass). On December 22
the race was fixed in the Am2901 model itself (Q now has a master latch
that closes before the edge; see
`failure_notes/2026-12-22-am2901-ramqd-q-shift-race.md`). The glue
flip-flop was removed, so Q15 takes F0 directly. Without the model fix,
the same glue fails `eis.s` at instruction 39.

**The FIS.** The KE11-F's four instructions take the two-word numbers at
(R) and (R)+4 (sign, 8-bit excess-200 exponent, 23-bit fraction with a
hidden bit) and replace the second with the result. The microcode unpacks
each fraction with three guard bits below it into a 27-bit value: the high
part in a slice register, the low part in another register or in Q, so a
RAMQU or RAMQD word shifts the whole fraction by one place. Three pieces
of state were added to the glue: a flip-flop that keeps the low word's
carry for the high word's carry-in (CY), a sticky flip-flop that ORs in
every bit the alignment shifts out of Q, and a shift fill from the bit
captured out of the other word (so a two-register value can shift
through the slices one word at a time). FADD/FSUB orders the operands by
magnitude, shifts the smaller right by the exponent difference (the
Am2910 counter again), adds or subtracts (the sticky bit borrows, which is
what SIMH's 64-bit fraction does), normalizes one place per pass and
rounds at the guard point. FMUL is 24 shift-add steps of three words
each: add the multiplicand's low word when Q0 is set, add the high word
with CY and shift it right, shift the low word and Q right with the bit
from the high word entering at the top. FDIV is 27 restoring steps: a
two-word compare whose carry lands in QB, a conditional subtract with a
left shift, and QB shifted into the quotient (a register and Q).

The 876-case directed test matched SIMH on its first run. A mutation that
drops the sticky borrow fails it on subtractions with a large exponent
difference, as it should.

## Differences from SIMH (by design)

* **Condition codes on an aborted write (A2).** SIMH sets N/Z/V/C before the
  write that takes the bus error; the RTL commits them only after the write.
  CQKC's trap tests fail on SIMH's behaviour, so the RTL follows the
  diagnostic. The random generator never inspects the codes after an
  aborting write.
* **Byte reference to 177777 (A3).** SIMH answers it; on the 11/20 it times
  out, which CQKC uses to recognize the processor. Hence the RTL's OPT.CP
  is 001402 while SIMH reports 005406.
* **The 11/40's stack limit (A22).** SIMH checks every R6 autodecrement
  (modes 4 and 5) on all models; the 11/40 build checks destination writes
  in modes 1, 2, 4 and 6, as CQKC's 11/40 stack-overflow test requires. The
  11/40 SIMH comparisons keep the stack out of the yellow zone.
* **EIS timing (A24).** Results and codes are SIMH's; the microcycle
  counts are this microcode's.
* **FIS (A25).** Results, codes and traps are SIMH's; the microcycle
  counts are this microcode's. SIMH checks the fac page for writing when
  it reads it; here the store's own write aborts, which differs only when
  fac straddles a page boundary into a read-only page or an error trap
  would also be due.
* **The KJ11-A's oracle (A23).** SIMH's 11/40 has no stack limit register,
  so the KJ11-A is compared with SIMH's 11/45, using only the stack
  references on which the 11/45's rule and A22 agree.

## Defects found during bring-up

All of these were caught by the regression above before the system was
declared complete.

* The microcode honoured START only from its idle loop, so START while
  running was ignored; the harness halts first. CONTINUE with HALT down did
  not single-step; a FETCHC entry now runs one instruction.
* WAIT checked for device completion one count early relative to SIMH. The
  tape-copy comparison caught it: with two completions due close together
  the RTL took the punch interrupt one instruction before SIMH. WAIT now
  idles one count per pass with the service check placed as in the fetch.
* KL11, PC11 and LP11 completions showed DONE one instruction before SIMH
  for a poll that lands on the 100th instruction after the write. A probe
  written while adding the LP11 caught it (a four-instruction poll loop
  counted one pass fewer); no earlier test polled across the edge. DONE
  now shows from the 101st instruction, with the interrupt request raised
  during the 100th so interrupts keep SIMH's timing (A6, `tests/ttwait.s`).
* TC11 events fired in the cycle after the count that made them due, one
  instruction before SIMH processes them. The directed tape test caught it:
  a status poll saw DONE one pass early after a forward write. Events now
  start at the service check (A19).
* The TC11 checksum loop started its pipelined tape-port reads one word
  late, so the read-all checksum word covered words 1-256 of the block
  instead of 0-255. The final-memory comparison of the reverse read-all
  buffer caught it.
* Test-program fault: the byte-write step used `MOVB (R1)+`, which steps R1
  by one byte, so the table walk took an odd-address trap halfway through
  and half the steps never ran. Both machines agreed, so it surfaced only as
  an empty second tape image.
* Generator faults, not RTL faults: a subroutine body could overwrite its
  own link register, JSR/JMP with (R)+ jumped two bytes off, mid-instruction
  trap returns hit the A2 difference, and SUB was classed as a byte
  operation (it ends in B). Each was fixed in `gen_fuzz.py`.

## Coverage limits

* Keyboard and line-clock timing are host-driven; they are checked against
  expected results, not in lockstep with SIMH (A6), except the clock in the
  UNIX boot lockstep.
* The UNIX session is compared by transcript, not instruction by
  instruction: keys reach SIMH from a pseudo-terminal on wall-clock time.
* The boot lockstep places SIMH's wall-clock ticks by instruction number.
  When a tick ends a WAIT while a device completion is pending, the
  number of idle passes before it is unknown, and the completion can move.
  This was seen once in about five runs (console output 14 instructions
  apart), so `unix_lockstep.py` repeats a failed run with fresh ticks, up
  to three attempts. SIMH's `set clock nocalibrate` does not fix it: the
  tick period becomes fixed but its phase still depends on the host.
* The DC11 terminal stage feeds SIMH's line over TCP on wall-clock time.
  Once (on the KT11-D build's first full regression) SIMH's line 0 lost
  the first two keys of `ls /bin`, which SIMH's transcript shows as
  ` /bin` and "No command"; the RTL's transcript was correct, and a rerun
  passed every UNIX stage.
* RKDS sector counter and RK11 format mode are not modelled (A14). DC11
  terminals are checked on line 0 only, by transcript; the hang-up path
  (UNIX clearing DTR on a connected line) and overrun are not exercised by
  UNIX's session (A15).
* DECtape: only units 0 and 1 exist (A17). Write lock, and SIMH's
  extended-data bits on reads (A18), are not modelled. The directed test
  compares the whole trace with SIMH only in a separate chunked run; the
  regression compares the last 262,144 instructions, the per-step records
  (polling counts and registers) and the tape images.
* The TC11 is large for what it does (30,076 cells, 534 flip-flops,
  13,000 of the cells multiplexers): SIMH's procedures (the TCCM write,
  the tape service, the position update) are written as one-cycle
  procedures over per-unit arrays, inlined at each call. A real TC11 steps
  through this work; folding it into a sequenced single datapath with the
  unit's state loaded into working registers would shrink it a lot. The
  behaviour is verified; the size is not yet realistic.
* 11/40 build: CQKC is the only real 11/40 software run, with relocation
  inhibited (its switches), so it does not exercise the KT11-D; memory
  management is checked by the directed test against SIMH. No 11/40
  operating system is run, so the EIS, the FIS and the stack-limit
  register are checked only by the directed tests, the random sweeps
  and CQKC; supervisor mode and MMR1 do not exist (A20, A21). A22's rule comes
  from CQKC's expectations and its comments, not from a KD11-A drawing.
* Double bus errors during a trap push are not tested (A8).
* Microcycle counts are not KA11 timing (A9).
