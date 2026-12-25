# 82378IB: DMA mask registers read zero

## What broke

Ports 0Fh and DEh of the 82378IB model returned 00h. The chip's mask registers
are read/write: bits 3:0 give the four channel masks and are all set by reset
(82420 PCIset data book, 4.2.6 and table 4-35). Software that saves and
restores the masks would have unmasked every channel. Found by comparing
register reads with 86Box.

## Root cause

The DMA blocks reuse the repository's 8237A, where register Fh is write only.
The integration was checked for what the SIO adds in new registers, not for
registers it *changes* in the reused core. No testbench read either port: the
block and pin tests wrote the masks and observed DMA behaviour.

## Fix

`intel_8237` has a `MASK_READ` parameter, off by default; the SIO sets it. The
pin testbench reads both ports after reset, write-all, single-bit, clear and
master clear. The SIO's `run_all.sh` passed. With the parameter off the 8237 is
formally equivalent to the previous version (Yosys 0.72 `equiv_induct`; the
same script fails with it on). Its Verilator testbench and synthesis passed
with Verilator 5.020 and Yosys 0.33; its own formal run did not complete with
the tools installed (mismatched SymbiYosys and Yosys), and Xezim, UVM and
coverage were not run.

## Prevention

- `intel_82378ib/scripts/run_oracle.sh` is part of its `run_all.sh`.
- When a design wraps a chip that exists separately, read the integrating
  chip's register table for every port of the reused one and test each read,
  including ports the original leaves undefined.
