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
is a functional reconstruction; native two-phase clocks, original T-state
counts, SYNC/DBIN/WR/WAIT pin waveforms and electrical behavior require
further chip work. Scope is the 8080 chip and its verification; a computer,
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
  are ordinary memory-read cycles on the chip (status 82h); the 8228 supplies
  the INTA strobes, which this model keeps as `bus_intack_o` for the system
  controller. PC is never incremented, exactly one transfer occurs per byte and
  an injected CALL pushes the interrupted PC.
* Reset retains A..L, SP and flags (manual p. 2-14); power-on values are
  unspecified and the native top owns the physical RESET pulse (>=3 clocks).

| Assumption or evidence gap | Independent evidence and validation | Status |
|---|---|---|
| SUB/SBB/CMP AC is complemented-addition carry; DCR AC is inverse nibble borrow | Pinned external superzazu `i8080_sub`, `i8080_cmp`, `i8080_dcr`; exhaustive ALU and original diagnostics | Validated; observed counts in report |
| Reserved PSW bits 5/3=0, 1=1; POP ignores them | Pinned external `i8080_push_psw`/`i8080_pop_psw`; opcode sweep and original diagnostic stack paths | Validated in opcode sweep and historical diagnostics |
| Three-byte injected CALL uses interrupt-source operands without PC increments | Existing AMD handbook 2-7/2-14 and inherited UVM stream tests; Intel 1975 programming manual chapter 5 permits externally supplied instructions but does not fully specify subsequent bus cycles | Provisional; Intel-specific historical device/software validation remains open |

| 12 undocumented aliases execute as NOP/JMP/RET/CALL | Pinned superzazu `i8080.c` lines ~684-698, 8192-case replay (all 256 opcodes x 32 flag states) | Validated against the oracle; not in Intel manual |
| XTHL write order H to SP+1 then L to SP | Manual state table pp. 2-16..2-19 (M4/M5); oracle disagrees on order only | Manual order chosen; oracle-blind order check in `tb_bus_order.sv` and formal |
| HALT status 8Ah held while halted, 2Bh on wake | Manual chapter 2 HALT, table 2-1 | Logical contract; native T-state timing is future work |
| Injected operand status 82h with logical INTA strobe | Manual: 8228 supplies INTA, chip performs memory-read cycles | Logical contract; electrical INTA timing excluded |

Mark unresolved behaviors with `ASSUMPTION:` at their RTL implementation.
The external emulator is immutable and is never reconstructed from this RTL.
Historical diagnostics run from `run_all.sh` with their original bytes and
verified hashes. Passing ordinary diagnostics does not sign off the
provisional multi-byte interrupt contract or excluded pin timing.
