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

## MMX decode and physical x87 writeback

The same command now exercises the wrapper as well as the original ALU.
The host sequence starts with FLDPI and FLDZ, then uses MOVQ from MM7
to MM3, PADDB, a nonzero store and EMMS. All eight physical register
images, TOP and empty bits matched the native snapshots at each step.

| Check | Result |
| --- | --- |
| Opcode and ModR/M pairs | 65,536 checked, 12,608 accepted at this interface, including 256 ignored ModR/M values for EMMS |
| Memory descriptors | 8,832 load forms and 384 store forms |
| Immediate shifts | All 16,384 combinations of eight operations, eight destinations and 256 counts passed |
| Retirement | SAT safety proof passed alongside the eight byte proofs |
| Synthesis | 22,334 generic cells for the complete standalone unit, including the ALU, with no structural errors |

The original 725,852 ALU comparisons still pass. The execution bench
provides operands directly and applies write enables to a test register
image. Memory descriptors do not establish bus or page-fault behavior.
Prefix and length decode, actual P6 register mapping, save/restore,
exception delivery, replay and processor integration remain open.
