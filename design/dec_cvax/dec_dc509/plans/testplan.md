# DEC CVAX Clock (`DC509`) Test Plan

- Independent Python cycle-accurate reference model (`tb/dc509_oracle.py`) drives 600 cycles covering:
  - Power-on 4-microcycle reset stretch and `phi1`-aligned release.
  - Brownout (`pwr_ok=0`) immediate `reset_sync_n` assertion and recovery stretch.
  - Asynchronous `reset_in_n` pulses of width 1..6 ticks aligned to every phase `phi1..phi4`.
  - `err_in_n` and `rdy_in_n` pulses across all 4 phases checking `phi3` / `phi4` alignment.
  - `clk_en=0` phase freeze and clean resume.
- Asserts bit-exact match on all 12 outputs every cycle.
