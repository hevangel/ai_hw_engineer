# Intel 8080 functional specification

Primary sources are Intel's [September 1975 Microcomputer Systems User's
Manual](https://bitsavers.trailing-edge.com/components/intel/MCS80/98-153B_Intel_8080_Microcomputer_Systems_Users_Manual_197509.pdf),
chapters 2 and 4, and the [8080/8085 Assembly Language Programming
Manual](https://deramp.com/downloads/intel/8080-8085%20Programmers%20Manual.pdf),
especially the auxiliary-carry discussion on printed page 1-12. The later
manual resolves the early manual's misleading ANI auxiliary-carry description.
This design targets Intel 8080 instruction semantics, not AMD Am9080 or Intel
8085 flag behavior.

## Architecture and instruction scope

Seven 8-bit registers A, B, C, D, E, H, L; 16-bit pairs BC, DE, HL; 16-bit PC
and SP; 64 KiB memory and 256 separately addressed input/output ports.
Operands are little endian and address/pair arithmetic wraps at 16 bits.
PSW exposes sign at bit 7, zero at 6, auxiliary carry at 4, even parity at 2
and carry/borrow at 0. Bits 5 and 3 read zero and bit 1 reads one.

Implement all 256 opcode encodings (244 documented plus the 12 undocumented aliases below): movement, immediate and
memory operations, all ALU operations, DAA, rotations, pair arithmetic,
conditional/unconditional jumps/calls/returns, RST, stack/PSW, XTHL/XCHG,
SPHL/PCHL, I/O, HALT and EI/DI. Conditional branches consume all operands
regardless of the condition. CMP preserves A; INR/DCR preserve CY; DAD changes
only CY; rotations change only CY; CMA preserves flags.

Intel ANA/ANI clears CY and sets AC to the OR of bit 3 of the original
operands. It does not use the AND result's bit 3. XRA/XRI/ORA/ORI clear both
CY and AC. This differs from AMD's AC=0 and the 8085's AC=1 for AND.

PUSH decrements SP, writes high, decrements SP again, then writes low. POP
reads low then high, incrementing SP twice. CALL pushes the address after
both operand bytes; RST pushes the address after its opcode. XTHL exchanges
L/H with memory at SP/SP+1 without changing SP. The bus order is two reads (SP, SP+1), then H written to SP+1, then L written to SP (manual table, M4/M5). PUSH/POP PSW normalize
reserved bits. Exact post-instruction PC and next fetched instruction are
part of every instruction test.

## Implementation interface

`intel_8080` contains a combinational `intel_8080_alu` and a multi-step
controller. One rising edge is an implementation step. This initial milestone
is a functional reconstruction. Native T-state counts and SYNC/DBIN/WR/WAIT
pin waveforms are provided by the separate `intel_8080_native` top (see the
native section); electrical behavior and physical-chip equivalence remain
open (no physical traces were available). Scope is the 8080 chip and its verification; a computer,
board, operating system or firmware product is outside this design's scope.

| Port | Direction | Meaning |
|---|---|---|
| `clk`, `rst_n` | in | Implementation clock, synchronous active-low reset |
| `bus_req_o`, `bus_ready_i` | out/in | Transfer on rising edge with both high |
| `bus_write_o` | out | Write when high, read when low |
| `bus_addr_o[15:0]` | out | Memory address; I/O port replicated into both bytes |
| `bus_wdata_o[7:0]`, `bus_rdata_i[7:0]` | out/in | Byte transfer data |
| `bus_io_o` | out | Separate I/O space |
| `bus_intack_o` | out | Instruction byte supplied by interrupting device |
| `bus_status_o[7:0]` | out | Logical Intel status word, chapter 2 table 2-1 |
| `int_i`, `hold_i` | in | Level interrupt and bus-hold requests |
| `inte_o`, `hlda_o`, `halted_o` | out | Enable, bus-hold acknowledgement, HALT |
| `retire_o`, `fault_o` | out | Completion pulse and sticky model-validity fault |
| `pc_o[15:0]`, `sp_o[15:0]` | out | Architectural observations |
| `regs_o[55:0]`, `flags_o[7:0]` | out | Registers ordered A,B,C,D,E,H,L; normalized PSW |

Keep request, address, direction, space, status and data stable while stalled.
Architectural state does not advance until READY. Each write happens once on
acknowledgement. HOLD completes an outstanding transfer before asserting
HLDA; while held, requests and architectural progress stop. Releasing HOLD
resumes the instruction. At boundaries HOLD precedes interrupt acceptance.
This is a functional arbitration contract, not native HOLD pin timing.

Each `EI` enables INTE and defers interrupt acceptance through the following
instruction, as described by Intel's systems manual (chapter 4, EI).
**ASSUMPTION:** the manual describes the delay for an individual `EI`.
For consecutive `EI` instructions the pinned superzazu oracle sets a fresh delay
on each execution (the `0xFB` case and interrupt check in
[`i8080.c`](../../amd_am9080/references/superzazu/i8080.c)). The native
regression holds INT pending across `EI; EI; NOP` and checks the third opcode
fetch, the exact return PC at INTA and the first fetch at the RST 7 vector.

Reset clears PC and control state, INTE, HLDA, HALT, the EI delay, the injected-instruction flag and the internal-consistency fault. It
retains A/general registers, SP and flags (systems manual 2-14). Power-up
values of retained registers are unspecified; software must initialize them.
The physical active-high RESET requires at least three clocks; an eventual
pin adapter must map that to `rst_n`.

INT is accepted only at an instruction boundary when enabled, exits HALT,
disables INTE and fetches an externally supplied opcode without advancing PC.
EI recognition waits through the following instruction (systems manual EI
entry); DI disables immediately. RST interrupt injection and return to the
exact interrupted PC are required. The inherited controller also supports
three-byte CALL injection with operands from the interrupt source and no PC
increment; the Intel-specific evidence gap is tracked below.

## Validity boundaries and assumption ledger

Undocumented aliases (issue #319) execute like silicon and like the pinned
superzazu oracle: 08,10,18,20,28,30,38 are NOP; CB is JMP; D9 is RET; DD,ED,FD
are CALL. They are mapped by `canonical_opcode()` once, when the opcode byte is
latched at FETCH or IRQ_FETCH, so operand length (CB/DD/ED/FD read two operand
bytes) and bus cycles follow the canonical instruction. The raw byte stays in
`raw_op` for trace and formal use. `fault_o` is only an internal-consistency
guard (unreachable DECODE default; formal proves `!fault_o`). It is not an
architectural exception, and no opcode or injected instruction raises it.
Injected XTHL executes like memory-fetched XTHL.

Bus-visible contracts, all checked by `tb/tb_bus_order.sv` (`scripts/run_bus.sh`)
independently of the oracle:

* XTHL (manual instruction state table, pp. 2-16..2-19, pdf index 31): M1 fetch, M2 read SP,
  M3 read SP+1, M4 write H to SP+1, M5 write L to SP. The superzazu oracle writes
  the low byte first; final memory is identical, so `tb_software.sv` accepts
  either order for the two-write case and the manual order is asserted only by
  `tb_bus_order.sv`, UVM and formal.
* HALT (manual chapter 2 HALT/halt-state text, p. 2-15, fig 2-14): after HLT
  retires, `halted_o` is high, `bus_req_o` is low and `bus_status_o` holds 8Ah
  (the halt-acknowledge status latched by the 8228). HOLD during halt raises
  `hlda_o` with the same status and does not leave halt. INT with INTE=1 wakes
  the CPU: IRQ_FETCH reports 2Bh (interrupt acknowledge while halted), 23h
  otherwise. HALT entry, steady halt and wake are distinct in the traces.
* Injected instructions: the first byte is an interrupt-acknowledge cycle
  (23h/2Bh, `bus_intack_o`). Operand bytes of injected multi-byte instructions
  are read with status 03h (INTA and WO#, MEMR clear) and `bus_intack_o` high.
  Evidence, Intel 8080 Microcomputer Systems User's Manual, September 1975,
  8228 section p. 5-8: the read strobes "(MEM R, I/O R and INTA) are derived
  from the logical combination of the appropriate Status Bit (or bits) and the
  DBIN input", and "When using CALL as an Interrupt instruction the 8228 will
  generate an INTA pulse for each of the three bytes". The 8228 INTA strobe is
  status bit D0 with DBIN (Table 2-1, p. 2-6: D0 "should be used to gate a
  restart instruction onto the data bus when DBIN is active"), so D0 must be
  set in the second and third cycles as well. The manual does not print the
  complete status byte of those cycles: its status-word chart (p. 2-6 and
  p. 5-9) lists ten cycle types and none of them is an operand read of an
  interrupt instruction. MEMR clear is an inference: the manual's own INTA fetch
  word 23h is the instruction-fetch word A2h with D7 (MEMR) cleared and D0 set,
  and the same transformation of the memory-read word 82h gives 03h; with MEMR
  set, an 8228 would strobe memory and the interrupt port onto the bus
  together. PC is never incremented, exactly one transfer occurs per byte and an
  injected CALL pushes the interrupted PC.
* Reset retains A..L, SP and flags (manual p. 2-14); power-on values are
  unspecified and the native top owns the physical RESET pulse (>=3 clocks).

| Assumption or evidence gap | Independent evidence and validation | Status |
|---|---|---|
| SUB/SBB/CMP AC is complemented-addition carry; DCR AC is inverse nibble borrow | Pinned external superzazu `i8080_sub`, `i8080_cmp`, `i8080_dcr`; exhaustive ALU and original diagnostics | Validated; observed counts in report |
| Reserved PSW bits 5/3=0, 1=1; POP ignores them | Pinned external `i8080_push_psw`/`i8080_pop_psw`; opcode sweep and original diagnostic stack paths | Validated in opcode sweep and historical diagnostics |
| Three-byte injected CALL uses interrupt-source operands without PC increments | Intel systems manual p. 5-8 (three INTA pulses for an interrupt CALL, so all three bytes come from the interrupt port); AMD handbook 2-7/2-14; inherited UVM stream tests; `tb_native` injected CALL test with an 8228-style fixture | Manufacturer-supported for the byte source; PC not advancing is ASSUMPTION (not printed); historical device/software validation remains open |

| 12 undocumented aliases execute as NOP/JMP/RET/CALL | Pinned superzazu `i8080.c` lines ~684-698, 8192-case replay (all 256 opcodes x 32 flag states) | Validated against the oracle; not in Intel manual |
| XTHL write order H to SP+1 then L to SP | Manual state table pp. 2-16..2-19 (M4/M5); oracle disagrees on order only | Manual order chosen; oracle-blind order check in `tb_bus_order.sv` and formal |
| HALT status 8Ah held while halted, 2Bh on wake | Manual chapter 2 HALT, table 2-1 | Logical contract; native T-state timing in the native section below |
| Injected operand status 03h (D0 INTA set, D7 MEMR clear) with `bus_intack_o` | D0 set: systems manual p. 5-8 (8228 derives INTA from status and DBIN, and generates an INTA pulse for each of the three bytes of an interrupt CALL). Full byte 03h: not printed; inferred from 23h = A2h with MEMR cleared and D0 set, applied to 82h | D0 manufacturer-supported; byte value ASSUMPTION. Formal: every requested cycle with D0 set has `bus_intack_o`, every `bus_intack_o` cycle is 23h/2Bh/03h, operand cycles are 03h when injected and 82h otherwise. Replaced the earlier 82h contract, which an 8228 would decode as MEMR (review of 2026-12-01). Electrical INTA timing excluded |

Mark unresolved behaviors with `ASSUMPTION:` at their RTL implementation.
The external emulator is immutable and is never reconstructed from this RTL.
Historical diagnostics run from `run_all.sh` with their original bytes and
verified hashes. Passing ordinary diagnostics does not sign off the
multi-byte interrupt contract (its status byte is an inference, see above) or
excluded pin timing.

## Native bus top (`intel_8080_native`)

`src/intel_8080_native.sv` is a pin-level 8080 (machine cycles and T states) built around
the functional core `intel_8080` and its ALU. The core is the architectural engine and is
stepped exactly once per bus transfer; the native module adds the T-state sequencer and
the pins. The functional top and its ports are unchanged. Machine cycle and T-state
counts are in [timing_table.md](timing_table.md) (machine readable:
`scripts/i8080_timing.csv`, generated by `scripts/gen_timing.py` from the manual only).

### Pins and polarity

| Pin | Dir | Polarity / meaning |
|---|---|---|
| `clk` | in | One edge per T state (see phase abstraction) |
| `reset_i` | in | RESET, active high, minimum 3 clocks (p. 2-14, fig 2-13) |
| `ready_i` | in | READY, sampled at T2 and TW; low inserts TW |
| `hold_i` | in | HOLD request |
| `int_i` | in | INT, level, active high |
| `d_i[7:0]` | in | Data bus input: read data, interrupt instruction |
| `a_o[15:0]`, `a_oe_o` | out | A15..A0; `a_oe_o`=0 while the address bus floats |
| `d_o[7:0]`, `d_oe_o` | out | Data bus output (status in T1, write data); `d_oe_o`=1 only while driven |
| `sync_o` | out | High during T1 only; status word on `d_o` |
| `dbin_o` | out | High in T2, TW, T3 of read, fetch, stack-read, input and INTA cycles |
| `wr_n_o` | out | Active low in TW and T3 of write, stack-write and output cycles |
| `wait_o` | out | High in TW and in the halt state TWH |
| `hlda_o`, `inte_o` | out | HLDA, INTE |
| `tstate_o`, `retire_o`, `pc_o`, `sp_o`, `regs_o`, `flags_o` | out | Observation only, not chip pins |

The bidirectional data bus is split as `d_i` / `d_o` / `d_oe_o`. The testbench fixture
(`tb/tb_native.sv`) is an 8228 model: it latches `d_o` when `sync_o` is high and derives
MEMR, MEMW, IOR, IOW and INTA from the latched status word (Table 2-1, p. 2-6) with
DBIN and WR. I/O cycles put the 8-bit port number on both A7..A0 and A15..A8 (note 18).

### Phase abstraction

The chip uses two non-overlapping phases (phi1, phi2) from an 8224. This model uses one
`clk` edge per T state. Events the manual places on phi1 or phi2 are assigned to the
state in which they occur. Pins change after the edge that ends the previous state and
are sampled by the system at the edge that ends the state. Analog levels, set-up and
hold times, the 8224 and the electrical float of the buses are out of scope; "float" is
`a_oe_o`=0 and `d_oe_o`=0.

### States

`T1`: address on A, status on D, SYNC high. `T2`: READY and HOLD sampled, DBIN rises for
reads, write data replaces status. `TW`: while READY was low at the previous T2 or TW.
`T3`: data transfer; core step for most cycles. `T4`, `T5`: internal states present for
the opcodes of the manual state table (5-state M1: MOV r,r, INR/DCR r, INX/DCX, SPHL,
PCHL, PUSH, RST, Ccc, CALL, Rcc; XTHL M5 has 5 states; all other M1 have 4). DAD runs two
internal 3-state cycles (M2, M3) with no SYNC, no strobe and no memory access (note 8).
`TH`: HOLD rest state. `TWH`: halt state. After RESET the machine is in an idle state
until RESET is released, then T1.

Every machine cycle produces a real bus cycle that completes one core step; counts
are not a delay after retirement. The core steps at T3 (4-state M1 and ordinary cycles),
T4 (5-state M1), the second-to-last state of DAD, and T5 for the XTHL write, so the
core's internal DECODE and BOUNDARY clocks fall in states that are internal on the
chip. At T1 after an instruction the core sits in BOUNDARY and the sequencer predicts the
status (`t1_status`) with the same condition the core evaluates (INT, INTE, EI delay,
halted). This is a second copy of the core's BOUNDARY decision, so it is tied to the core
by a check on every such T1: on the next edge the core must request exactly the predicted
cycle (same status, address, and `bus_intack_o` equal to status D0), or for a predicted
halt cycle stay halted or have begun the 2Bh INTA. The check is a formal assertion in
`formal/intel_8080_native_props.sv` (bmc depth 32 only; induction would need the core's
internal EI-delay/opcode state) and a simulation monitor, `tb/native_predict_check.svh`,
active in `tb_native` and in every `tb_software -DNATIVE` run (33,971,320 checks during
CPUTEST). Mutants `native_predict_int` and `t_predict_int` (prediction from the raw INT
pin) are rejected by both.

### HOLD, HALT, INT, RESET

* HOLD is accepted when READY, HOLD and the T2/TW sample coincide (p. 2-13). For read,
  fetch, input and INTA cycles HLDA rises in T3; for write cycles it rises in the state
  after T3 (pp. 2-12, 2-13). The bus floats from the state after HLDA rises. T4/T5 of the
  cycle complete, then the CPU rests in TH. HLDA falls in the first state after HOLD is
  low, which is also the T1 of the next cycle (or TWH after a halt).
* HLT: M1 (4 states), then a halt cycle T1 (status 8Ah), T2, TWH (p. 2-14, figs 2-11,
  2-14). Anchor HLT = 7 is 4 + T1 + T2 + first TWH. TWH repeats while `wait_o` is high.
  Exit by INT with INTE set (T1 of an INTA cycle with status 2Bh), HOLD (return to TWH)
  or RESET.
* INT is synchronized by one flop and acted on at the end of an instruction. The INTA
  cycle is a 5-state M1 with status 23h (2Bh from halt); PC is not incremented. EI takes
  effect after the following instruction. INTE is cleared when the interrupt is taken.
  Operand bytes of an interrupt-supplied CALL/JMP/immediate are 3-state read cycles with
  status 03h, so the 8228 fixture raises INTA (not MEMR) for each of them (p. 5-8).
* One-clock INT pulses (`tb_native` test F): while running, a pulse is recognized only
  if it is present at the clock where the instruction ends; in the measured NOP stream 16
  of 64 pulse offsets were recognized (always at an instruction boundary) and 48 were
  lost without disturbing the program. While halted with INTE set, every one of 40 pulse
  offsets woke the CPU, because INT is evaluated in every halt state.
* RESET: re-clocked once; PC, INTE, HLDA and the sequencer clear, registers, SP and flags
  are retained (p. 2-14). SYNC, DBIN, WR_n and HLDA are idle from the third RESET clock.

### Native assumption ledger

| Assumption or unresolved case | Basis | Status |
|---|---|---|
| One clk edge per T state; phi1/phi2 offsets of DBIN, WR, HLDA collapse to state granularity | Manual figs 2-5, 2-6, 2-7, 2-9, 2-10 give edges within states; no physical traces | Abstraction; physical-chip trace equivalence is an open gate |
| INT sampling edge: INT is flopped every clock and the core acts on the value present at the end of the instruction (4-state M1 or 3-state last cycle: one state after the last T; 5-state M1: at T5 edge). Manual: latched in the last state of the instruction (p. 2-11) | Exact phi2 point not recoverable from the manual text | ASSUMPTION; INT must be held until INTA. Loss mode measured by `tb_native` test F: one-clock pulses are lost unless they cover the sampling clock (16 of 64 offsets recognized while running, 40 of 40 while halted) |
| Address bus during DAD internal cycles keeps the M1 address, D is not driven | Manual note 8 says no SYNC and no memory reference; address content not stated | ASSUMPTION |
| Address during the halt cycle is the PC after HLT | Manual shows PC OUT in the halt M2 (state table, HLT row) | ASSUMPTION on PC increment value |
| `d_oe_o` low during T4/T5 of read cycles; internal bus visible on D at T4/T5 for test only (note 3) is not modelled | Note 3 says test only | ASSUMPTION |
| WAIT is low while HLDA is high even in halt | Fig 2-14 does not show WAIT during hold | ASSUMPTION |
| HOLD during the halt T2 is ignored; accepted at the first TWH sample | Manual samples HOLD in T2 (table 2-2) but the halt cycle has no READY sample | ASSUMPTION |
| HOLD resume: first state with HLDA low is the T1 (or TWH) of the following cycle, no extra idle state | p. 2-13 says HLDA returns low after the next phi1 and processing resumes with the following cycle | ASSUMPTION |
| INT decided while the CPU rests in TH takes effect at the first boundary after the hold ends; INT arriving later in TH is seen after the next instruction | Not stated | ASSUMPTION |
| RESET shorter than 3 clocks still resets (out of specification, behavior undefined) | p. 2-14 minimum 3 clocks | ASSUMPTION; only widths 3 and 5 are tested |
| RESET leaves the core in a defined state within 2 clocks; outputs idle from the third clock | Fig 2-13 note: outputs reset immediately or some clocks later | Consistent with manual |
| CALL jam interrupts: the two operand bytes are read in 3-state cycles with status 03h after the 5-state INTA fetch, PC held | Systems manual p. 5-8 (INTA pulse for each of the three bytes); status byte and operand-cycle state count are not printed | D0 manufacturer-supported; 03h and 3-state operand cycles ASSUMPTION; `tb_native` test E checks 23h, 03h, 03h, three INTA strobes, no MEMR, push and ISR fetch |
| Alias encodings take canonical timing: NOP aliases 4, CB 10, D9 10, DD/ED/FD 17 | No manual timing exists; matches executed behavior | ASSUMPTION |

Open gate: no physical 8080 bus traces are available, so cycle-accurate equivalence with
silicon (including the items above) is not signed off. Timing evidence is the manual
state table, the per-instruction cycle and state counts of chapter 4, and the independent
checks in `scripts/run_native.sh`.

### Native verification (software, oracle bundle, formal, mutation)

- `scripts/run_native_software.sh` runs the 8192-case oracle bundle (256 encodings x 32 flag states), TST8080, 8080PRE and CPUTEST on the native top. `tb/tb_software.sv -DNATIVE` rebuilds the functional-core view from pins only: one transaction per T3, cycle type from the status byte latched at SYNC (Table 2-1), address from A, write data from D, read data from an 8228-style memory/I/O fixture, with READY low in a pseudo-random subset of states. Console, retirement counts, memory writes and state equal the C oracle.
- `formal/intel_8080_native.sby` (bmc depth 32, prove by k-induction depth 14, cover depth 60) checks legal T-state progression, SYNC only in T1, WR_n only in write windows and once per cycle, DBIN only in read windows, HLDA rise/fall boundaries and bus float, status/OE consistency, address stability, HALT wake, EI delay, XTHL M4/M5 order and bounded progress (READY low at most 2 clocks, HOLD at most 5). The EI-delay, T1 prediction, XTHL-order, one-core-step-per-cycle and bounded-progress assertions are checked in the bmc task only (`FV_PROVE` excludes them); they need core-internal invariants that are not stated. Alias equivalence is proven in the core props (`op == canonical_opcode(raw_op)`); the native top checks that the stored opcode is never an alias byte.
- `scripts/run_mutation.sh` applies mutants to copies of the RTL (SYNC held two states, WR_n repeated, DBIN extended, EI delay removed, HLDA early, HALT wake broken, XTHL order swapped, T1 prediction from the raw INT pin, HALT status changed, interrupt operand status 82h) and requires each to fail formal bmc or the native tests. `scripts/run_negative.sh` also runs the pre-#319 core under the native top and requires the native XTHL order check and the T1 prediction check to fail.
