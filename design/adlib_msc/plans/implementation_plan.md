# AdLib Music Synthesizer Card Implementation Plan

## Module Architecture

1. `src/adlib_msc.sv` — Top-level 8-bit ISA card:
   - 10-bit ISA I/O address decoder (`a_i[9:1] == 9'h1C4` && `!aen_i`)
   - Edge-qualified `IOR#` / `IOW#` strobe bridge to `yamaha_ym3812`
   - `OSC` 14.31818 MHz ÷ 4 clock-enable divider (`ym_osc_ce` = 3.579545 MHz)
   - `reset_drv_i` -> `ic_n_i` reset bridge
   - Instantiates `yamaha_ym3812` from `design/yamaha_ym3812/src/`

## Verification Strategy

- **Lint:** `verilator --lint-only -Wall` across `adlib_msc` and `yamaha_ym3812`.
- **Simulation (`tb/tb_adlib_msc.cpp` + `scripts/run_sim.sh`):**
  1. ISA bus isolation: reads/writes outside `388h`–`389h` and cycles with `AEN=1` never assert `d_oe_o` or alter YM3812 state.
  2. Standard DOS AdLib detection routine (`388h`/`389h` I/O port protocol with 6/35 status-read delays and Timer 1 / Timer 2 verification).
  3. `RESET DRV` assertion clears registers, timers, and audio output.
  4. End-to-end polyphonic AdLib music playback through ISA ports `388h`/`389h` with 14.31818 MHz `osc_ce_i`, verified sample-exact against the independent YM3812 oracle, plus optional `.wav` dump for listening/browser handoff.
- **Formal (`formal/adlib_msc.sby` + `formal/adlib_msc_props.sv`):** BMC, `prove`, and `cover` proving ISA `d_oe_o` isolation, `AEN` suppression, ÷4 clock divider cadence, and `RESET DRV` behavior.
- **Synthesis (`scripts/run_synth.sh`):** Yosys synthesis clean.
