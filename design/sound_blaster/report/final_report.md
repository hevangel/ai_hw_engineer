# Creative Sound Blaster Family Verification Report

Related canonical issues: `hevangel/ai_engineer#125`, `hevangel/ai_engineer#138`.

## Reproduction Command

```sh
sh design/sound_blaster/scripts/run_all.sh
```

## Results Summary

| Gate | Tool & Version | Result | Key Evidence |
|---|---|---|---|
| Lint | Verilator 5.054 (`--lint-only -Wall`) | **PASS** | 0 warnings across all 4 `CARD_MODE` builds (`0`=SB 1.0+C/MS, `1`=SB 2.0, `2`=SB Pro 2, `3`=SB 16) |
| Simulation | Verilator 5.054 + `tb_sound_blaster.cpp` | **PASS** | All 4 profiles pass: `AEN=1` suppression, DSP reset (`0xAA`), DSP version (`1.05`/`2.01`/`3.02`/`4.05`), `0xE0` ID, `0xE4`/`0xE8` test reg, speaker status, direct DAC (`0x10`), 8-bit DMA (`0x14`) + IRQ + `22Eh` ack, AdLib FM mirror (`388h`/`389h`) Timer 1, SB 1.0 dual SAA1099 C/MS (`220h`-`223h`), SB Pro 2/16 CT1345/CT1745 mixer (`224h`/`225h`), SB 16 16-bit signed DMA (`0xB0`) + CT1745 `0x80`/`0x82` + `22Fh` ack |
| Formal | SymbiYosys + Yices (`bmc`, `prove`, `cover`) | **PASS** | `bmc` (depth 6), k-induction `prove` (depth 4), `cover` (depth 10, all 6 card + OPL3 covers reached) |
| Synthesis | Yosys 0.71 (`synth -top sound_blaster`, SB 16 default) | **PASS** | Synthesizes cleanly with 3 submodules (`sb_dsp`, `sb_mixer`, `yamaha_ymf262`), 0 errors |

## System Integration Notes

- **Multi-cycle ISA `-IOR` read-hold (`sb_dsp.sv`):** On ISA hosts whose I/O channel asserts `-IOR` for multiple `clk` cycles and samples `SD0-SD7` at the end of the command phase (such as `system/ibm_pc_at_5170`'s `at_io_channel`), popping `rd_fifo` on the leading `rd_edge_i` previously left port `+0Ah` returning `0xFF` by the time the host latched read data. `sb_dsp.sv` now latches the popped byte into `rd_latched` so `+0Ah` holds valid data across the entire `-IOR` strobe (e.g., `0xAA` DSP reset ack and `0xE1` version reads).
