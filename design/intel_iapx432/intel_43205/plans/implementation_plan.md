# Implementation Plan: intel_43205

Stages are ordered so that each one uses only settled parts of the [specification](../spec/spec.md). K numbers refer to its ledger. A stage is done when its checks run in `scripts/run_all.sh`.

| Stage | Module | Content | Blocked by | Status |
| --- | --- | --- | --- | --- |
| 1 | `intel_43205_ecc` | Check bits, syndrome, correction, Force Bad ECC | K3 kept as a parameter | Done |
| 1 | `intel_43205_addr_map` | Address recognition, partial RAMs, SLAD order | K4, K5, K13, K14 adopted | Done |
| 2 | `intel_43205_regs` | Registers 00 to 12, INIT loading, warm and cold start, access rights, command decode, update ports for later stages | K15 to K19 adopted | Done |
| 3 | `intel_43205_refresh` | Refresh timer and address counter, order of service, scrub decisions, Clear Memory sweep | K20 to K24 adopted | Done |
| 4 | `intel_43205_storage` | SLAD cycle sequence, read-modify-write of partial words, Clear Memory, Access ECC Bits | Cycle sequence (K10); buffer check | Next |
| 5 | `intel_43205_bus` | Request reception, reply queue, arbitration, parity, timeouts | Reply latency, lock size (K10) | Open |
| 6 | `intel_43205_errors` | Error reporting, bus switching, shadowing, retry | 43204 J1 | Open |
| 7 | `intel_43205` | Top level with the documented pads | All above | Open |

Commands are only decoded in stage 2. Each one takes effect through an error report or a storage cycle, so their sequencing belongs to stages 4 and 6.

Stage 5 shares arbitration, parity and the error report lines with the 43204. Those blocks belong in one place used by both chips.

Stage 4 must start a timed refresh within 40 clocks and end any cycle within 30, mark Clear Memory cycles as refreshing all banks (K24), and send the refresh address through the partial RAM remapping (K25). Clear Memory gives it a speed target: 3 to 5 clocks a word.

## Decisions

- One clock (CLKA) with clock enables. The two-phase scheme is not reproduced inside the chip.
- INIT is a synchronous, active-high pin on the chip. Blocks use `rst_n`.
- Undocumented timing becomes a named parameter with an `ASSUMPTION:` comment, never a hidden constant.
- Constants and unpacked types must parse in Yosys 0.33 as well as the pinned version, so matrices are flat vectors.
