# Intel 8051 / MCS-51 Microcontroller Family

**First introduced: 1980** (Intel *MCS-51 Family of Single Chip Microcomputers Architectural Overview*, Order No. `210948`).

Parameterized synthesizable SystemVerilog implementation of the Intel MCS-51 family (`8051`, `8031`, `8052`) in [`src/intel_8051_core.sv`](src/intel_8051_core.sv): Harvard architecture with separate 16-bit program and external data buses, bit-addressable Boolean processor, full SFR map (including 8052 Timer 2 SFRs), Timers 0/1 (Modes 0/1/2), full-duplex UART (`SCON`/`SBUF`), and two-level priority interrupts (`INT0#`, `TF0`, `INT1#`, `TF1`, `UART`).

## Why It Is Important

The Intel 8051 became one of the most widely deployed microcontroller architectures in history, hosting ROM BASIC-52 boards, development monitors (PAULMON), keyboards, industrial controllers, and embedded systems.

## Documents

- Specification & assumption ledger: [spec/spec.md](spec/spec.md)
- Verification report: [report/final_report.md](report/final_report.md)

## Verification

```sh
sh design/intel_8051/scripts/run_all.sh
```
