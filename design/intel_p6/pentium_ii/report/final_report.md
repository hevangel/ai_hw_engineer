# SL264 packed execution milestone

Run `YOSYS=yowasp-yosys bash scripts/run_all.sh` from this directory.
On x86-64 Linux with Verilator 5.054 and YoWASP Yosys 0.72 the following
checks passed together.

| Check | Observed result |
| --- | --- |
| Verilator lint | Clean with -Wall |
| Yosys SAT | Eight byte operations proven for arbitrary inputs, including valid |
| Native MMX | 201,564 directed and seeded vectors plus 524,288 exhaustive byte tests. All 725,852 results agreed |
| Opcode coverage | 44 recognized, 212 rejected with result zero |
| Generic synthesis | 20,285 cells before ABC mapping. Structural checks passed before and after synthesis |

The test assembles native instructions by mnemonic, uses MM0 and MM1
and runs EMMS after each result. The modern host checks packed results
only. Eight byte proofs use a ninth carry or sign bit to detect overflow
independently of the RTL's integer clamp. They cover PADDB, PSUBB,
PADDUSB, PSUBUSB, PADDSB, PSUBSB, PUNPCKLBW and PUNPCKHBW.

The combinational multiplier, shifter and output selection have no
timing constraint yet. No frequency, latency or area on silicon follows
from this generic cell count. CPU decode, MMX/x87 aliasing, memory
operands, exceptions, retirement, cartridge buses and historical software
execution remain open. See the [next steps](../plans/implementation_plan.md).
