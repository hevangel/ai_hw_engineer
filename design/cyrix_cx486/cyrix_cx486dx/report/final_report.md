# Cx486DX final report

| Check | Result |
| --- | --- |
| Verilator 5.054 `-Wall` lint of both tops | Pass |
| Directed simulation | 25 reports and pin-level boot pass |
| Linux 1.2.13 boot with the on-chip cache cacheable | Pass |
| Bounded formal, configuration registers, 12 cycles | Pass |
| Yosys synthesis of the configuration module | Pass |
| Synthesis of the device top | Not run: it contains the shared cores these Yosys builds reject |

This is the least source-backed member: without the Cyrix data book the model
is the Intel-derived 486 reference plus Cyrix identification and configuration
registers. See "Not modelled" in the [specification](../spec/spec.md). No
timing analysis, FPGA mapping, board test or silicon comparison was done.
