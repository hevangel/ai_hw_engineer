# Verification Report — AMD Am29200

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29200/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29200` + `amd_am29200_periph` + `amd_am29030_jtag` + shared `amd_am29000` |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep) | PASS | 3 seeds × 257 steps (`rom_cs=265 ras=13`), `0` mismatches |
| Simulation Stage 2 (MCU Peripherals & JTAG) | PASS | `MCU_ID == 0x00029200`, 16-bit PIO, Serial loopback, Parallel port, DMA Ch0 TC IRQ, external PIA CS, JTAG `IDCODE == 0x00029200` |
| Simulation Stage 3 (Real 29K software) | PASS | Compiled `sw_benchmark_mcu` (`216` steps) + authentic 1997 G11 boot ROM (`453` steps) |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` |
| Synthesis (`yosys synth -top amd_am29200 -noabc`) | PASS | `461097` cells, `0` check problems |
