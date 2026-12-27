# scelbi_8h test plan

Environment: `ai-hw-engineer:latest` Docker image (Verilator 5.052),
commands run from the repository root inside the container.

| Check | Command | Pass criterion |
|---|---|---|
| Strict lint, both profiles | `sh system/scelbi_8h/scripts/run_lint.sh` | `verilator --lint-only -Wall` clean at MEM_BYTES=16384 and 4096 |
| Memory diagnostic, page 01 | `tb_8h_diag +expect=pass +page=1` | Halts at pc=0x001D (success HLT at 0x001C), page filled 0xFF |
| Memory diagnostic, page 017 octal | `tb_8h_diag +expect=pass +page=15` | Same, last fitted page |
| Memory diagnostic beyond 4K | `tb_8h_diag +expect=fail +page=16` | Fail-halts (copy STOP at 0x0054, pc=0x0055): writes at 0x1000 ignored |
| Light flasher | `tb_8h_flash` | Never halts; ≥4 distinct H pages on memory-read bus (observed: all 64) |
| Memory boundary loader | `tb_8h_mem` | Store to 0x0FFF lands; CPU read at 0x1000 = 0; host read/poke at 0x1000 = 0/ignored; no alias at 0; `memory_bytes`=4096 |
| HTTP backend | `python3 system/scelbi_8h/scripts/test_backend.py` | `memoryBytes`=4096; flasher runs; POKE-loaded diagnostic halts over HTTP with the RTL instruction count |
| 8B regression (shared RTL) | `sh system/scelbi_8b/scripts/run_all.sh` | Full pre-existing suite passes unchanged |

`sh system/scelbi_8h/scripts/run_all.sh` runs all of the above in
order. Known non-goals: Tiny SCELBAL execution (see spec Limitations),
waveform capture for the 8H panel (a browser screenshot of the halted
diagnostic state is committed in `assets/web-interface.jpg`), FPGA build.
