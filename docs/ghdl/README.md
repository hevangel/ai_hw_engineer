# GHDL (VHDL compiler and simulator)

Tracker: [#466](https://github.com/hevangel/ai_engineer/issues/466), a
cross-repository coordination issue in `hevangel/ai_engineer`. GHDL is the
second VHDL implementation in the root EDA image, alongside NVC.

## Specification

| Item | Value |
| --- | --- |
| Source | [GHDL v6.1.0](https://github.com/ghdl/ghdl/releases/tag/v6.1.0) |
| Pin | SHA-256-verified upstream Ubuntu 26.04 x86-64 archive |
| Backend / runtime | mcode JIT and the Ubuntu snapshot's `libgnat-14` |
| License | GPL-2.0-or-later |
| Install path | `/opt/ghdl/bin/ghdl` |
| Waveforms | `--vcd=FILE` and `--fst=FILE` |

Recipe and reproduction commands are in
[eda_tools/README.md](../../eda_tools/README.md).

## Implementation plan

1. Pin the upstream mcode archive and verify its digest in the Dockerfile.
2. Qualify with the shared VHDL corpus that the NVC profile is held to, so the
   two tools are compared against the same expected output.
3. Add GHDL-specific cases for waveform output (VCD and FST) and a VHDL-93 run.
4. Record negative cases with the diagnostics GHDL actually emits.
5. State where GHDL differs from NVC, including the extra line it prints on
   `finish`, and what is **not** qualified.

## Command lines

Analyse, elaborate and run are separate steps:

```sh
ghdl -a --std=08 design.vhd tb.vhd        # analyse into the current directory
ghdl -e --std=08 tb_top                   # elaborate
ghdl -r --std=08 tb_top                   # run; stdout carries report output
ghdl -r --std=08 tb_top --vcd=out.vcd     # VCD waveform
ghdl -r --std=08 tb_top --fst=out.fst     # FST waveform
ghdl -r --std=08 tb_top --assert-level=error   # treat severity error as fatal
ghdl -r --std=08 tb_top --stop-time=50ns       # bounded run
```

By default GHDL writes the working library in the current directory
(`work-obj08.cf` for `--std=08`). The qualification runner uses one working
directory per corpus case.

## VHDL feature coverage

Selected by the corpus (`eda_tools/ghdl/` plus the shared
`eda_tools/nvc/corpus/` reused for the differential check):

| Case | Exercises |
| --- | --- |
| `wave` | Entity with a generic, clocked process, synchronous reset, `unsigned` arithmetic, `report`/`finish`, VCD and FST output |
| `std93` | VHDL-93 analysis and run: entity/architecture, explicit sensitivity list, a `for` loop in the testbench |
| `shared-*` (6 cases) | The NVC corpus: exhaustive adder with `severity failure`, CRC-8 with `numeric_std` and `ieee.std_logic_textio`, records/generics/protected types, `for ... generate`, text I/O and strings, and a VHDL-93 gate |

## How GHDL relates to NVC

Both are qualified VHDL-2008 tools in the same image. The relationship is
**complementary and differential**, not an adapter:

- They are independent implementations, so they give two opinions on the same
  VHDL. `eda_tools/check_eda_tools.py` runs the shared corpus through both and
  compares each against the same `expected.txt`.
- Observed difference: on a design that calls `std.env.finish`, GHDL prints an
  extra `simulation finished @<time>` line and NVC does not. The comparison
  drops that prefix; it is a reporting difference, not a behavioural one.
- Observed difference: GHDL's `--assert-level=error` makes `severity error`
  fatal, while NVC continues and still exits nonzero unless
  `--exit-severity=error` is given. Each tool's policy is asserted in its own
  profile; a shared script must not assume one tool's assertion policy for the
  other.
- **No mixed-language support is claimed.** Installing GHDL and NVC next to
  Xezim, Verilator and Icarus does not make them interoperate. No VHDL/
  SystemVerilog or VHDL/SystemC co-simulation adapter is qualified; the only
  qualified exchange is a waveform file (VCD/FST) that
  [Surfer](../surfer/README.md) can read.
- GHDL and NVC are **not** two profiles of one tool. Neither is presented as a
  replacement for the other, and no shared library or cache is assumed.

## Behaviour of the pinned build

Observed with the probes in `eda_tools/check_eda_tools.py`:

| Situation | Behavior |
| --- | --- |
| Syntax error | `ghdl -a` exits 1 with a position and an expected-token message (`unexpected end of file, 'END;' expected`) |
| Missing architecture body | Analysis succeeds; elaborating a top that needs it exits 1 with `cannot find entity or configuration` |
| `severity failure` assertion | Run stops; exit 1; the statement after it does not execute |
| VHDL-2008 `process (all)` | Accepted by `--std=08`; rejected by `--std=93` with `all sensitized process not allowed before VHDL 2008` |
| Waveform | `--vcd=` writes a VCD with `$var` declarations; `--fst=` writes a non-empty FST |
| `--stop-time=50ns` | Terminates the run early with exit 0 |

## Waveform format and simulator interfaces

- Waveforms: VCD and FST. Both are file-level interoperable with
  [Surfer](../surfer/README.md); no live simulator server is involved.
- VPI/VHPIDIRECT: **not qualified.** The installed backend is `mcode`, which
  does not provide the VPI plugin path. A VHPIDIRECT foreign function was also
  rejected at analysis (`missing body for function ... declared at line ...`),
  so no C/C++ plugin boundary is claimed for GHDL here. NVC's VHPI remains the
  only qualified VHDL plugin path in this image.
- Not qualified: coverage, synthesis, `--ieee` library variants beyond the
  defaults, and the `ghdl-llvm`/`ghdl-gcc` backends (only `ghdl-mcode` is
  installed).

## Verification

| Evidence | Result |
| --- | --- |
| `eda_tools/check_eda_tools.py --tools ghdl` | See [the qualification report](../eda-tool-qualification.md) |
| Differential over the shared VHDL corpus | 5 of 6 cases byte-identical; `counter` differs only by GHDL's `simulation finished @226ns` line |

Reproduce:

```sh
docker build -t ai-hw-engineer .
docker run --rm -v "$PWD:/workspace" ai-hw-engineer \
    python3 eda_tools/check_eda_tools.py --tools ghdl
```

## Qualification scope

- Linux x86-64, mcode backend, with VHDL-93 and VHDL-2008 corpus cases.
- GHDL and NVC use the same expected outputs on the shared corpus. Each tool
  also has its own tests.
- The upstream regression suite and VHDL-2019 language feature coverage are
  outside this corpus.
