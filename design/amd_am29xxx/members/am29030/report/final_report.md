# Verification Report — AMD Am29030

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29030/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29030` + `amd_am29030_icache` + `amd_am29030_jtag` + shared `amd_am29000` |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep, 2-bus) | PASS | `seed_29000_32b` (257 steps), `seed_29001_32b` (257 steps), `seed_29002_16b` (257 steps in 16-bit bus mode), `0` mismatches |
| Simulation Stage 2 (I-Cache, 16b/8b Bus, JTAG) | PASS | 8 KB 2-way I-cache hit/miss/invalidate, `CFG.PRL == 0x40`, 16-bit & 8-bit narrow ROM/data sizing, JTAG TAP `IDCODE == 0x00029030` |
| Simulation Stage 3 (Real 29K software) | PASS | Compiled `sw_benchmark_2bus` (`216` steps, `194` I-cache hits) + authentic 1997 G11 boot ROM (`453` steps matched against `nanochess/Am29000`) |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` — all core & two-bus covers reached |
| Synthesis (`yosys synth -top amd_am29030 -noabc`) | PASS | `653185` cells (I-cache SRAM inferred cleanly), `0` check problems |

## Known Limitations

- Single synchronous clock domain (`clk`); Scalable Clocking 1×/2× PLL divider is modeled at 1× core clock (`ASSUMPTION-030-01`).
- Narrow 16-bit and 8-bit external accesses assemble/split 32-bit words in big-endian byte order (`ASSUMPTION-030-02`).
