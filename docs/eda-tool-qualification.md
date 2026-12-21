# EDA tool qualification — 2026-10-25

For the current root image and runner, see [EDA qualification](../eda_tools/README.md). The sections below record the revisions and scope of each run.

This report qualifies the selected workflows in the current pinned hardware-tool image, not every upstream feature, future upgrade, standalone GUI or HDL Workbench browser integration. The work is linked to the transferred owning-repository issues. Project status **AI verified** describes this inspected baseline evidence; issue closure still requires any remaining acceptance and source/PR review. No human-verification claim is made.

## Images and reproducibility

- Base `ai-hw-engineer:latest`: `sha256:93051caf5a9f2678a1653cf85af576f7a9ee6cc66dded18e53c4ccc91a58cad5`; pinned root recipe and Java/oracle results are in [the image report](family-layout-migration.md).
- Base `ai-hw-engineer:latest`: `sha256:93051caf5a9f2678a1653cf85af576f7a9ee6cc66dded18e53c4ccc91a58cad5`; pinned root recipe and Java/oracle results are in [the image report](https://github.com/hevangel/ai_hw_engineer/blob/codex/chip-family-roadmap/docs/family-layout-migration.md).
- Fixed overlay `ai-hw-engineer-apple-ii:latest`: `sha256:a18124d8a7e0e1063ec6e44bed4ccf597f6d9d7684cc203f7f9bca3f008ded2a`. It adds the pinned `iverilog=12.0-3` package and its narrowly targeted helper fix. The base image is not claimed to contain Icarus.
- The full base image build passed in the preceding Java work. This audit rebuilt the overlay, whose image-build smoke tests must all pass. No registry image was published.

```sh
docker run --rm -v "$PWD:/work" -w /work ai-hw-engineer:latest   python3 scripts/check_eda_tools.py

docker build -f system/apple_ii/Dockerfile -t ai-hw-engineer-apple-ii .
docker run --rm -v "$PWD:/work" -w /work ai-hw-engineer-apple-ii   python3 scripts/check_eda_tools.py --tools iverilog --work-dir scratchpad/eda-audit-icarus
```

The script writes actual commands, exit codes, log paths and pass/fail results to its ignored work directory's `results.json`. Expected failures must contain the expected diagnostic; an unrelated failure does not pass. A failed tool/probe exits the overall audit nonzero.

## Extended EDA image — GHDL and Icarus (2026-11-16)

This section covers the extended EDA overlay, which adds GHDL and Icarus to the
base tools image without changing it. It is tracked by
[#466](https://github.com/hevangel/ai_engineer/issues/466) and
[#467](https://github.com/hevangel/ai_engineer/issues/467), with the
overlay-level coordination issue
[#84](https://github.com/hevangel/ai_hw_engineer/issues/84).

| Item | Value |
| --- | --- |
| Base image at capture | `ai-hw-engineer:latest` = `sha256:dbe6aa7014193f8b293dad3d0d11632393b01d32b3a8c0a88de0fa5136880384` (an older local image that predates the Java stage; rebuilt from the repo recipe as `ai-hw-engineer:base-rebuild` = `sha256:557fad5259a99725ed1ce10a4391613aca2fd7f2d1e1cb06a4c8c816ad08709e` for the base regression) |
| Extended image | `ai-hw-engineer-extended:ghdl-icarus` = `sha256:2ee3534921850954afad047a1c564ffcf04c73e318120eba34322ada04123bc3` |
| GHDL | Ubuntu `5.0.1+dfsg-1ubuntu1` (mcode backend), GPL-2.0-or-later |
| Icarus Verilog | Ubuntu `iverilog=12.0-3`, GPL-2.0, with the `0-3` VPI flag fix |
| Checks | 102 checks across `versions`, `nvc`, `ghdl`, `icarus`, `systemc`, `interop` — 102 passed |

```sh
docker build -f eda_extended/Dockerfile -t ai-hw-engineer-extended .
docker run --rm -v "$PWD:/work" -w /work ai-hw-engineer-extended \
    python3 scripts/check_extended_eda.py --work-dir scratchpad/eda-extended
```

What the extended-image probes establish:

- GHDL: a differential check over the six NVC VHDL corpus cases against the
  same `expected.txt` (5 byte-identical; `counter` differs only by GHDL's
  `simulation finished @<time>` line), plus a GHDL waveform case with VCD and
  FST output, a VHDL-93 case, a syntax error, a missing architecture body, an
  assertion failure that stops the run, and `--std=93` rejecting a VHDL-2008
  `process (all)` while `--std=08` accepts it.
- Icarus: two positive cases (`four_state` X/Z retention, `counter`) with
  hand-written expected output, a compile failure, a required nonzero `$fatal`
  exit, and the packaged-helper path — both `iverilog-vpi` and the documented
  direct-`cc` route build and load a real VPI module.
- No mixed-language or SV/VHDL adapter is qualified by any of this. The only
  qualified exchange between tools is a waveform file (VCD/FST) that Surfer
  reads; the `interop` probes cover that.

## Inspected baseline

| Tool / owning issue | Evidence | Result |
| --- | --- | --- |
| [Xezim #69](https://github.com/hevangel/ai_hw_engineer/issues/69) | Native simulation checks AND truth-table values; direct `$fatal` exits nonzero with its expected diagnostic; source-driven VCD requires explicit `--wave` and was loaded by Surfer | PASS |
| [UVM #74](https://github.com/hevangel/ai_hw_engineer/issues/74) | IEEE 1800.2-2017 with Xezim and `UVM_NO_DPI`: factory/test selection, phase objection lifecycle, zero-fatal success and deliberate fatal termination/report counts | PASS |
| [Verilator #73](https://github.com/hevangel/ai_hw_engineer/issues/73) | 5.052: actual generated binary tests the truth table; syntax error is rejected with a nonzero exit | PASS |
| [Yosys #75](https://github.com/hevangel/ai_hw_engineer/issues/75) | 0.69 at `9f75ca1f9`: synthesize and structurally check a real design, emit JSON; reject an unresolved cell | PASS |
| [EQY #70](https://github.com/hevangel/ai_hw_engineer/issues/70) | Image-pinned EQY/Yosys plugins prove RTL-to-synthesis equivalence; deliberately different AND/OR designs fail the equivalence proof | PASS |
| [SymbiYosys #76](https://github.com/hevangel/ai_hw_engineer/issues/76) | Z3 BMC, induction proof and reachable cover for a counter recurrence; false bound produces an actual counterexample | PASS |
| [Verible #72](https://github.com/hevangel/ai_hw_engineer/issues/72) | Version, real formatting/lint and deliberate syntax rejection | PASS |
| [Icarus #71](https://github.com/hevangel/ai_hw_engineer/issues/71) | Compile/run four-state Z/one checks; packaged C and C++ VPI helper builds and actual module loading; documented direct-cc build; `$fatal` returns nonzero | PASS after fix |
| [Surfer #68](https://github.com/hevangel/ai_hw_engineer/issues/68) | 0.7.0: actual built-in browser loads a simulated VCD through local Surver/proxy, expands `tb`, adds three signals, samples both states and zooms | PASS |

## Icarus defect and prevention

The pinned distro's helper contains `0-3` inside both `CFLAGS` and `CXXFLAGS`. A real VPI compilation failed with `cc: error: 0-3: linker input file not found`. This was already noted as a workaround in the board guide; version checks alone did not exercise the broken helper. The overlay now removes only that standalone token from those two assignments, preserving other flags, include paths, license and simulator/reference source. Both C and C++ helper build/load probes now pass during image build and in a separate fresh container. See [the defect note](../failure_notes/2026-10-25-icarus-vpi-helper.md).

## UVM exit semantics

An initial audit assumption that `uvm_fatal` must produce the same process exit as direct SV `$fatal` was incorrect. The installed UVM library reports `UVM_FATAL: 1` and terminates with `$finish`. Xezim documents `--error-exit` for `$error`, with direct `$fatal` always nonzero. The final probe checks UVM severity counts and verifies that code after the fatal report is not executed; the independent direct-SV fatal probe separately verifies nonzero process failure. A zero UVM process exit is never accepted as success without inspecting its report summary.

## Built-in browser proof

The local viewer ran on loopback port 19180. In the built-in browser it loaded `/wave/audit.vcd`, expanded `tb`, added `a_i`, `b_i`, `y_o`, placed a cursor at approximately 3494 ps (values `0,1,0`) and 4487 ps (`1,1,1`), and exercised zoom in/out. The screenshot below records the later sample. The earlier physical-key interruption did not verify this UI; this later built-in-browser run did.

![Surfer waveform in the built-in browser](surfer/assets/eda-browser-verification.jpg)

## Limits and follow-up

This does not establish every simulator language feature, every UVM version/DPI mode, Verible LSP behavior, native Surfer desktop GUI behavior or arbitrary large-waveform performance. HDL Workbench's separate WASM Worker/adapter integration remains owned by its existing application tracker. Hardware functional/silicon verification is not inferred from these tool probes. The unrelated 8086 synthesis time bound and network-dependent firmware sign-off limits in the previous migration report remain unchanged.

Recorded CLI probe counts: xezim 3, uvm 2, verilator 4, yosys 3, eqy 2, sby 2, verible 4, iverilog 9; total 29. Surfer browser steps are recorded separately above.

## Update 2026-11-06

The image was rebuilt from the current Dockerfile (JDK included) and the probe set was extended and re-run: 36 of 36 probes pass. Pins, licenses, compatibility, unsupported behavior, the Xezim 0.11.4 upgrade result, Surfer provenance and large-waveform limits, and the Am2901 Java-oracle run are recorded in [EDA tool baseline](eda-tool-baseline.md); result files are in [eda-tool-qualification/](eda-tool-qualification/).

## Unified image and stable release update (2026-12-20)

[Issue #585](https://github.com/hevangel/ai_hw_engineer/issues/585) tracks the
single root image and [qualification runner](../eda_tools/README.md). The
[release manifest](toolchain-releases.md) records the verified release sources.
The 70 files from the former overlay corpus were moved byte for byte.

### Preflight results

| Environment | Check | Result |
| --- | --- | --- |
| Cached combined tool image with the previous versions | Unified runner from a directory path containing spaces, including log paths in both JSON reports | 155/155 |
| Cached combined tool image with the GHDL 6.1.0 and UVM 2020.3.2 archives installed | `--tools ghdl,uvm-versions` | 35/35 |
| Icarus 13.0 compiled from the pinned release commit | `--tools icarus` | 22/22 |
| Icarus 13.0 compiled from the pinned release commit | Apple II `run_host_test.sh`, `run_board_sim.sh`, and `run_floating_bus_sim.sh` | Front-panel VPI, revision-0 socket wiring and DRAM banking, floating bus and expected-failure control passed |
| Linux image with Python 3.14 | `python3 -B -m unittest discover -s scripts -p 'test_*docker*.py'` | 27/27 |

These checks cover the tool workflows they exercise. Browser interaction,
full historical software regressions, and mixed-language co-simulation have
separate verification gates.

### Final integrated verification

Built from the root Dockerfile on Linux amd64. The local image digest was
`sha256:d74a404983b4b2d5388b86f142db87f44b8f081a1bcd2e4189c1c7116a6965fb`.
The unified runner passed **155/155** checks. The Apple II derivative built
against that image and passed its **22/22** Icarus checks. The isolated
Yosys 0.72, EQY and SBY preflight also passed **14/14** checks.

```sh
docker build --build-arg BUILD_JOBS=8 -t ai-hw-engineer:unify-eda-tools .
docker run --rm -v "$PWD:/workspace" ai-hw-engineer:unify-eda-tools \
    python3 -B eda_tools/check_eda_tools.py
docker build -f system/apple_ii/Dockerfile \
    --build-arg ENGINEER_IMAGE=ai-hw-engineer:unify-eda-tools \
    -t ai-hw-engineer-apple-ii:unify-eda-tools .
```

The local report is `scratchpad/eda-audit/results.json`. Each probe's command,
exit result and log path are recorded there.
