# 2026-11-30 — x87 benches: FRSTOR register check compared pointers

**Design:** `design/intel_8087` (shared x87 controller) and its 80287 and 80387 benches: `intel_8087/tb/test_8087.cpp`, `intel_80287/tb/tb_80287_extra.hpp` and `intel_80387/intel_80387dx/tb/tb_80387.cpp`.
**Found by:** the full regression gate run for the 386 native-coprocessor work. The 8087, 80287 and 80387 regressions all reported FAIL on their FSAVE/FRSTOR register checks.

## What broke

The checks compared the 640-bit `registers_o` port with a saved copy using `==`, as in `b.d.registers_o==regs`.

In Verilator 5.020 that port is a `VlWide<20>`. `VlWide` has no `operator==`, but it does convert implicitly to `EData*`. So the expression compared two array addresses, and it was false whatever the register contents were.

The design was correct:
- a byte-wise compare of the restored registers matches the saved image;
- the tags and the control word were already compared as scalars, and they matched.

## Why verification missed it

The `==` compiles without a warning, because it is a pointer comparison and not a type error.

The failure did not show earlier either:
- each bench stopped at its first `-Wall` error;
- earlier gates ran the 386 lockstep benches, not the x87 regressions.

This gate also fixed that `-Wall` error, a width-expansion warning in `intel_8087_trans.sv` line 119. That let the regressions reach the check for the first time in this environment.

## Fix and re-verification

- **Fix:** all three checks now use `std::memcmp` over `sizeof regs`.
- **Width fix:** the `trans.sv` subtraction is now written at 64 bits, with the same value.
- **Rerun:** the 8087, 80287 and 80387 regressions pass, with exit code 0.

## Prevention

- Compare Verilator wide signals (`VlWide`) byte-wise, or word by word. Never use `==` on them.
- A regression that stops at a build error counts as a failed gate step, not a skipped one. The gate summary records each step's exit code.
