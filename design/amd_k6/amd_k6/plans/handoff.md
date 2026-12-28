# Handoff after step 10

For whoever continues the K6, written on 27 December 2026, updated after step 10. The branch is `claude/amd-k6`, the issue [#426](https://github.com/hevangel/ai_hw_engineer/issues/426)
of family [#394](https://github.com/hevangel/ai_hw_engineer/issues/394). Everything is committed; no work is half done.

## Done

| Step | Content |
| --- | --- |
| 1 | Package, predecode, short, long and vector decoders |
| 2 | Scheduler with renaming, integer units X and Y, branch unit |
| 3 | Sectored caches, TLBs, load and store units, store queue, self-modifying code |
| 4 | Bus unit and pins |
| 5a to 5d | Microcode sequencer and ROM with its assembler, all integer instructions, real and protected mode, tasks, V86 mode, interrupts, SMM, debugging, CPUID, MSRs, the top `k6.sv` |
| 6 | x87 unit with exceptions 7 and 16, FERR# and IGNNE# |
| 7 | MMX: the multimedia unit `k6_mmx.sv` beside unit X, EMMS, registers shared with the x87 |
| 8 | Branch prediction: `k6_bpred.sv`, `k6_btc.sv`; branches resolve in any row and discard what is younger at once |
| 9 | Model 7 (`k6 #(.MODEL(7))`), self-test `k6_bist.sv`, boundary scan `k6_tap.sv` and `k6_bsr.sv`, clock gate `k6_clkgate.sv` |
| 10 | The PC board `tb/pc_board.cpp` with `tb/tb_pc.sv`, `scripts/run_games.sh`; Doom and Quake |

State of the last RTL: `run_sim.sh`, lint, 17 proofs and covers and synthesis pass. The [report](../report/final_report.md) has numbers, errors found, planted faults and limits.

## Shared with the K6-2

The [K6-2](../../amd_k6_2/README.md) uses the files of `src`, the microcode, the benches and most tests of this folder. `GEN` 0,
the default of the parameter and of the environment variable of the tests, is the K6. After a change here run
`amd_k6_2/scripts/run_all.sh`, too. What the parameter does in each file is in its
[plan](../../amd_k6_2/plans/implementation_plan.md). `k6_mmx` is now made of `k6_mmx_alu`, `k6_mmx_shift` and `k6_mmx_mul`,
because the K6-2 has two of the first one.

## Remaining

| Step | Content | What is known already |
| --- | --- | --- |
| - | All steps of the plan are done. Longer game runs, and anything the report lists under limits | A game run simulates about 55,000 CLK per second |

Also open: the acceptance boxes and project fields of issue #426 (Status, Agent, Path) were not changed, because the session could only use GitHub's REST interface.

Outside of the K6: commit 0e2ebdab on branch `claude/compassionate-brown-excbq6` adds a line on the K5's Quake run to its report. It is pushed, but in no pull request.

## What the owner asked for

- Pins, instructions and internal architecture that differ from the older chips must be real, and tested.
- A new design, not a copy of the 5x86 or K5.
- Run Doom and Quake once enough of the chip exists. That is step 10.
- One step at a time: report after each and ask before the next.

## Set-up

- An x86 host with x87 and MMX: it is the reference of steps 6 and 7. QEMU (`qemu-system-i386`; 8.2.2 was used), GNU `as` and `ld`, `ccache` for the planted faults.
- Verilator 5.049, from `pip install verilator==5.48.1`. Debian's 5.020 was not tried.
- Yosys with `read_slang`: `pip install yowasp-yosys==0.72.0.0.post1310`, and `YOSYS` set to a script that runs it.
- Where the package manager has no QEMU (Amazon Linux 2023), build 8.2.2 from source for `i386-softmmu` only; it takes a few minutes.
- `git submodule` is not needed for the K6. `run_sim.sh` installs Unicorn and Capstone into `work/`.
- The documents are linked in the [specification](../spec/spec.md). They are AMD's and stay out of the repository. Google Patents refuses automated requests.

```sh
cd design/amd_k6/amd_k6
JOBS=4 scripts/run_sim.sh      # about 8 minutes on 4 processors
JOBS=2 scripts/run_formal.sh   # about 10 minutes
JOBS=2 scripts/run_synth.sh
tb/debug/seeds.sh 301 303 100  # new seeds
```

`src/k6_bsr.sv` is generated from `spec/bsr.txt`: `python3 ucode/bsr.py src/k6_bsr.sv`. `src/k6_urom.sv` and `src/k6_uent.sv` are generated: `python3 ucode/k6.py src/k6_urom.sv src/k6_uent.sv`. Lint fails if they are old.
Helpers, with the lists of planted faults, are in [`tb/debug`](../tb/debug/README.md).

## Lessons

- An induction that fails after a change in the scheduler: run `sat` once for each assertion with the others assumed
  (`chformal -assert2assume` on the rest) to find the one that is not inductive. Then dump its counterexample with `-dump_vcd`.
- A planted fault that only a proof finds counts only if the proof passes on the unchanged design. Check that first.

- The floating-point unit takes back cancelled operations one per clock and is not yet `busy` in the clock of `kill`. Anything else that reads its
  registers has to look at `kill` too.

- Write the rule in the specification with its source before the RTL. What no document states gets an entry in the assumption table and an `ASSUMPTION:` comment.
- In the ROM no store before an access that can fault; a store that hits code lets the whole instruction end first; nothing that cannot be interrupted starts before its fault checks are done.
- Run at least ten new seeds with 700 programs **before** a step is called done, and new seeds of the older tests too. x87 seeds of that size take about ten minutes for each four.
- When a random program differs, find the cause. It may be the reference: the known cases are in `tb/vectors.py`, `tb/test_core.py` and `tb/test_levels.py`. An exemption is asked only
  when results differ, is narrow, and has its reason beside it. Confirm it with a second source, such as the host.
- Plant faults in the new logic. One that no test finds means a missing test or logic that is not needed.
- For every status bit that an instruction does not compute, say if it is kept or cleared, and test it.
- Choose operands near the edges. Millions of random ones missed the error of FSQRT.
- An error found by anything but this design's own tests needs a post-mortem in `failure_notes/`.
