# Verification Report — AMD Am29243

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29243/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29243` + 4 KB I-cache + D-cache + `amd_am29200_periph` (`HAS_VIDEO=0`) + JTAG + shared `amd_am29000` (`HAS_HW_MUL=1`) |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep) | PASS | 3 seeds × 257 steps, `0` mismatches |
| Simulation Stage 2 (MCU Peripherals & JTAG) | PASS | `MCU_ID == 0x00029243`, 16-bit PIO, Serial loopback, Parallel, 4-ch DMA TC IRQ, PIA CS, JTAG `IDCODE == 0x00029243` |
| Simulation Stage 3 (Caches, HW Mul & Real SW) | PASS | `29240_43_dcache_hwmul` (`dcache_hits=1`, `MULTIPLY=83810205`) + authentic 1997 G11 boot ROM (`453` steps) |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` |
| Synthesis (`yosys synth -top amd_am29243 -noabc`) | PASS | `693163` cells, `0` check problems |
