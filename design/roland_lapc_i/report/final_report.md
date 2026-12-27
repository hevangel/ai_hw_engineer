# Roland LAPC-I (1989) Verification Report

Related canonical issue: `hevangel/ai_engineer#183`.

## Reproduction Command

Run inside `hevangel/ai-hw-engineer:latest`:

```sh
sh design/roland_lapc_i/scripts/run_all.sh
```

## Results Summary

| Gate | Tool & Version | Result | Key Evidence |
|---|---|---|---|
| Lint | Verilator 5.054 (`--lint-only -Wall`) | **PASS** | 0 warnings across `roland_mpu401.sv`, `roland_la32.sv`, `roland_lapc_i.sv` |
| Simulation | Verilator 5.054 + `tb_roland_lapc_i.cpp` | **PASS** | ISA decode isolation (`330h`/`331h`, `!AEN`); MPU-401 **Intelligent Mode** (`0xFF`->`0xFE`, `0xAC`=v1.5, `0xAD`=rev1, tempo `0xE0`, `0xFD`=23 & `0xF9`=1 timing IRQs); Roland MT-32/CM-32L SysEx (`LCD="ROLAND LAPC-I 1989! "`, `reverb=Plate`, `master_vol=88`); MPU-401 **UART Mode** (`0x3F`) + 32-partial LA32 stereo synth + reverb (400 samples, `nzL=398`, `nzR=399`, `stereo=399`); `0xFF` exit back to Intelligent Mode |
| Formal | SymbiYosys + Yices (`bmc`, `prove`, `cover`) | **PASS** | `bmc` (depth 8), k-induction `prove` (depth 4), `cover` (depth 10, all 3 covers reached) |
| Synthesis | Yosys 0.71 (`synth -top roland_lapc_i`) | **PASS** | Synthesizes cleanly with 2 submodules (`roland_mpu401`, `roland_la32`), 0 errors |

## Known Limitations & Boundaries

- **Copyrighted Roland ROMs (`ASSUMPTION R1`):** `CM32L_CONTROL.ROM` and `CM32L_PCM.ROM` are not bundled. `roland_la32` exposes a user-supplied `pcm_rom_addr_o`/`pcm_rom_data_i` interface and falls back to clean-room synthetic LA waveforms when `pcm_rom_present_i == 0`.
- **Analog DAC stage (`ASSUMPTION R3`):** Burr-Brown PCM54/PCM56 analog reconstruction filter and stereo line amplifier are outside digital RTL scope; digital 16-bit stereo PCM output (~31,960 Hz) provides the handoff for browser WebAudio and FPGA I2S/DAC bridges.
