# SCELBI 8H

The SCELBI 8H (Scelbi Computer Consulting, announced March 1974) — the
hobbyist predecessor of the 8B: the same Intel 8008 card set in a basic
chassis holding at most 4 KiB of RAM, where the 8B's memory-expansion
card (#1106) raised the ceiling to 16 KiB. This reconstruction is the
4 KiB profile of the shared SCELBI board built for the
[8B](../scelbi_8b/README.md) (`MEM_BYTES=4096`); nothing above 0x0FFF
exists in this configuration. It runs the sample programs printed in
the 8H Users Manual — the memory diagnostic and the light flasher —
loaded the way an operator loaded them, through the front panel.

Historical sources: SCELBI's own 8H description, price guide, Users
and Assembly manuals and the 8B Assembly manual's expansion-card pages
(scelbi.com scans), corroborated by SIMH's SCELBI notes and Mike
Willegal's SCELBI registry. The sourced 8H-vs-8B difference table,
software-compatibility matrix and assumption ledger are in
[spec/spec.md](spec/spec.md). The 8B is the approximately 1975,
16 KiB business profile; this system deliberately does not substitute
it for the 1974 8H — SCELBAL BASIC (which needs at least 8 KiB) does
not run here.

## Web interface and waveform

No screenshot is committed for the 8H panel, and the shared panel has
no waveform capture: this README therefore states the gap explicitly
rather than linking a capture that does not exist. The panel is a
functional adaptation of the 8B console (same server/simulator
plumbing, own web folder): front-panel lamps and controls, a
"RAM FITTED" readout taken from the RTL's own `memory_bytes` output
(4 KiB), and LOAD DIAGNOSTIC / LOAD FLASHER buttons that POKE the
manual programs into RAM, reset, and run. Evidence that it drives the
RTL is the HTTP backend test (`scripts/test_backend.py`), which loads
the diagnostic through the same `/api/control` POKE path the buttons
use and observes it halt — no browser screenshot substitutes for that,
and none is claimed.

## Run

```sh
docker run --rm -p 127.0.0.1:8084:8080 -v "$PWD:/work" -w /work \
  ai-hw-engineer:latest sh system/scelbi_8h/scripts/run_system.sh
```

Open <http://localhost:8084/>. The light flasher is already loaded and
running (address lamps cycle through the pages). Press
**LOAD DIAGNOSTIC** to poke in the memory-test program (it tests page
01 and halts STOPPED on success), or **LOAD FLASHER** to restore the
flasher. **INIT** resets to address 0. The server binds loopback by
default on the host side (the container binds its interface for the
`-p` mapping; `SCELBI_HOST` overrides inside).

## Verification and boundaries

`sh system/scelbi_8h/scripts/run_all.sh` runs strict lint for both
memory profiles, the 8H RTL regressions, the HTTP backend test, and
the full existing 8B suite against the shared board:

- `tb/tb_8h_diag.sv` — the manual's memory diagnostic (Users Manual
  p. 24 listing) passes on pages 01 and 017 octal and fail-halts when
  pointed at page 020 octal (0x1000), proving the 8B-only memory is
  absent. Exact halt PCs are asserted.
- `tb/tb_8h_flash.sv` — the manual's light flasher (p. 28) runs
  freely; the page pointer visited all 64 pages.
- `tb/tb_8h_mem.sv` — boundary loader: store to 0x0FFF lands, CPU and
  host accesses at 0x1000 read 0 / are ignored, no wraparound alias.
- `scripts/test_backend.py` — flasher boots over HTTP reporting
  `memoryBytes=4096`; the diagnostic loads via POKE and halts with the
  same instruction count as the RTL test.

Boundaries: unpopulated-memory behaviour is an explicit assumption
(reads 0, writes ignored — A1 in the spec); the manual programs carry
documented reset-trampoline relocations replacing front-panel entry
(A2); Tiny SCELBAL (2013, written for a 4K 8H) is identified but **not
verified** in this RTL — its SWITCH subroutine at address 0 conflicts
with the fixed reset vector, and a flag-guarded bootstrap stub broke
its string-compare calls (evidence in the spec); the paper-tape
reader is present on the shared board under A5; there is no waveform
capture, FPGA build, or physical-hardware comparison. See
[report/final_report.md](report/final_report.md).

- [Specification](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Verification report](report/final_report.md)
- [SCELBI 8B](../scelbi_8b/README.md) — the shared board and the 16 KiB profile
