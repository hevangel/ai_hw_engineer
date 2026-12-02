# Verification Report — AMD Am29035

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29035/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29035` (`amd_am29030 #(.IS_29035(1'b1))`) |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep, 2-bus) | PASS | `seed_29000_32b` (257 steps), `seed_29001_32b` (257 steps), `seed_29002_16b` (257 steps), `0` mismatches |
| Simulation Stage 2 (4 KB I-Cache, 16b/8b Bus, JTAG) | PASS | 4 KB direct-mapped I-cache, `CFG.PRL == 0x60`, 16-bit & 8-bit bus sizing, JTAG TAP `IDCODE == 0x00029035` |
| Simulation Stage 3 (Real 29K software) | PASS | Compiled `sw_benchmark_2bus` (`216` steps, `192` I-cache hits) + authentic 1997 G11 boot ROM (`453` steps) |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` |
| Synthesis (`yosys synth -top amd_am29035 -noabc`) | PASS | `572711` cells, `0` check problems |

## Known Limitations

- Single synchronous clock domain (`clk`); Scalable Clocking modeled at 1× core clock (`ASSUMPTION-030-01`).
- Big-endian narrow bus assembly (`ASSUMPTION-030-02`).
