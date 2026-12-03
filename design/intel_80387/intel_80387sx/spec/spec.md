# Specification: Intel 80387SX profile

Architecture, instruction set, numerics, exceptions and pointer images are those of the 80387, as specified in [../../intel_80387dx/spec/spec.md](../../intel_80387dx/spec/spec.md) (including the CPU interface N25 and assumptions P1–P3). The SX differs only in its host interface:

| Item | 387DX | 387SX |
| --- | --- | --- |
| Data bus | D31–D0 | D15–D0 |
| Package | 68-pin PGA | 68-pin PLCC |
| Host | 386DX | 386SX (and the selected IBM 386SLC) |
| Select | NPS1# = M/IO#, NPS2 = A31 | NPS1# = M/IO#, NPS2 = A23 |
| Ports | 800000F8h (CMD0# = 0), 800000FCh (CMD0# = 1) | 8000F8h/8000FAh (CMD0# = 0), 8000FCh/8000FEh (CMD0# = 1) |

## Module `intel_80387sx` (`src/intel_80387sx.sv`)

| Port | Dir | Meaning |
| --- | --- | --- |
| `clk`, `rst_n` | in | Clock (one bus state per clock, as the 386SX bus unit) and reset |
| `ads_n`, `w_r` | in | ADS# and W/R# from the 386SX |
| `nps1_n`, `nps2`, `cmd0_n` | in | M/IO#, A23 and A2 of the 386SX |
| `ready_n` | in | System READY# (the board ANDs READYO# into it) |
| `d_i`, `d_o`, `d_oe` | in/out | D15–D0; `d_oe` while the 387SX drives a read |
| `readyo_n` | out | READYO#: low in T2 of every 387SX cycle |
| `pereq_o`, `busy_n_o`, `error_n_o` | out | PEREQ, BUSY#, ERROR# |
| `cw_o`, `sw_o`, `tw_o`, `regs_o` | out | Architectural state for observation |

**Function.**
- **Cycle tracking.** The device follows every bus cycle from ADS# to READY#, including one pipelined successor (an ADS# during T2 starts the next cycle directly in T2), so it knows when its own cycles reach T2.
- **Its cycles.** It selects I/O cycles with A23 = 1 (NPS1# low, NPS2 high). CMD0# low selects the instruction port: a write carries the opcode, a read returns the status word. CMD0# high selects the data port.
- **Word pairing.** The 386 moves the opcode word and every operand doubleword as two 16-bit cycles, low half first. The device pairs them and hands the doubleword to the shared 80387 interface (`intel_80387_cpi`, unchanged from the 387DX). Data reads return the low then the high half of the current doubleword. Status reads are single cycles outside the pairing.

**Assumptions.**

| ID | Assumption | Evidence |
| --- | --- | --- |
| P4 | The 387SX has no A1 input, so it pairs the two halves of a doubleword by order: the first opcode or data cycle after a completed pair is the low half. Status reads do not take part | The 386SX moves 32-bit coprocessor operands as two 16-bit cycles at consecutive word addresses (it has a 16-bit bus); the order is the SX bus unit's. Lockstep runs of FPUTEST, FPUENV, Lua and MFTEST through the pins agree with the Bochs FPU |
| P5 | READYO# is asserted in the first T2 of every 387SX cycle (no wait states); STEN and the 387SX's own READYO# timing are not modelled (P3) | Function only; the datasheet's READYO# timing (240225) has not been sourced |
