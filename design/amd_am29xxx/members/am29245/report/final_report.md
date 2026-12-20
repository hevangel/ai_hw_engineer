# Verification Report — AMD Am29245

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29245/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29245` + 4 KB I-cache + `amd_am29200_periph` (2-ch DMA, `HAS_VIDEO=1`) + JTAG + shared `amd_am29000` (`HAS_DCACHE=0`, `HAS_HW_MUL=0`) |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep) | PASS | 3 seeds × 257 steps, `0` mismatches |
| Simulation Stage 2 (MCU Peripherals & JTAG) | PASS | `MCU_ID == 0x00029245`, 16-bit PIO, Serial loopback, Parallel, 2-ch DMA TC IRQ, PIA CS, JTAG `IDCODE == 0x00029245` |
| Simulation Stage 3 (Real SW & Authentic G11) | PASS | `sw_benchmark_29245` (`216` steps, `rom_cs=65 ras=8`) + authentic 1997 G11 boot ROM (`453` steps, `rom_cs=453 ras=8`) |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` |
| Synthesis (`yosys synth -top amd_am29245 -noabc`) | PASS | `575712` cells, `0` check problems |
