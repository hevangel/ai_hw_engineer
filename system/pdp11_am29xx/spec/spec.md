# PDP-11/20 (KA11) Am29xx — specification

## 1. Profile

* KA11 processor (PDP-11/20): 16-bit words, byte addressing, eight general
  registers (R6 = SP, R7 = PC), the full 11/20 instruction set (double and
  single operand, byte and word forms, branches, JMP/JSR/RTS,
  EMT/TRAP/BPT/IOT, RTI, HALT/WAIT/RESET, condition-code operators, SWAB)
  in all eight addressing modes. The later additions (SOB, MARK, SXT, XOR,
  RTT, EIS) are not part of the 11/20 and trap as reserved instructions.
  The same hardware builds an 11/40 with memory management (below).
* Up to 28K words of memory (000000-157777; the installed size is a host
  input, SIMH's `set cpu NK`), the I/O page at 160000-177777. A reference
  above the installed memory times out.
* Traps: bus error (odd address, non-existent memory) to 004, reserved
  instruction to 010, BPT 014, IOT 020, EMT 030, TRAP 034, T-bit, stack
  limit (yellow zone, below 400) to 004.
* Devices: console switch register (177570), PSW (177776), KL11 console
  teletype (177560-177566, vectors 060/064, BR4), KW11-L line clock
  (177546, vector 100, BR6), PC11 paper-tape reader (177550-177552,
  vector 070, BR4) and punch (177554-177556, vector 074, BR4), LP11 line
  printer (177514-177516, vector 200, BR4; 7-bit characters, CR, LF and FF
  take 100 counts, other characters none, as SIMH `pdp11_lp.c`).
* Devices First Edition UNIX needs:
  * KE11-A extended arithmetic element (177300-177316: DIV, AC, MQ, MUL,
    SC/SR, NOR, LSH, ASH), results as SIMH `pdp11_ke.c`. Like the 1970
    unit it steps one bit at a time through one 17-bit adder, with AC:MQ as
    a shift register and SC counting: divide 16 restoring steps (up to 21
    cycles with the overflow check and sign fix-ups), multiply 16 Booth
    steps, normalize and shifts one place per step (up to 33 cycles).
  * RF11 fixed-head disk with two RS11 platters (177460-177476, vector 204,
    BR5; 524,288 words), as SIMH `pdp11_rf.c`.
  * RK11 with an RK05 on drive 0 (177400-177412, vector 220, BR5;
    1,247,232 words), as SIMH `pdp11_rk.c`.
  * DC11 with eight lines (174000-174077, vectors 300 + 010 n receive and
    304 + 010 n transmit, BR4), as SIMH `pdp11_dc.c` with its default
    modem control: a terminal's connection rings (or, with DTR set, raises
    carrier), setting DTR answers, clearing DTR hangs up, a received
    character sets DONE (OVR if DONE was still set) and PAR for odd
    parity. The terminals sit on the host side of a port per line
    (connect, receive strobe, transmit strobe, hang-up strobe).
* DECtape (beyond what the boot needs; UNIX's `tap` uses it):
  * TC11 control (177340-177350, vector 214, BR6) with one TU56 dual
    transport (units 0 and 1), as SIMH `pdp11_tc.c`: search, read, write,
    read all and write all in both directions, the error bits, motion with
    SIMH's acceleration (30,000 counts), deceleration (40,000) and line
    time (12 counts), end zones and running off the reel. Positions follow
    SIMH's equations through incremental counters and a serial divider (no
    multiplier); data moves by NPR one word per word time (A17-A19). The
    tape images sit on the host side of a word port.
