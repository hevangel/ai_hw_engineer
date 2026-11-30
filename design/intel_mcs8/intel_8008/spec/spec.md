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

This functional core supports exactly the one-byte case: `interrupt_opcode` replaces the fetched byte, the PC is not incremented, and the pushed address is the interrupted PC (exact return address, directed and differential tests). It is level-sensitive per fetch: while `interrupt_i` is held, every fetch (including the next instruction boundary) is a jam, so the controller must release it after one accepted fetch; there is no request latch, so a pulse that is not present at a fetch cycle is lost (a hardware controller latches it). Unsupported here, documented rather than faked: multi-byte jams (operands then come from memory, tested only as a documented limit), wait states during the jam beyond `ready`, and T1I state outputs. These are addressed by the native top (`intel_8008_native`, issue #318 P1).

Evidence: `tb_ring` injects 6 depths (0, 3, 6, 7, 8, 9 nested calls) and random single-byte jams (about 2 percent of instructions plus wake from HLT) with the full eight-slot state compared; `tb_top` covers RST from HLT and return to the byte after HLT.

## Opcode ledger

All 256 encodings are classified and counted in `opcode_ledger.md` (generated by `scripts/gen_opcode_ledger.py`; 228 documented, 22 alias, 6 undefined). Undefined: octal 042, 052, 062, 072 (rotate-column holes, NOP) and 070/071 (INR/DCR M). The INR/DCR M no-effect choice stays provisional: SIMH updates flags, no silicon evidence was found, so no guess is promoted to fact. Previously fixed out-of-bounds register indexing (r_waddr <= 6 assertion) and RTc decode are preserved and exercised for all 256 encodings in `tb_ring`.

ASSUMPTION: Undefined encodings have no architectural effect. This includes INR/DCR with `ddd=7` (octal 070/071): no register is written and no flag changes, while the PC still advances. SIMH instead updates the flags for those encodings with no register write — a documented divergence from the oracle. Tests must not rely on any undefined encoding.
