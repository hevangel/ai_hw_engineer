# mcm_70

MCM/70 whole-machine reconstruction: original ROM/RAM organization,
memory decoding and bank switching, keyboard interface, plasma display
controller, cassette storage controllers, boot/reset behavior and the
original I/O port decoding, built on the reused Intel 8008 SystemVerilog
CPU (`design/intel_mcs8/intel_8008`).

## Status

Partially implemented and partially verified (see
[report/final_report.md](report/final_report.md)): RTL for the system
(peripherals plus top), ROM/RAM images staged in `media/`, an independent
C++ oracle, a differential trace comparison (64373 common steps agree),
lint, and a boot run showing the `MCM/APL` display. Keyboard-driven APL
input, tape operations and the remaining unit/system benches are still
open.

## Run

Requires the container image and the staged media:

```
sh scripts/fetch_media.sh /path/to/mcm70E   # stage ROM6k, ROMs0-C
sh scripts/run_lint.sh
sh scripts/run_sim.sh                        # builds and runs tb_boot
```

## Verification and boundaries

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
- Oracles: [oracle/iss8008.py](oracle/iss8008.py),
  [oracle/mcm70_ref.cpp](oracle/mcm70_ref.cpp)
- Differential comparison: `uv run --no-project python scripts/compare_differential.py <rtl_trace.txt> <ref_trace.txt>`
