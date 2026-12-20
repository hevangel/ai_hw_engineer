# Verification Report — AMD Am29202

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29202/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29202` (`amd_am29200 #(.VARIANT(2'd2))`) |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep) | PASS | 3 seeds × 257 steps, `0` mismatches |
| Simulation Stage 2 (IEEE-1284 & MCU Peripherals) | PASS | `MCU_ID == 0x00029202`, 12-bit PIO, IEEE-1284 ECP mode (`par_mode_o == 3`, `PAR_STAT == 3`), Serial loopback, DMA Ch0 TC IRQ, PIA CS, JTAG `IDCODE == 0x00029202` |
| Simulation Stage 3 (Real 29K software) | PASS | Compiled `sw_benchmark_mcu` (`216` steps) + authentic 1997 G11 boot ROM (`453` steps) |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` |
| Synthesis (`yosys synth -top amd_am29202 -noabc`) | PASS | `461041` cells, `0` check problems |
