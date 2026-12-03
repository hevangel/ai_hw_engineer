# Implementation Plan — am29202

Instantiate `amd_am29200 #(.VARIANT(2'd2))` and verify lint, 3-stage simulation (oracle lockstep, variant-specific peripherals/JTAG, real 29K software + 1997 G11 boot ROM), Yosys synthesis, and SBY formal.