* The 11/40 build (input `mmu_i`, the bench's `--kt11`; off, the machine
  is the 11/20 above): a KD11-A processor's instruction set with a KT11-D
  memory management unit, following SIMH's `set cpu 11/40` without the
  EIS option (`pdp11_cpu.c`), except the stack limit (A22):
  * The 11/40 instructions: SOB, SXT, XOR, MARK and RTT; MFPI/MTPI (and
    MFPD/MTPD) below. MTPS, MFPS, SPL, MFPT and CSM trap as reserved; so
    do EIS and FIS unless the KE11-E and KE11-F options are installed.
  * KE11-E EIS option (input `eis_i`, bench `--eis`): MUL, DIV, ASH, ASHC
    with SIMH's results and codes (A24), stepped one bit per microcycle
    through the slices with a 32-bit AC:Q pair. MUL: sixteen add-and-shift
    steps on the Q0 bit (the last one subtracts); DIV: restoring division
    on magnitudes, one compare and one subtract-and-shift per bit; ASH and
    ASHC: one shift per count, the Am2910 counter loaded with the count
    from the ALU.
  * KE11-F FIS option (input `fis_i`, bench `--fis`, which also installs
    the EIS): FADD, FSUB, FMUL, FDIV R on the two-word numbers at (R) and
    (R)+4, with SIMH's results, codes and traps (A25). The 27-bit guarded
    fraction steps one bit per microcycle through a pair of slice
    registers or a register and Q: alignment shifts that gather a sticky
    bit, two-word add and subtract with the low word's carry kept in a
    flip-flop, a normalize loop, rounding at the guard point, 24
    shift-add steps for FMUL and 27 restoring steps for FDIV. Overflow,
    underflow and divide by zero trap to 244.
  * KJ11-A stack limit register option (A23).
  * The 11/40's rules for the 11/20's instructions: SWAB clears V; JMP and
    JSR through (R)+ use the register before the increment; the PSW answers
    a byte reference to 177777 (its high byte); an explicit PSW write keeps
    T; an RTI that sets T traps before the next instruction (RTT after it);
    the stack limit checks destination writes (A22).
  * PSW <15:14> current mode and <13:12> previous mode (kernel 00, user
    11); a separate user stack pointer; with the option installed the
    memory can grow to 124K words (000000-757777, SIMH's `set cpu 128K`).
  * Kernel and user page registers: PAR (172340-172356, 177640-177656,
    mask 007777), PDR (172300-172316, 177600-177616, mask 077516: length,
    W, expansion direction, access control), MMR0 (177572) and MMR2
    (177576). With MMR0 bit 0 set, PA = PAR x 64 + VA<12:0> (18 bits); PA
    760000 and up is the I/O page.
  * Aborts (non-resident, read-only, page length) trap through 250 after
    an odd-address check and before the non-existent-memory check; MMR0
    records the error bits, mode and page and freezes; MMR2 holds the
    virtual address of each instruction fetch until frozen.
  * MFPI/MTPI (0065/0066) and MFPD/MTPD (1065/1066, the same with no D
    space) move a word between the current stack and the previous mode's
    space. In user mode HALT traps to 010, RESET does nothing and RTI cannot
    raise the mode or the priority. Traps and interrupts read their vector
    in kernel space and push on the kernel stack.
  * A21 lists what is not built.
* The disks move data by direct memory access (NPR): the controller
    holds the processor clock and transfers the whole word count through a
    memory port (A13). The KE11-A uses the same hold while it steps (A12).
* Behavioural reference: SIMH 4 `PDP11` with `set cpu 11/20`
  (`pdp11_cpu.c`, `pdp11_stddev.c`, `pdp11_pt.c`). Where SIMH departs from
  the hardware and DEC's own diagnostic proves it, the hardware wins and the
  difference is listed below (A2, A3).

## 2. Architecture

* Instruction decode: four mapping PROMs indexed by the instruction —
  OP (bits 15-6), SUB (special groups), SRC (source mode) and DST
  (destination mode) — give Am2910 jump addresses, so an instruction
  reaches its source fetch, destination fetch and operation in one
  map jump each.
* Condition codes are computed in the word that produces the result
  (`ccop`) into a pending register and committed by `ccw`. A write that
  aborts with a bus error never reaches `ccw`, so N/Z/V/C keep their old
  values (A2).
* Bus abort: an odd word address or a reference to an unanswered I/O-page
  address raises `kill` in the same microcycle; the destination write is
  suppressed and the sequencer is forced to the ABORT word, which starts
  the trap through 004.
* Interrupts are sampled between instructions, after trap requests, in
  priority order KW11-L then TC11 (BR6), RK11 then RF11 (BR5), then TTI, TTO, PTR,
  PTP, DC11 receive, DC11 transmit (BR4), each against the processor
  priority PSW[7:5]; SIMH's order.

## 3. Implementation

* Datapath: four Am2901 slices = 16 bits. Slice registers R0-R7, SRC, DST
  and T0-T5. Q holds the constant 2 for autoincrement/decrement of words.
  Byte operands are aligned and sign-extended by glue on the D input.
* Control store: 442 words of 95 bits (`src/microcode/pdp11_uc.uc`,
  assembled by `scripts/ucasm.py`), one pipeline register between the
  Am2910 and the datapath. The same race rule as the other Am29xx systems
  holds: glue registers sampled from the slices use the falling-edge copy
  of Y (`y_q`); words reading the previous result use the rising-edge copy
  (`y_p`).
* Console: the front panel drives `halt_i`, `start_i` (with a load address),
  `cont_i`, deposit/examine through the memory port, and the switch
  register. With HALT down, CONTINUE executes one instruction (FETCHC).
* Device time base: one count per instruction and one per idle pass of
  WAIT, as SIMH decrements `sim_interval`. Device completions are checked
  between instructions. The disks keep the absolute count for the RF11's
  rotational position (`(time / 10) mod 2048`, SIMH's `GET_POS`) and
  schedule seeks and transfers in counts as SIMH's `sim_activate`.

## 4. Assumption ledger

| Id | Assumption |
| --- | --- |
| A1 | Memory: up to 28K words (default 28K, UNIX runs with 16K as in the TUHS configuration), combinational read, one-cycle write, zero at power-up (SIMH's default). No parity. With the KT11-D option the memory can be up to 124K words (UNIX does not use it). |
| A2 | A write that aborts (odd address or non-existent memory) leaves the condition codes as they were. SIMH sets them before the write; MAINDEC-CQKC's trap tests require the hardware behaviour, so the RTL follows the diagnostic and random programs avoid aborting writes whose condition codes are later inspected. |
| A3 | The 11/20 PSW answers only at the even address 177776; a byte reference to 177777 times out. SIMH answers both; CQKC uses the timeout to identify an 11/20. The 11/40 build answers both, as the 11/40 does. |
| A4 | Other SIMH 11/20 behaviours are the contract, and the random-program sweep compares them instruction by instruction: initial PSW 0 on START, the SBC/ADC/NEG flag rules, trap and interrupt ordering. |
| A5 | Traps and interrupts are taken only between instructions (bus-error aborts excepted, A2); the order of pending trap, T-bit and interrupt service is SIMH's, checked by `tests/traps.s` and the sweep. |
| A6 | KL11 output, PC11 and LP11 completions occur 100 counts after the register write (SIMH's `SERIAL_OUT_WAIT` and PTR/PTP `wait`). The microcode counts an instruction at its fetch and SIMH when it ends, so the device shows DONE from the 101st instruction after the write on, while its interrupt request is raised during the 100th and taken ahead of the 101st, both as in SIMH (`tests/ttwait.s`, `tests/lp11.s`). A wait of 0 (LP11 printing characters) completes within the writing instruction. The keyboard and the line clock come from host inputs and are not in lockstep with SIMH's wall-clock sources, so they are compared functionally, except in the UNIX boot lockstep, where the RTL's ticks are placed at the instructions where SIMH's clock interrupts arrived. |
| A7 | The console START switch acts only while the processor is halted; the harness halts it first. CONTINUE with HALT down executes one instruction. |
| A8 | A double bus error during a trap push (stack in non-existent memory) is not modelled beyond SIMH's red-zone halt; it is not tested. |
| A9 | Microcycle counts per instruction are a property of this microcode, not of KA11 timing; only instruction-count timing is compared. |
| A10 | The I/O page contains only the listed registers; every other I/O-page address times out. |
| A11 | PC11 and LP11 semantics follow SIMH `pdp11_pt.c` and `pdp11_lp.c` (the LP11 reports ERR without paper, prints the old character on an odd-byte buffer write, and drops bit 7): the reader reports ERR at end of tape or with no tape; the punch sets DONE (and ERR when no tape is attached) on completion; enabling IE with DONE or ERR set requests an interrupt. |
| A12 | While the KE11-A steps through an operation it holds the processor clock, as the real unit stretched the Unibus cycle that started it. No instruction or device count passes during the steps, so the instruction stream matches SIMH, which completes the operation at once. Results (AC, MQ, SC, SR) are SIMH's, including the divide that overflows after one step with SC = 15. |
| A13 | A disk transfer holds the processor (its clock is gated) while the whole word count moves, then sets DONE, so the burst and the interrupt fall between two counts as in SIMH's event service. A real NPR device interleaves its bus cycles with the processor's. |
| A14 | RKDS reports sector counter 0 (SIMH draws it from `rand()`); the RK11 format and inhibit-increment modes are not modelled; drives 1-7 are present but not attached. First Edition UNIX uses none of these. |
| A15 | Host-side terminals are always ready to accept output (SIMH's transmit flow control never stalls a line), and characters arrive at a pace the host chooses, not on SIMH's polling schedule. A received character or connection change that arrives while the processor is reading or writing a DC11 register waits one cycle. |
| A16 | Simulated time starts at 16667 counts, SIMH's value when the first instruction runs (its clock set-up advances the time by 1/60 s), so the RF11 platter starts at the same rotational position and the boot ROM's first transfer finishes on the same instruction. |
| A17 | The TC11 has one TU56 (units 0 and 1); units 2-7 read as not attached (select error), as SIMH's are with nothing attached. No write lock. A unit that runs off the reel reads as not attached until power-up. |
| A18 | The TC11 motion counters stop at the longest acceleration (2,500 lines) and deceleration (3,333 lines); SIMH's equations are never asked for longer ones, since each motion ends with an event at exactly that time. A read stores 0 in TCST's extended-data bits (SIMH takes them from the buffer word indexed by the memory address, 0 in 16-bit format). |
| A19 | A TC11 event that falls due during an instruction is processed while the processor sits at its service check before the next fetch, so a poll in that instruction sees the old state and an interrupt the event raises is taken before the next fetch, as in SIMH's loop. (The disks finish in the cycle after the count; UNIX does not poll them, so it does not show.) |
| A20 | KT11-D mode decoding: modes 01 and 10 of the PSW (supervisor and the unused mode, absent on the 11/40) have no page registers, so with management on every reference in them aborts as non-resident; SIMH's zeroed supervisor registers do the same. MMR1 (177574) and the D-space register addresses are not answered: the KT11-D has no MMR1 and no D space. |
| A21 | The 11/40 build is a KD11-A with a KT11-D; the KE11-E EIS (A24), the KE11-F FIS (A25) and the KJ11-A stack limit register (A23) are options. The KT11-D has no supervisor mode, no MMR1, no D space (A20). MAINDEC-CQKC identifies it as OPT.CP = 101404 (memory management, KW11-L, console, CPU type 04 = 11/40), 141404 with the EIS and 105404 with the stack limit register. Microcycle counts are not KD11-A timing (A9). A2 applies to writes that abort through the map as well: SIMH sets the condition codes before such a write. |
| A22 | The 11/40's stack limit (yellow zone, kernel mode) checks the write of an instruction whose destination is R6 in mode 1, 2, 4 or 6 (CLR (SP), INCB (SP)+, MOV x,-(SP), BIS x,-2(SP)), and pushes by JSR, MFPI and traps. Reads, deferred destinations (modes 3, 5, 7) and a source autodecrement do not trap. This is what MAINDEC-CQKC's 11/40 stack-overflow test requires; SIMH applies the 11/20's rule (any R6 autodecrement address, modes 4 and 5, read or write) to every model and fails that test. The SIMH comparisons on the 11/40 build keep the stack above 400. |
| A23 | KJ11-A stack limit register (11/40 build, bench `--kj11`): 177774 holds the limit in its high byte (the low byte reads 0; a write to the even byte alone is ignored, a write to 177775 sets the limit); RESET and power-up clear it. The yellow zone is below the limit + 400, checked as in A22. With the option, a kernel stack write in the A22 class or a JSR/MFPI push below the limit + 340 is a red-zone abort: the write is not made, SP becomes 4, and the trap through 4 leaves the old PC and PSW at 0 and 2 with no further yellow trap (MAINDEC-CQKC's stack-limit test and SIMH's 11/45). A trap or interrupt push into the red zone is not modelled. Without the option the 11/40 build keeps SIMH's fixed limit with no red zone. SIMH has no 11/40 with the register, so its 11/45 is the oracle (`oracle.py --kj11`) for programs that use only what the two share. |
| A24 | KE11-E EIS results and codes are SIMH's (`pdp11_cpu.c`): MUL's C when the product needs more than 16 bits; DIV's divide by zero (N0 Z1 V1 C1, no register written), overflow (V1, Z = C = 0, N the sign of the true quotient, no register written; 020000000000 / -1 included) and remainder with the dividend's sign; ASH/ASHC counts of 6 bits (32-63 shift right by 64 - count), V when the sign changes during a left shift, C the last bit out. With an odd register MUL and ASHC write the high word and then the low word to it, DIV the quotient and then the remainder. The step counts are this microcode's, not the KE11-E's (A9): MUL 23 microcycles after the operand fetch, DIV up to 51, ASH 4 and ASHC 8 plus one per shift. |
| A25 | KE11-F FIS results, codes and traps are SIMH's `fis11` (`pdp11_fp.c`, FPS = interrupt on overflow and underflow, rounding on): operands with exponent 0 are zero (FADD/FSUB return the other operand, or 0, unchanged; FMUL returns 0; FDIV of a zero dividend returns 0); the divisor is zero, and FDIV traps with N1 Z0 V1 C1 and no store, only when its exponent is 0 and its sign is set or its fraction is 0 (SIMH's dirty-zero cleaning), so an exponent-0 divisor with a fraction divides; an exponent difference of 32 or more returns the larger operand unchanged (SIMH's result for any difference above 26); the bits shifted out in the alignment borrow one unit from a subtraction (SIMH's 64-bit fraction); rounding adds one at the first guard bit. Overflow (exponent above 377: V1) and underflow (exponent 0 or less: N1 V1) store nothing, leave R and trap through 244, the lowest-priority trap. A stored result sets N and Z from it, V = C = 0, and R += 4. SIMH reads fac with a write check, so a read-only fac page aborts before anything changes; here the store's write aborts instead (the high word first), which differs only when the two words straddle a page boundary into a read-only page or an error trap would also be due. The step counts are this microcode's (A9): roughly 60-170 microcycles for FADD/FSUB, 140 for FMUL, 200 for FDIV. |
