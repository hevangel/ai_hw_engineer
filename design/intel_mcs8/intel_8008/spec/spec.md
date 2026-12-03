# Intel 8008 specification

Primary source: [Intel MCS-8 Users Manual, November 1973](../../../../references/intel_mcs8_users_manual_nov1973.pdf), especially the instruction section on scanned pages 11–17. Independent behavior cross-check: [SIMH i8008.c](../references/simh_i8008.c). Download URLs appear in the design README.

This synchronous functional core presents a 14-bit byte-addressed memory interface and a 5-bit I/O port interface. It does not recreate the 18-pin multiplexed bus, two-phase electrical timing, or READY timing. `ready=0` holds a memory or I/O transaction. `interrupt` substitutes `interrupt_opcode` for the next fetched opcode, including wake from HLT.

The programmer model contains A, B, C, D, E, H, L; carry, zero, sign, and even-parity flags; a 14-bit PC; and an eight-register circular address ring that includes the PC (seven usable return levels, see Address ring). Reset clears the programmer model and begins at address zero. Instruction addresses wrap within 16 KiB. Effective data address is `{H[5:0], L}`.

The original octal opcode matrix defines `11dddsss` register/memory moves, `10ooosss` ALU operations, `00ddd110` immediate loads, `00ddd000/001` increments/decrements, `00ooo100` immediate ALU operations, four rotates, jump/call/return families, restart vectors, and I/O. HLT encodings are octal 000, 001, and 377. Conditional jumps, calls, and returns come in false-sense (`0 cc c 0 …`) and true-sense (`1 cc c 0 …` for jumps and calls, bit 5 as shown for returns) variants: RFc is `000 c4c3 011`, RTc is `001 c4c3 011`, so opcode bit 5 alone selects the sense for returns. The core recognizes the documented RET aliases (octal `0dd7`/`0ddd111` group, `00xxx111`). Undefined encodings are treated as NOP.

Arithmetic carry is the ninth result bit, including subtraction borrow. Compare changes flags without changing A. Logical operations clear carry. Increment and decrement preserve carry. Rotates modify carry alone. Immediate loads (`LdI`/`LMI`) do not affect flags. Conditional branches use carry, zero, sign, or parity in that order, with true/false sense selected by the opcode. Jump and call always consume both address bytes. Restart pushes the following PC and branches to an eight-byte vector. After HLT retires, the PC points to the byte following the HLT instruction; an interrupt accepted from HLT pushes that PC, so a return lands on the byte after the HLT.

ASSUMPTION: Board-specific interrupt injection timing is outside the chip's programming specification. This core accepts the injected opcode at an instruction boundary and requires the controller to hold `interrupt` through one accepted cycle. A regression must exercise interrupt RST and return. Only the opcode byte is injected: a multi-byte `interrupt_opcode` fetches its remaining bytes from memory at the un-advanced PC instead of from a jammed bus. Board use is single-byte restart instructions, the historical Micral N mechanism.

## Address ring (issue #318, P0)

The 14-bit PC is one of eight address registers `ring[0..7]` selected by a 3-bit pointer (`sp` in the RTL, `pc = ring[sp]`). Source: MCS-8 Users Manual, "the program counter and stack are eight 14-bit registers arranged as a ring; one is the PC".

- Fetch advances only the current register.
- CAL (also a taken CFc/CTc), RST and an interrupt-injected RST leave the return address in the current register, increment the pointer (mod 8) and write the target into the new current register. The eighth nested call therefore overwrites the oldest register, i.e. the main program's PC: seven return levels are safe, the old model (separate PC plus eight slots) wrapped one level late.
- RET (all `00xxx111` aliases) and a taken RFc/RTc decrement the pointer. The register left behind keeps its value, which is the PC already incremented past the return opcode (modeled; see below). A not-taken conditional return changes nothing but the PC increment.
- With an injected RST the pushed value is the un-advanced PC (the jam does not increment the PC).
- Pops past the oldest entry (underflow) and more than seven pushes wrap modulo eight. Every physical slot is compared after every retired instruction by `tb/tb_ring.sv`.
- PC arithmetic wraps within 14 bits at 3FFFh, including operand bytes of one instruction straddling 3FFFh/0000h (directed programs `wrap_*`).

