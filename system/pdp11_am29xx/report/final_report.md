# Verification report — PDP-11/20 (KA11) Am29xx reconstruction

Date: 2026-12-11; First Edition UNIX added 2026-12-13. Issue [hevangel/ai_engineer#470](https://github.com/hevangel/ai_engineer/issues/470).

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

DEC's PDP-11 Absolute Loader (DEC-11-UABLA-A-LA, VA07.00) is taken from the
listing in [jaylogue/pdp11-absolute-loader](https://github.com/jaylogue/pdp11-absolute-loader)
at commit `12ddee6`, also fetched at test time.

First Edition UNIX is the TUHS unix-jun72 restoration (`images-20080625.tgz`
from the TUHS archive, SHA-256 `af9db728…d58e`: RF11 root, RK05 /usr, the
m792low boot ROM), fetched at test time.

## Results

`SIMH_PDP11=.../BIN/pdp11 sh scripts/run_all.sh` ran every row below and
ended with "regression complete" in 6 min 0 s (wall clock).

| Check | Command | Result |
| --- | --- | --- |
| Lint | `sh scripts/run_lint.sh` | clean (`verilator --lint-only -Wall`, documented waivers) |
| Directed tests vs SIMH | `scripts/oracle.py tests/NAME.s` | all PASS (table below) |
| Random programs vs SIMH | `sh scripts/run_fuzz.sh 200 300` | 200 / 200 identical |
| MAINDEC-CQKC | `sh scripts/run_cqkc.sh` | PASS: OPT.CP = 001402 (KW11-L, console, CPU type 11/20), 3 error-free passes in 12 M microcycles; a separate 200 M-microcycle run completed 56 passes |
| Absolute Loader loads CQKC from tape vs SIMH | `sh scripts/run_ptload.sh` | 1,741,907 instructions; last 262,144 identical, first 262,000 identical; 6,920 memory words identical; halts at the loader's 157710 HALT |
| Tape copy vs SIMH | `sh scripts/run_ptload.sh` | 6,929 instructions identical; 300-byte punched tape equals the input |
| KE11-A vs SIMH | `scripts/oracle.py tests/ke11.s --check 20000-21776` | 1,410 instructions identical; 104 operations (56 operand sets, word and byte writes) and their 312 result words identical |
| KE11-A stepping unit vs reference | `sh scripts/run_ke11_unit.sh 2000000` | 2,000,000 random and corner-case operations identical (20,000,000 in a longer run); divide 13.3 steps on average, 22 at most; planted divide errors caught |
| Keyboard, clock, console | `sh scripts/run_devices.sh` | echo, clock, console PASS |
| First Edition UNIX boot vs SIMH | `sh scripts/run_unix.sh` | 837,237 instructions identical (boot ROM, kernel load from the RF11, start-up, init, login prompt), 98 clock interrupts (the count varies by a few hundred instructions between runs with SIMH's wall-clock ticks); `:login:` on both consoles |
| UNIX C session vs SIMH | `sh scripts/run_unix.sh` | transcripts identical (59 lines): crt0.o built with ed and as, `cc hello.c`, `a.out` prints "hello, world"; RTL run 116 M microcycles, 3.2 M instructions |
| UNIX DC11 terminal vs SIMH | `sh scripts/run_unix.sh` | console (29 lines) and line 0 (66 lines) transcripts identical: login on tty0, messages both ways between tty0 and the console, `ls /bin`, logout and a new login; RTL run 194 M microcycles, 2.4 M instructions |
| Synthesis | `sh scripts/run_synth.sh` | 22,829 cells (disks 7,538, DC11 5,982, KE11-A 1,638), 288 latch bits (the four slices' A/B latches), 1,812 flip-flops, `check` clean, Yosys 0.33 |
| Mutation check | SWAB made to leave V unchanged | CQKC reports an error at VPC 011144; RTL restored |

| Directed test | Covers | Instructions compared |
| --- | --- | --- |
| `traps` | 18 traps: odd address, unanswered address and JMP to a register (004), illegal instruction (010), BPT and trace (014), IOT, EMT, TRAP, yellow-zone stack, trace set by RTI, odd PC fetch | 118 |
| `ttyint` | interrupt-driven KL11 output, WAIT, priority | 147 |
| `rsv` | SOB, SXT, XOR, MARK, RTT, MUL trap through 010 on the 11/20 | 22 |

The random generator (`scripts/gen_fuzz.py`) builds programs from blocks:
double and single operand instructions in all modes (byte and word), branch
chains, subroutines through JSR/RTS with every link register, JMP in every
legal mode, stack operations, EMT/TRAP/BPT/IOT with handlers, PSW writes and
T-bit traps. Data lives at 20000, a pointer table at 21000 feeds the
deferred modes, and an odd-address or timeout trap resumes at a recorded
address so the program continues.

## First Edition UNIX

The devices UNIX needs follow SIMH's sources: the KE11-A (A12), RF11 and
RK11 (A13, A14) and DC11 (A15). A disk transfer holds the processor's clock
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

## Differences from SIMH (by design)

* **Condition codes on an aborted write (A2).** SIMH sets N/Z/V/C before the
  write that takes the bus error; the RTL commits them only after the write.
  CQKC's trap tests fail on SIMH's behaviour, so the RTL follows the
  diagnostic. The random generator never inspects the codes after an
  aborting write.
* **Byte reference to 177777 (A3).** SIMH answers it; on the 11/20 it times
  out, which CQKC uses to recognize the processor. Hence the RTL's OPT.CP
  is 001402 while SIMH reports 005406.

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
* RKDS sector counter and RK11 format mode are not modelled (A14). DC11
  terminals are checked on line 0 only, by transcript; the hang-up path
  (UNIX clearing DTR on a connected line) and overrun are not exercised by
  UNIX's session (A15).
* Double bus errors during a trap push are not tested (A8).
* Microcycle counts are not KA11 timing (A9).
