# Handoff: iAPX 432 family, 2026-12-26

For the agent that continues this work. State: stages 0 to 7 of the [joint plan](intel_43201/plans/implementation_plan.md) for the 43201 and 43202 are done, and 9 of the 13 operators of stage 8. **Next are object and refinement creation, the rest of stage 8.** Work so far is on branch `claude/modest-cannon-w4988r`.

## Done

| Part | State | Details |
| --- | --- | --- |
| Specifications | All five chips, each with a ledger of assumptions | `spec/spec.md` of each chip |
| 43204, 43205 | RTL with pads, joint system test. On `main` (#608, #615) | [43204](intel_43204/report/final_report.md), [43205](intel_43205/report/final_report.md) |
| 43201, 43202 | Stages 0 to 7: decoder, fetch, bus, address unit, sequencer, integer and floating-point units, context-level faults, tracing, CALL and RETURN, locks, indivisible operators, block move, interconnect moves. 229 of 245 operators. On this branch only | [43201](intel_43201/report/final_report.md), [43202](intel_43202/report/final_report.md) |
| 43203 | Specification only | [spec](intel_43203/spec/spec.md) |

Last complete runs, 2026-12-26 (UTC): `run_all.sh` of the 43201 and the 43202 passed, tables, lint, simulation, formal and synthesis. AdaPX comparison: 200,113 instructions, no unexplained difference.

## Remaining

**43201 and 43202**

1. **Rest of stage 8** (4 operators): `CREATE_RFN`, `CREATE_TYPED_RFN`, `CREATE_OBJ`, `CREATE_TYPED_OBJ`, with OD and segment allocation. Ledger B21.
2. **Stage 9** (10 operators): the six SEND and RECEIVE forms, `DELAY_PRCS`, `SEND_PRCS`, `SET_PRCS_MODE`, `READ_PRCS_CLOCK`; carriers, dispatching, timeout, process-level faults. Which stage takes `READ_PRCS_CLOCK` is a choice, the plan does not say.
3. **Stage 10** (2 operators): `SEND_PSOR`, `READ_PSOR_STATUS`; initialization, interprocessor messages, timers, processor-level faults. Third milestone: start from INIT.
4. **Stage 11**: two chips with pads, BOUT, master and checker.
5. **Stage 12**: joint test with real 43204s and 43205s.

**Rest of the family**

- 43203: no plan and no RTL. Blocked for message functions by ledger I10; the Release 2 manual 171860-002 was not found.
- 43204: 14 of 84 planted faults in the newer blocks are not detected; formal covers only the address map, registers and arbiter. 43205: three functions missing. Neither has an independent oracle. The reports list all of it.
- No real Release 3.2 code was found. Without it no processor can be signed off under the escaped-defect rules in `AGENTS.md`.
- `run_coverage.sh` of the 43201 and 43202 is still the template.
- GitHub project fields (Agent, Status, Path, Start date) of #479 to #484 are not maintained: the session had no `project` scope.
- Outside this folder: `scripts/test_design_families.py` had 2 failures on `main`, and `design/README.md` links to a missing `intel_8275/references/intel_8275.pdf`.

## How to finish stage 8

The order used so far, which kept the reference model independent of the RTL:

1. Read the algorithms in the manual (pp.10-63, 10-64, 10-72 to 10-77, chapter 4 and the SRO, SCO and PSO pages 9-59 to 9-64) and their summary in [`object_operators.md`](intel_43202/spec/object_operators.md). Put every gap in the ledger of the [43202 specification](intel_43202/spec/spec.md) (next number B60), with `ASSUMPTION:` there and in the code.
2. Write the reference model from the manual, for example in [`gdp_storage.py`](intel_43201/scripts/gdp_storage.py). `core.OBJECT` and `built()` in `gdp_core.py` control which operators count as built.
3. Compare the model with AdaPX before writing any RTL: `check_programs.py`.
4. Write the microprogram in [`storage.uc`](intel_43201/microcode/storage.uc). [`context.uc`](intel_43201/microcode/context.uc) shows how a storage object is locked and storage given back. `gen_microcode.py` builds `intel_43201_rom.sv`; `--check` compares it. 1,460 of 4,096 words are used.
5. Extend `BUILT` in `gen_microcode.py` and `intel_43202_execute.sv` together if a microinstruction is missing.
6. Images and random programs: `gdp_image.py` (the image has no SRO or SCO yet), `gdp_programs.py`; hand-written programs: `gdp_handwritten.py`. In `gen_program_vectors.py` add the operator's own faults to `OWN_FAULTS`, and values on both sides of each limit to `limits()`.
7. Add faults to [`check_planted_faults.py`](intel_43201/scripts/check_planted_faults.py). A fault that is not found means that a test is missing.
8. Run both suites, update reports, plans, READMEs and this file, commit, comment on #480 and #481.

After a processor changes a descriptor it must drop its own cache entries. That is up to the microprogram (`FLUSH`), and the program test finds a missing one.

## Set-up in a new container

- **Tools:** Verilator 5.020, Yosys 0.33, z3 4.8.12, SymbiYosys. Install them if missing; the project's Docker image was not tried for these suites.
- **Manuals:** not in the repository. The [family README](README.md#sources) names the files on bitsavers; 171860-004 is the one for stages 8 to 10.
- **AdaPX:** <https://github.com/syunnPC/adapx> commit `b8afde0`, Apache-2.0. The user approved building and running it in the container. Keep it outside the repository. Build with GNAT: `gprbuild -p -P bridge/adapx.gpr`, which gives `bridge/lib/libadapx.so`.

| Command, in `intel_43201` | Time on 4 CPUs |
| --- | --- |
| `scripts/run_all.sh` | 4 minutes |
| `scripts/run_all.sh` in `intel_43202` | 4 minutes |
| `python3 scripts/check_programs.py LIB 50000` | 1 to 2 minutes |
| `python3 scripts/check_float_adapx.py LIB`, `check_adapx.py LIB`, `check_microcode.py LIB` | About 2 minutes in all |
| `python3 scripts/check_planted_faults.py [name ...]` | About 20 minutes for all 89 (13 minutes on 8 CPUs) |

The two suites use all CPUs, so run them one after the other.

## Pitfalls met

- AdaPX comes from the same manual. Agreement does not show that the manual was understood correctly.
- When the comparison shows a difference, check the comparison too. In stage 7 the only one was a name test (`RET` also matched `RETRIEVE_TYPE_DEF`).
- A changed value in a test image must not hit the descriptor of the instruction object that is running: the result is then not defined.
- `gen_program_vectors.py` fails when a listed case never comes up. With another seed that can happen by chance (once in 24 seeds in the last trial). Add a directed case then; do not drop the case from the list.
- Run the planted faults again after each change of the generator. In stage 7 a harmless change lost 2 of them.
- New routines move the fault and trace routines in the ROM. The sequencer covers assume their page (`intel_43201_sequencer_props.sv`, `f_pc[11:8]`); they fail until it is updated.
- The Yosys package of conda-forge looks for `techmap.v` in `share/`, not `share/yosys/`; a link fixes it.
- Address unit proofs take the contents of registers as given. That registers are loaded correctly is shown by simulation only.
- Do not mix manual revisions: the GDP is Release 3.2, the 43203 is Release 2.1.

## Working rules from the user

- A pull request only when the user asks. The user reviews and merges.
- Split slow checks into independent parts and run them at the same time, but run all of them, and do not overload the computer.
- No model names in commits or files, apart from the attribution lines.
