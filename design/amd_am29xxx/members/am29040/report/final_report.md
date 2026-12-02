# Verification Report — AMD Am29040

## Reproduction Command

```sh
docker run --rm -e CCACHE_DISABLE=1 -u "$(id -u):$(id -g)" -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh design/amd_am29xxx/members/am29040/scripts/run_all.sh
```

## Observed Gate Results

| Gate | Result | Evidence |
|---|---|---|
| Verilator lint (`-Wall`) | PASS | 0 warnings / 0 errors on `amd_am29040` + 8 KB I-cache + 4 KB D-cache + JTAG + shared `amd_am29000` (`HAS_HW_MUL=1`) |
| Oracle self-check (`--check-table`) | PASS | `CHECK_TABLE PASSED` |
| Simulation Stage 1 (Oracle lockstep, 2-bus) | PASS | `seed_29000_32b` (257 steps), `seed_29001_32b` (257 steps), `seed_29002_16b` (257 steps), `0` mismatches |
| Simulation Stage 2 (8 KB I-Cache, 16b/8b Bus, JTAG) | PASS | 8 KB 2-way I-cache, `CFG.PRL == 0x80`, 16-bit & 8-bit bus sizing, JTAG TAP `IDCODE == 0x00029040` |
| Simulation Stage 3 (4 KB D-Cache, HW Multiplier & Real SW) | PASS | `am29040_dcache_hwmul` (`dcache_hits=2`, write-through coherence, hardware `MULTIPLY`/`MULTM`/`MULTMU`) + authentic 1997 G11 boot ROM (`453` steps) |
| Formal BMC (`smtbmc yices`, depth 8) | PASS | `DONE (PASS, rc=0)` |
| Formal Prove (`smtbmc yices`, depth 2) | PASS | `DONE (PASS, rc=0)` |
| Formal Cover (`smtbmc yices`, depth 14) | PASS | `DONE (PASS, rc=0)` |
| Synthesis (`yosys synth -top amd_am29040 -noabc`) | PASS | `770415` cells (I-cache & D-cache SRAMs inferred cleanly), `0` check problems |

## Known Limitations

- Single synchronous clock domain (`clk`); DLL, clock-doubling, and Snooze/Sleep modeled at 1× core clock (`ASSUMPTION-040-01`).
- 4-KB D-cache uses write-through, read-allocate for cacheable word accesses (`ASSUMPTION-040-02`).
