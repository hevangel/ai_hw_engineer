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
from this generic cell count. The first milestone covered the ALU alone. See the [next steps](../plans/implementation_plan.md).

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
The core tests below exercise the integrated path.

## Integrated MMX execution

The PENTIUM_II build executes MMX binaries through P6 instruction fetch,
decode, the reorder buffer and the system sequencer. The sequencer
drains older work, reads mapped x87 operands and commits the result
after any required memory transfer. This prioritizes correctness over
throughput. There is no new parallel MMX issue port.

| Check | Result |
| --- | --- |
| Unicorn lockstep | 14 images passed. All 44 packed operations ran with register and memory operands across eight seeds. The shift image completed 241 instructions. The FXCH redirect image had one misprediction. |
| Protected mode | 12 self-checking images passed. Coverage includes CR0.EM and TS, pending #MF, rejected forms, FNSAVE/FRSTOR, ring 3 #AC, page faults and low unpack at a page boundary. |
| Shared protection suite | 313 directed programs passed on the MMX build. The default Pro configuration also passed core lint. |
| Historical software | The FreeDOS loader, kernel and FreeCOM fixtures passed. VER returned to the prompt after 2,288,474 instructions and 5,841,836 clocks in core lockstep. |
| Integrated synthesis checks | Yosys with slang elaborated p6_front and p6_sys with MMX enabled, checked for latches and reported zero structural problems. The serial x87 math assist is a black box in the system check. |

A first implementation wrote part of a MOVQ at 6FFCh before faulting
on the missing page at 7000h. The split-store handler detected the
damaged sentinel and failed. Probing translation before the first
transfer fixed it. The test now reaches its success HLT after 437
clocks. The low-unpack test separately checks that a four-byte operand
at the same address succeeds before a subsequent MOVQ raises #PF.

FreeDOS exercises compatibility through the shared core with a test
BIOS. It provides no evidence of MMX dispatch or SL264 cartridge boot.
CPUID and reset identity still match the Pro. Cache sizes, clocks,
C0-specific behavior and the cartridge bus remain open. The current
performance counters omit sequencer work from some micro-op counts.
No Pentium II timing claim follows from these clock counts. Unit proofs
do not prove the full pipeline or concurrent page-table changes.
