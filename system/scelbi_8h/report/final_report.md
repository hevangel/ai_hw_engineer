# scelbi_8h verification report

Environment: `ai-hw-engineer:latest` Docker image (Verilator 5.052,
Python 3) on a Windows host, 2026-12-16. All commands below were run
from the repository root inside the container with the worktree mounted
at `/work`. The master command is:

```sh
docker run --rm -v "$PWD:/work" -w /work ai-hw-engineer:latest \
  sh system/scelbi_8h/scripts/run_all.sh
```

Result: **passed end to end** ("SCELBI 8H complete flow passed (8H
regressions + 8B suite)"). The 8B Shooting Stars regression dominates
the wall time (~20 min of the run on this host); all other checks take
seconds to a few minutes.

## 8H checks

| Check | Result |
|---|---|
| Strict Verilator lint, 16 KiB and 4 KiB profiles | Pass, zero warnings (`-Wall`, both `-GMEM_BYTES` values) |
| `tb/tb_8h_diag.sv`, page 01 (pass) | Pass: halts at pc=0x001D after 393,479 instructions; tested page all 0xFF |
| `tb/tb_8h_diag.sv`, page 0F / 017 octal (pass) | Pass: same halt pc and instruction count on the last fitted page |
| `tb/tb_8h_diag.sv`, page 10 / 020 octal (fail) | Pass (failure detected): fail-halts at pc=0x0055 after 17 instructions — writes at 0x1000 ignored, as an 8H must |
| `tb/tb_8h_flash.sv` | Pass: never halts, 1,251,028 instructions in 20M clocks, page pointer visited all 64 pages |
| `tb/tb_8h_mem.sv` | Pass: store to 0x0FFF lands; CPU read at 0x1000 returns 0; host read/poke at 0x1000 returns 0 / ignored; no alias at address 0; `memory_bytes`=4096 |
| `scripts/test_backend.py` | Pass: flasher boots over HTTP reporting `memoryBytes=4096`; diagnostic POKE-loaded via `/api/control`, RESET, AUTO, halts after 393,479 instructions (identical to the RTL test) |

The diagnostic and flasher are transcriptions of the SCELBI-8H Users
Manual listings (pp. 24 and 28) with only the documented
reset-trampoline relocations (spec assumption A2). Halt PCs are
asserted exactly (success HLT at 0x001C → pc 0x001D; relocated-copy
failure STOP at 0x0054 → pc 0x0055).

## 8B regression over the shared RTL (same run_all invocation)

| Check | Result |
|---|---|
| `scelbi_8b` strict lint | Pass |
| `tb_calc` (SCELBAL boot + calculator) | Pass: `A + B = 8.0`, 2,025,732 instructions |
| `tb_game` (Shooting Stars) | Pass (full session; ~1211 s wall on this host) |
| `tb_let` both forms | Pass: implied and keyword LET, 2,400,732 instructions each |
| `tb_ptr` (paper tape) | Pass: 24 bytes through INP 3 |
| `compare_oracle.py` | Pass: 1,465,000 instructions and 199 console bytes agree exactly with the SIMH-derived oracle |
| `test_backend.py` (8B HTTP) | Pass (part of the 8B `run_all.sh`) |
| `run_waveform.sh` (separate run) | Pass: VCD captured, 2,025,982 instructions |

One shared-change repair was needed and is included: the new
`memory_bytes` output port must be declared in every `.*`-instantiated
testbench (five 8B testbenches, the generated oracle testbench
template in `compare_oracle.py`). No 8B behaviour changed: instruction
counts above are the current suite's own outputs.

## Software run on the 8H in this verification

- Users Manual memory diagnostic — runs, pass and fail paths above.
- Users Manual light flasher — runs (RTL and HTTP boot image).
- SCELBAL/SC1, Shooting Stars, MEA — documented as not fitting an 8H
  (spec matrix); not attempted on this profile.
- Tiny SCELBAL (2013) — **not verified**: attempted with a
  flag-guarded reset bootstrap preserving the SWITCH subroutine at
  address 0. The stub's flag test clobbered A across RST_SWITCH calls,
  which corrupted STRCP (observed: SCR misrecognised, "SY" syntax
  error, lines stored nowhere, user buffer all zero). The attempt was
  removed rather than shipped broken; see spec Limitations. This is
  the one identified 8H-capable software item left open.

## Browser interface

`scripts/test_backend.py` drives the real HTTP console (the same
server module and POKE path the browser buttons use) and is the
regression evidence for the 8H panel. The panel renders RAM FITTED
from the RTL `memory_bytes` state.

A real browser screenshot was captured 2026-12-18 (headless Edge,
1500×1250, panel driven over HTTP to the diagnostic's pass halt:
STOPPED, PC 001D, 393,479 instructions, `memoryBytes`=4096 confirmed
via `/api/state` immediately before capture) and is committed as
`assets/web-interface.jpg`, embedded in the system README with
reproduction steps. The panel has no waveform capture; no waveform
is claimed.

## Known limits

- Unpopulated-memory behaviour (reads 0, writes ignored) is an
  explicit assumption (A1), tested as implemented, not sourced from
  hardware documentation.
- Manual programs carry documented trampoline relocations (A2)
  standing in for front-panel entry.
- Smaller shipped 8H configurations (256 / 1,024 / 2,048 bytes) are
  expressible by the same parameter but not separately verified (A6).
- Paper-tape reader present on the shared board for both profiles
  (A5); console timing is byte-level (A3), shared with the 8B.
- No formal proofs (no `.sby` in either SCELBI system; the
  memory-boundary behaviour is covered by directed RTL tests above),
  no synthesis target (the board is a simulation model with
  `$readmemh` preload, as the existing 8B board), no FPGA build, no
  physical 8008 comparison.
- Issue completion remains blocked by the open 8B hardware track
  (#86) as recorded on the issue; this report covers the
  shared-implementation/no-regression prerequisite and the 8H
  configuration itself. The waveform gap (panel has none; a browser
  screenshot is now committed) and the Tiny SCELBAL gap keep those
  acceptance items from being claimed complete here.
