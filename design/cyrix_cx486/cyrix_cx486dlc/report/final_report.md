# Cx486DLC final report

## Results

| Check | Result |
| --- | --- |
| Verilator 5.054 `-Wall` lint | Pass |
| Simulation | 40 pin-level reports and 200,000 random front-end transactions (seeds 1–5) pass. |
| Linux 1.2.13 boot, cache enabled | Pass, with about 2.3 million cache read hits |
| Bounded formal (configuration 12 cycles, 2-set cache 10 cycles) | Pass |
| Yosys 0.33 synthesis of configuration, cache and front-end modules | Pass |
| Synthesis of the device top | Not passing: Yosys 0.33 and 0.69 (WASM) reject `return {q, r};` in the pre-existing shared 386 core |

No FPGA mapping, timing analysis or board test was done.

## Limits

See "Not modelled" and the assumption ledger in the [specification](../spec/spec.md).
Instruction behaviour comes from the Intel-derived shared core, so Cyrix-specific
undefined flag results and timings are not reproduced. The data sheet is the only
reference; no Cx486 silicon or trace was compared.
