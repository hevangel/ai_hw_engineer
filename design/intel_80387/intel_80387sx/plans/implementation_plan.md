# Implementation plan: 387SX profile

| Step | Scope | Status |
| --- | --- | --- |
| 1 | Bus-cycle definitions and pinout of the 387SX (data sheet 240225-002) | Partly: the select and port decode follow the 386SX coprocessor interface (spec); READYO# timing and STEN not sourced (P5) |
| 2 | 16-bit coprocessor-bus unit around the shared 80387 interface (`intel_80387_cpi`, controller `VARIANT = 2`) | Done: `src/intel_80387sx.sv` |
| 3 | Integration with the 386SX: the 386SX lockstep system (`design/intel_80386/intel_80386dx/tb/i386_sys.sv`, BUS_SX) decodes the coprocessor at the SX pins through this module | Done; FPU, #MF and debug scenarios at the SX pins: 80,596,289 instructions, 0 mismatches, 311,067 387SX bus cycles (report) |
| 4 | PS/2 Model 35 SX system integration | Open |