ASSUMPTION: the value left in a popped register (PC after the return opcode fetch) is derived from "PC increments during the fetch cycle", not from die analysis or captures. It is visible to software only after returning through more than seven levels (underflow). It is tracked as an open hardware-evidence item. Because both the RTL and `scripts/ref_ring.py` come from the same reading of the manual, agreement is oracle agreement, not hardware evidence. SIMH (`references/simh_i8008.c`, pinned, unedited) still has the separate PC plus eight slots deviation; the SCELBAL regression stays valid because `ref_ring.py scelbal` shows the manual-derived ring model produces the identical 200,000 instruction trace (SCELBAL reaches call depth 5), so the shared SIMH deviation is never exercised.

## Reset and startup

Physical 8008 (manual, power-on and START description): the part has no reset pin. Power-up leaves registers, flags, the ring pointer and all eight address registers undefined; the system holds the processor in the STOPPED state with INTERRUPT asserted so the first instruction (typically a jammed RST 0) loads the PC and starts execution. This depends on a defined jam at T1I, which the native interface (issue #318 P1) models.

This functional core instead provides a deterministic simulation convenience: `rst_n` low clears all registers, flags, ring pointer (0), all eight address registers (0) and starts FETCH at address 0. Software must not rely on any of these values; they are not a physical guarantee. Retained/unspecified after reset on silicon: general registers, flags, pointer, address registers other than what the startup jam establishes. HLT wake: an interrupt (injected opcode) wakes from HLT; `ready` is irrelevant while halted.

## Interrupt injection audit

Original protocol (manual, interrupt and T1I description): INTERRUPT is sampled at the end of an instruction cycle; the next cycle is T1I (instead of T1) and the external controller jams an instruction onto D0-D7 in the following states; the PC is not incremented for that fetch. A one-byte jam (usually RST) is the supported use. For multi-byte jammed instructions the controller must also supply the operand bytes in the following cycles (the PC stays un-advanced during the jammed fetch only).

This functional core supports exactly the one-byte case: `interrupt_opcode` replaces the fetched byte, the PC is not incremented, and the pushed address is the interrupted PC (exact return address, directed and differential tests). It is level-sensitive per fetch: while `interrupt_i` is held, every fetch (including the next instruction boundary) is a jam, so the controller must release it after one accepted fetch; there is no request latch, so a pulse that is not present at a fetch cycle is lost (a hardware controller latches it). Unsupported here, documented rather than faked: multi-byte jams (operands then come from memory, tested only as a documented limit), wait states during the jam beyond `ready`, and T1I state outputs. The native top (`intel_8008_native`, issue #318 P1) adds T1I, WAIT during the jam and STOPPED; it is audited by `tb/tb_int_audit.sv` (below).

Evidence: `tb_ring` injects 6 depths (0, 3, 6, 7, 8, 9 nested calls) and random single-byte jams (about 2 percent of instructions plus wake from HLT) with the full eight-slot state compared; `tb_top` covers RST from HLT and return to the byte after HLT.

## Opcode ledger

All 256 encodings are classified and counted in `opcode_ledger.md` (generated by `scripts/gen_opcode_ledger.py`; 228 documented, 22 alias, 6 undefined). Undefined: octal 042, 052, 062, 072 (rotate-column holes, NOP) and 070/071 (INR/DCR M). The INR/DCR M no-effect choice stays provisional: SIMH updates flags, no silicon evidence was found, so no guess is promoted to fact. Previously fixed out-of-bounds register indexing (r_waddr <= 6 assertion) and RTc decode are preserved and exercised for all 256 encodings in `tb_ring`.

ASSUMPTION: Undefined encodings have no architectural effect. This includes INR/DCR with `ddd=7` (octal 070/071): no register is written and no flag changes, while the PC still advances. SIMH instead updates the flags for those encodings with no register write — a documented divergence from the oracle. Tests must not rely on any undefined encoding.

## Native pin-level interface (issue #318, P1)

`src/intel_8008_native.sv` (`intel_8008_native`) wraps the functional core `intel_8008` (same ISA decode, datapath, flags and address ring; nothing is duplicated) in the 8008's multiplexed protocol. The core is committed exactly once per machine cycle, at the end of T3, with the bus byte as its memory, I/O or jammed-opcode input. T4/T5 only delay the next cycle, so architectural state matches the functional core (native SCELBAL reproduces the same 200,000-instruction trace).

Ports: `clk`, `rst_n`, `ready` (active high), `interrupt_i` (active high), `d_i[7:0]`, `d_o[7:0]`, `d_oe` (1: CPU drives D0-D7, otherwise the bench or board drives), `s[2:0]` = {S2,S1,S0}, `sync`, plus `retire`, `halted`, `pc_debug`, `a_debug`, `flags_debug`. Parameter `BOOT_STOPPED` (default 1) leaves reset in STOPPED as the silicon does; 0 starts at T1 with PC 0 (used by the SCELBAL runs).

State codes (manual State Control Coding, S2S1S0): WAIT 000, T3 001, T1 010, STOPPED 011, T2 100, T4 101, T1I 110, T5 111.

Clock abstraction (phi1/phi2): `clk` is one phase of the two-phase clock. Each state lasts two `clk` periods (phase 0, phase 1), `sync` is high in phase 0, WAIT and STOPPED last 2n periods. READY, INTERRUPT and D0-D7 are sampled at the edge that ends phase 1; values in phase 0 are ignored (tested with noise). Non-overlap, rise times, dynamic-memory refresh and the 200 ns INTERRUPT synchronization window are not modeled: the board must deliver a synchronous INTERRUPT.

Cycle protocol: T1 (or T1I when INTERRUPT is present at the start of an instruction fetch) outputs the low address byte; T2 outputs `{D7,D6}` cycle code and PCH (A13:A8); READY low at the end of T2 inserts WAIT states with `d_oe=0` until READY is high, then T3 (sampling READY only at T2/WAIT; READY at other times is ignored). T3 is a read (PCI/PCR, D driven by memory), or the single data write for PCW (CPU drives D, `d_oe=1`, exactly one T3 per write no matter how many WAIT states), or the I/O data for PCC. T4/T5 follow only where the instruction needs them; the D bus is released (`d_oe=0`) in T3 reads, WAIT, T4, T5 and STOPPED. Cycle codes follow the manual's column order D6 D7: PCI `{D7,D6}=00`, PCR `10`, PCC `01`, PCW `11` (OPEN: the transcription's column order is unconfirmed against silicon). PCC T1 carries A, T2 carries `{cc, 0, port[4:0]}` (INP port < 8 reads at T3, OUT port >= 8 has an idle T3).

Interrupt: INTERRUPT is sampled at the end of the previous cycle only when the next cycle is a fetch (it is ignored at every other boundary), producing T1I (S=110) at the un-advanced PC. The jammed byte is sampled in T3 like an instruction. Any operand bytes of a multi-byte jam come from memory (limit shared with the core). In STOPPED (after HLT, or after reset) INTERRUPT causes T1I. The jam consequently needs no level hold in the core: `int_cyc` is held for one cycle only.

States per instruction (ledger, `spec/native_ledger.md`, generated by `scripts/gen_native.py`, totals asserted equal to the manual's # of states): Lrr/INr/DCr/ALU r/rotates/RET/RST 5 (PCI 5); LrM/ALU M 8 (PCI 3 + PCR 5); LMr 7 (PCI 4 + PCW 3); LrI/ALU I 8 (3 + 5); LMI 9 (3 + 3 + 3); JMP/CAL 11 (3 + 3 + 5), conditional not taken 9 (3 + 3 + 3); RFc/RTc 5 taken / 3 not taken; INP 8 (3 + 5); OUT 6 (3 + 3); HLT 4 (T1 T2 T3 + first STOPPED state). ASSUMPTION: the manual gives totals only, so the split per cycle (for example LMr as PCI 4 + PCW 3, LrM as PCI 3 + PCR 5) is read from the manual's state table layout and keeps the manual totals; per-cycle splits are an open hardware-evidence item. Undefined encodings are NOPs of 5 states.

Migration from the functional interface: the memory/I-O strobes and `ready` handshake of `intel_8008` are replaced by the multiplexed bus. A board needs an address latch for T1/T2, a decoder of S0-S2 and SYNC (3205), and a T3 data multiplexer. Existing system benches keep using `intel_8008` unchanged (its new `cyc_type`, `exec_n`, `next_pci`, `next_halt` outputs are sideband for the wrapper and may be left unconnected, but a bench using `.*` must declare them).

Board bus path: `board/intel_8008_bus.sv` is the board-side counterpart used by SCELBI 8B and Micral N. It latches the low address in T1/T1I and the high address plus cycle code in T2, decodes the cycle (PCI/PCR memory read, PCC with port below 8 as input and 8 to 31 as output, PCW memory write), and drives D0-D7 in T3 reads. Strobes are single-clock pulses at the end of T3 together with `commit`. ASSUMPTION: boards never assert INTERRUPT and start at T1 with PC 0 (`BOOT_STOPPED=0`); the panel enable is the READY input, so it stops the CPU only at the next T2 and never mid-cycle.

SIM8-01 evaluation: the repository has `intel_3205` and `intel_3404`. `tb/tb_native_scelbal.sv` with `USE_SIM8=1` builds the address path from one 3205 (decodes S2S1S0: T1 and T1I enable the low-address latch, T2 the high-address latch) and four 3404 latches, as described in the manual's SIM8-01 section, and runs the same 200,000 SCELBAL instructions. Not covered: the SIM8-01 T3 anticipation flip-flop, switched data-bus pull-ups, I/O decoding, the READY single-step circuit, and the INP flag read at T4 into a 3404 (the native top does not drive D in T4/T5; the manual says the internal bus is visible there for testing).

Physical-oracle open items: the clock/phase abstraction and WAIT/STOPPED entry timing vs silicon, D6/D7 cycle-code order, state split per cycle, T4/T5 bus contents, power-on STOPPED sequence timing, and multi-byte jam timing. None is checked against silicon or die/logic-analyzer captures; the pin test is oracle agreement with a model written from the manual.

## Interrupt and reset audit of the native top (issue #318)

`tb/tb_int_audit.sv` (`scripts/run_int_audit.sh`, 100 checks) plays the interrupt controller the way the SIM8-01 logic does (INTERRUPT dropped when T1I is seen) and checks, against the manual's T1I and STOPPED description:

| Case | Expected (manual) | Checked |
|---|---|---|
| Reset | CPU STOPPED, no bus drive, no fetch until INTERRUPT | 40 clocks STOPPED, `d_oe=0`, PC 0 |
| RST n jam from STOPPED, n = 0..7 | T1I fetch at the un-advanced PC, next fetch at n*8, exactly one jam read | all 8 vectors |
| HLT then wake | NOP jam wakes into PC 0 (HLT); RST 3 jam at PC 1 then vector 18h | fetch log |
| READY low during the T1I cycle | 5 WAIT states, one jam read, vector 28h | wait count, fetch log |
| INTERRUPT raised while LAI executes | LAI and its immediate complete, T1I at PC 2, A = 11h at the vector | fetch log, A |
| INTERRUPT held | every instruction boundary is T1I, no ordinary fetch while held, normal fetch after release | fetch log |
| Reset while running | back to STOPPED, PC 0, bus released | state |

Simulation reset versus physical guarantee: `rst_n` is a simulation and board convenience. Silicon has no reset pin; the power-on state of registers, flags, pointer and address ring is undefined and only the STOPPED-plus-jam start is a documented guarantee. Held INTERRUPT is level sensitive in this model (repeated T1I); a board must release it after T1I, as the SIM8-01 does.

Unsupported multi-byte jam cases, stated explicitly: a jammed two- or three-byte instruction (for example a jammed `JMP` or `LAI`) fetches its operand bytes from memory at the un-advanced PC in both the core and the native top. The manual leaves operand supply to the external controller; no controller model supplies operands and no test relies on it.

## Assumption ledger

| ID | Assumption | Where | Status |
|---|---|---|---|
| A1 | INR/DCR M (octal 070/071) and octal 042/052/062/072 are full NOPs; SIMH updates flags for 070/071 | RTL `ASSUMPTION:` comment, opcode ledger, formal F1 | Provisional, no silicon evidence |
| A2 | Value left in the popped ring register after RET is PC + 1 of the RET | ring model, `tb_ring` | Manual-derived, not silicon-checked |
| A3 | Per-cycle state split (for example LMr as PCI 4 + PCW 3) | `spec/native_ledger.md` | Totals match the manual; split assumed |
| A4 | Cycle code bit order `{D7,D6}` per the transcription's "D6 D7" column order | native top | Open |
| A5 | One `clk` = one phase; each state is two `clk` periods with SYNC high in phase 0; INTERRUPT synchronous | native top | Abstraction, not electrical timing |
| A6 | `rst_n` clears all state; silicon power-on state is undefined | core, native top | Simulation convenience only |
| A7 | Held INTERRUPT re-jams at every boundary (no request latch in the CPU) | native top, `tb_int_audit` | Manual-consistent, not silicon-checked |
| A8 | Multi-byte jam operands come from memory | core, native top | Unsupported case, documented |
