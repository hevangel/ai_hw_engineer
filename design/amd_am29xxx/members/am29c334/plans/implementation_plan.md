# Am29C334 implementation plan

1. **Module boundary (`src/amd_am29c334.sv`)**:
   - Module `amd_am29c334` matches the `amd_am29334` port list and pad-split convention (`ya_oe_o`/`yb_oe_o`) plus `input logic pipe_n_i` (`PIPE` active-low pin).
   - Under `` `ifdef FORMAL ``, include `fml_clk_i` and `amd_am29c334_props.sv`.
2. **Non-Pipelined datapath (`pipe_n_i == 1`)**:
   - Identical per-cell byte-lane `always_latch` array (`ram_np_l`, `ram_np_h`) with A-wins collision resolution, `wea_c_n_i` / `web_c_n_i` read/write address muxes, and transparent `lea_i` / `leb_i` output latches (`ya_latch_q`, `yb_latch_q`).
3. **Pipelined datapath (`pipe_n_i == 0`)**:
   - Dual-clock XOR Live Value Table (`lvt_a_{l,h}`, `lvt_b_{l,h}`, `ram_a_{l,h}`, `ram_b_{l,h}`) written strictly in `always_ff @(posedge wea_c_n_i)` (Port A) and `always_ff @(posedge web_c_n_i)` (Port B), avoiding latch-vs-FF delta races and dual-edge hazards while preserving full independent-clock (`CLKA != CLKB`) semantics.
   - Combinational per-byte forwarding logic (`fwd_a_l`, `fwd_a_h`, `fwd_b_l`, `fwd_b_h`) comparing `ara_i`/`arb_i` against `awa_i`/`awb_i` and active-low byte enables `wea_{l,h}_n_i` / `web_{l,h}_n_i`, feeding `always_ff @(posedge wea_c_n_i)` (`ya_pipe_q`) and `always_ff @(posedge web_c_n_i)` (`yb_pipe_q`).
   - Output mux `ya_o = pipe_n_i ? ya_latch_q : ya_pipe_q` (and `yb_o` symmetrically).
4. **Verification collateral**:
   - External Python oracle (`scripts/generate_oracle.py`) modeling both `PIPE = 1` (exact `Am29334` step logic) and `PIPE = 0` (pre-edge LVT read + forwarding capture -> post-edge RAM update) + `--check-table` self-consistency checks.
   - Verilator C++ driver (`tb/regfile_driver.cpp`) + `tb/tb_top.sv` exercising both `PIPE = 1` and `PIPE = 0` through native pins only.
   - Formal (`formal/amd_am29c334.sby` + `formal/amd_am29c334_props.sv`) checking address muxes, OE enables, forwarding muxes, latch transparency, watched-cell `anyconst` shadow invariants, and cover targets across both modes.
