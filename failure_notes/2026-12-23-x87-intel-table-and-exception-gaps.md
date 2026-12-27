# 2026-12-23 — x87 family: special operands, unmasked exceptions and pointers

**Design:** `design/intel_8087` (shared by the 8087, 80287 and 80387), `design/intel_80387/intel_80387dx`, `design/intel_80386/intel_80386dx`, `design/intel_80486dx`.
**Found by:** an external source audit with its own probes, [hevangel/ai_hw_engineer#601](https://github.com/hevangel/ai_hw_engineer/issues/601). Its oracles are the build host's x87 for the 80387 and Intel's published tables for the 8087 and 80287.

## What broke

| Area | Defect |
| --- | --- |
| All variants | `FICOMP m16` popped twice. `FBLD` lost the sign of zero. |
| 80387 | `F2XM1`, `FYL2X` and `FYL2XP1` sent zero, negative, infinite, NaN and denormal operands to the series, and results outside the exponent range were not reported. A blocked instruction still reported P, U, O or Z and C1. An incomplete `FPREM` changed C0, C1 and C3. Tininess was judged before rounding. `FXTRACT` stack faults were wrong. |
| 8087, 80287 | Short and long denormals were normalized on load, and unnormals were normalized in products and sums. Unnormal stores, `FRNDINT`, pseudo-zero compares, `FXTRACT` and `FSCALE` of infinity, a full stack in `FPTAN`, P with an unmasked overflow and D before I did not follow Intel's tables. The 80287 never showed status bit B. |
| 386 and its 387 bridge | A store blocked by an unmasked exception still wrote memory, with bytes left from an earlier instruction. |
| 80486DX pipeline | An unmasked error was never delivered: waiting ESC instructions ran, and `FWAIT` stopped the CPU. Exception pointers held offsets in real mode and always named DS. |

## Why verification missed it

- **The oracle bench chose easy cases.** It ran 46 instruction forms, always with every exception masked and at most two registers in use. `FICOMP` and `FBLD` were not on the list. Logarithms used only ordinary operands, and U, O and P were left out of the comparison.
- **An expectation repeated the RTL.** The 8087 bench expected the smallest denormal to load in normal form. Intel's table S-24 says it loads as an unnormal. Nothing cited a source for that check.
- **The host cannot judge the 8087.** Unnormals and the exception order changed with the 80387, so those rules need Intel's tables, and only a few entries were tested.
- **The bridge shared an assumption with the CPU.** Both sides took "a store instruction" to mean "a store will happen", so they agreed with each other.
- **The pipeline spec listed error delivery as open,** but nothing tested what software would see.

Extending the host bench then found one defect that the audit had not: `FSCALE` of a denormal by zero reported an underflow when U was unmasked.

## Fix and re-verification

- The shared controller, ALU, series unit and conversion functions follow the host (80387) or Intel's tables (8087, 80287). The sources are cited at each rule.
- The bridge enters its store phase only if the instruction wrote its image. The 386 leaves the instruction when BUSY# goes inactive without PEREQ, after having seen BUSY# active. The 80387SX drives BUSY# one clock later than the DX bridge, so testing the level alone would have skipped good stores.
- The pipeline raises vector 16 when CR0.NE is set. Otherwise it drives FERR# and holds the instruction until an interrupt, or runs it when IGNNE# is low. Pointers are linear in real and virtual-8086 mode, and selector and offset in protected mode.
- Results are in the reports of the four designs. All the audit's probes match except the two items under "Left open".

## Prevention

- `design/intel_80387/intel_80387dx/tb/tb_80387.cpp` now runs 62 forms. A third of the cases use random unmasked exceptions and an almost empty, half full or full stack. Every status bit is compared, and the logarithms get every operand class.
- `intel_tables()` in `design/intel_8087/tb/test_8087.cpp` checks each corrected rule against its table, for the 8087 and the 80287.
- `design/intel_80386/intel_80386dx/scripts/run_x87_traps.sh` runs eight kinds of blocked store on the core and on the 386SX pins. It fails on the old RTL.
- `design/intel_80486dx/tb/fpu_rom.s` checks error delivery and pointers in all three modes.
- **Rule:** a check of a numeric special case cites the table or measurement it comes from. An oracle bench lists what it does not compare, and every exclusion needs a reason.

## Left open

- `FLD m32` and `FLD m64` of a denormal with D unmasked: the 80387 manual loads the value before the trap, and the host does not. The RTL follows the manual (80387 spec, A8).
- The remainder of an incomplete `FPREM` or `FPREM1`, and U with it, depends on the implementation (80387 spec, A1).
