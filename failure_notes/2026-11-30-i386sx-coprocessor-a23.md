# 2026-11-30 — 386SX: coprocessor cycles did not drive A23

**Design:** `design/intel_80386/intel_80386dx/src/intel_80386sx_bus.sv` (386SX bus unit).
**Found by:** the first lockstep run with the 80387SX on the 386SX pins
(`intel_80387sx`, decoding NPS2 = A23). The device saw no coprocessor cycles,
so FNINIT did nothing and the #MF scenario hung.

## What broke

The 386 core addresses the coprocessor at I/O address 800000F8h. The 386DX
puts that on A31. The 386SX has only A23-A1, and the Intel386 SX datasheet
says it drives A23 high for coprocessor cycles (8000F8h). The SX bus unit
passed `addr_i[23:1]` through unchanged, so A23 stayed low and the cycle went
out as I/O port 00F8h.

The same review found two smaller pin errors:
- halt and shutdown special cycles used the core's byte address instead of
  the datasheet encoding (halt: byte address 2, shutdown: byte address 0);
- the 387SX model treated an ADS# in the last T2 of a cycle as a new T1
  instead of a pipelined cycle that starts in T2.

## Why verification missed it

The earlier SX FPU and #MF runs passed, but the bench did not decode the
coprocessor from the pins. It caught the core's coprocessor transaction at the
core port and forwarded it to the 80387 model (`npx_wr_i`/`npx_rd_i`). The pin
address never mattered, so a wrong A23 was invisible. The SX coprocessor
interface was an assumption that a test appeared to cover but did not.

## Fix and re-verification

- SX bus: A23 = `addr_i[23] | (io_i & addr_i[31])` for normal cycles; special
  cycles drive byte address 2 (halt) or 0 (shutdown) on both DX and SX.
- Under `BUS_SX`, the bench now instantiates `intel_80387sx` on the pins and
  no longer forwards core transactions. It counts and reports 80387SX bus
  cycles, so a run with zero coprocessor cycles is visible.
- Re-verification: see `design/intel_80387/intel_80387sx/report/final_report.md`.

## Prevention

- A bus-variant test that claims to cover an external device must drive that
  device from the variant's pins, not from the core's transaction port.
- Each lockstep run prints a per-device cycle count; a scenario that uses the
  device must check that count is non-zero.
