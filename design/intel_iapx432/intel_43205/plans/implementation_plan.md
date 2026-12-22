# Implementation Plan: intel_43205

Stages are ordered so that each one uses only settled parts of the [specification](../spec/spec.md). K numbers refer to its ledger. A stage is done when its checks run in `scripts/run_all.sh`.

| Stage | Module | Content | Blocked by | Status |
| --- | --- | --- | --- | --- |
| 1 | `intel_43205_ecc` | Check bits, syndrome, correction, Force Bad ECC | K3 kept as a parameter | Done |
| 1 | `intel_43205_addr_map` | Address recognition, partial RAMs, SLAD order | K4, K5, K13, K14 adopted | Done |
| 2 | `intel_43205_regs` | Registers 00 to 12, INIT loading, warm and cold start, access rights, command decode, update ports for later stages | K15 to K19 adopted | Done |
| 3 | `intel_43205_refresh` | Refresh timer and address counter, order of service, scrub decisions, Clear Memory sweep | K20 to K24 adopted | Done |
| 4 | `intel_43205_storage` | SLAD cycle, read-modify-write of one word, spare bit, refresh and clear cycles, order of service | K26 to K28, K32 adopted | Done |
| 4 | `intel_43205_array_cmd` | Commands 14 to 16, 18, 19 and the array read of 1B | K29 to K31 adopted | Done |
| 4 | `intel_43205_array_map` | Partial RAM remapping and SLAD order, split from the address map so that refresh and commands use it too | K25, K30 adopted | Done |
| 5 | `intel_43205_bus_monitor` | Message framing, grants, reply order, timeout, parity | K36 adopted | Done |
| 5 | `intel_43205_bus` | Request queue, accesses of 1 to 16 bytes, register accesses, RMW lock, replies | 43204 J8 to J10; K33 to K35, K37, K38 adopted | Done |
| 5 | `intel_43205_core` | All finished blocks connected, without pads, error reporting and recovery | - | Done |
| 6 | `intel_43205_errors` | Error reporting, SLAD FRC and buffer check (ABCHK), Test Detection, bus switching, shadowing, retry, staging in the permanent error window | 43204 J1 | Next |
| 7 | `intel_43205` | Top level with the documented pads | All above | Open |

Commands are only decoded in stage 2. Each one takes effect through an error report or a storage cycle, so their sequencing belongs to stages 4 and 6.

The bus monitor holds nothing specific to the MCU, so the 43204 can use it as it is. The error report lines of stage 6 should also be written for both chips.

The storage controller works on one 4-byte word at a time. The bus side splits longer accesses into words. Ripplemode reads (Device Type bit 7) and the row crossing check (bit 9) are not built; without Ripplemode every word is its own cycle, so no cycle crosses a row.

## Decisions

- One clock (CLKA) with clock enables. The two-phase scheme is not reproduced inside the chip.
- INIT is a synchronous, active-high pin on the chip. Blocks use `rst_n`.
- Undocumented timing becomes a named parameter with an `ASSUMPTION:` comment, never a hidden constant.
- Constants and unpacked types must parse in Yosys 0.33 as well as the pinned version, so matrices are flat vectors.
