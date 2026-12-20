# mcm_70 verification report

Status: partial. CPU integration, memory mapping and boot are verified;
keyboard-driven APL input, tape operations and the remaining unit/system
benches are not yet available.

## Environment

- Image: `ai-hw-engineer:latest` (Docker), Verilator 5.052.
- Sources: `design/intel_mcs8/intel_8008` (reused unchanged), ROMs staged
  from the MCM70E package into `media/` (git-ignored, not redistributed).

## Checks run

1. Lint (reused Intel 8008 core + `system/mcm_70/src/*.sv`):

   ```
   verilator --lint-only -Wall --top-module mcm_70 \
     design/intel_mcs8/intel_8008/src/intel_8008.sv \
     design/intel_mcs8/intel_8008/src/intel_8008_native.sv \
     design/intel_mcs8/intel_8008/board/intel_8008_bus.sv \
     system/mcm_70/src/*.sv
   ```

   Result: PASS (exit 0).

2. Differential trace comparison, RTL (`tb/tb_debug.sv`) vs the
   independent C++ board-level oracle (`oracle/mcm70_ref.cpp`):

   RTL trace: `tb/tb_debug.sv` (per retired instruction: op, pc, A,
   c/z/s/p, bank) and oracle trace:
   `mcm70_ref --rom6k media/ROM6k.hex --rombank media/ROMs0-C.hex --steps N`.

   Comparison (`system/mcm_70/scripts/compare_differential.py`) checks op,
   pc, accumulator, flags and bank for every common step.

   Result: all 64373 common steps agree (the RTL trace has fewer steps
   than the requested horizon because later cycles do not retire).

3. Boot bench (`tb/tb_boot.sv`) run via Verilator `--binary`:
   the START key powers the machine on; the ROM firmware displays the
   `MCM/APL` text on the plasma display (32 cells, 222 columns).

## Findings

- No Intel 8008 RTL defect was observed in the differential run; the
  reused core matches the independent oracle on the boot path.
- Oracle bugs found and fixed during comparison (oracle-only, no RTL
  change): group-00 opcode decode (`kind = op & 7`, `reg = (op >> 3) & 7`),
  RTc/RFc sense bit (bit 5 selects true/false), I/O port decoding
  (INP 0-7 / OUT 8-31), and bank-switch (OUT 8) not modifying A.
- Known limitation: the keyboard model queues keys, but no
  keyboard-driven APL input test (`2+2` -> `4`) could be completed in
  this session; the interactive acceptance remains open.

## Known limitations

- Media (ROM images) must be staged with `sh scripts/fetch_media.sh`.
- Unit benches for memory, keyboard, display and tape are planned but not
  written yet.
- Tape firmware tests, synthesis, formal and the browser interface are
  not done.
