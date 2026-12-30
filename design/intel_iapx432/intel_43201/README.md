# Intel iAPX 43201 — GDP instruction decode unit

Member of the [Intel iAPX 432 family](../README.md). Issue: [#480](https://github.com/hevangel/ai_hw_engineer/issues/480); family issue [#479](https://github.com/hevangel/ai_hw_engineer/issues/479).

**Status: with the blocks of the 43202, programs of all integer and floating-point operators with loops, branches and operand stack run in RTL, with fault handlers, tracing, and calls between contexts and domains (stage 8 of 12, and part of stage 9). 39 object operators work: access descriptors, rights, inspection, environments, CALL and RETURN, locks, indivisible operators, block move and interconnect moves, object and refinement creation, process mode and clock, conditional and surrogate send and receive. Blocking port operators and process switching do not exist yet, and faults above the context level only stop the processor.** First introduced: 1981 (earliest located source dated February 1981 for the 43201/43202/43203; March 1983 preliminary data sheet for the 43204/43205, so their introduction year is unconfirmed and no earlier date is claimed).

Primary sources: 171860-004 (Release 3.2 architecture), 171873-001 data sheet. See the family [source audit](../README.md#sources) for the release decision.

Documents:

- [Specification](spec/spec.md): Release 3.2 instruction-stream contract (class, format, reference fields), with an assumption and discrepancy ledger. In progress.
- [Class encodings](spec/gdp_r32_classes.tsv) and [operator encodings](spec/gdp_r32_opcodes.tsv), transcribed from 171860-004 chapter 11 and reconciled against chapter 10.
- Table check: `python3 scripts/check_opcode_table.py` (prefix-code, gap and class/length consistency; currently 0 errors).
- Third-party check: `python3 scripts/check_external.py --adapx DIR --image-builder DIR` (needs clones of the two repositories named in the script; currently 0 errors).
- Comparison with the running AdaPX emulator: `python3 scripts/check_adapx.py PATH/libadapx.so` (build instructions in the script; about 30 seconds). Decoding, operand formats and data operators agree, except for the five opcodes of ledger A1.
- [Interface to the 43202](spec/chip_interface.md): pins, [microinstructions](spec/microinstructions.tsv), status lines and ROM source. The coding is this project's own.
- Microinstruction table against the ROM: `python3 scripts/check_microcode.py` (currently 0 errors).
- [Microprogram](microcode/data.uc) of the data operators, [floating point](microcode/float.uc), [branches](microcode/branch.uc), [access descriptors and rights](microcode/object.uc), [environments, CALL and RETURN](microcode/context.uc), [locks, block move, interconnect and indivisible operators](microcode/storage.uc), [object creation](microcode/create.uc), [ports and process switching](microcode/port.uc), and [faults and trace events](microcode/fault.uc), turned into the ROM by `scripts/gen_microcode.py`.
- [Planted faults](scripts/check_planted_faults.py), several minutes, not part of `run_all.sh`: 241 changes to the RTL and microprogram that the tests must find.
- [Reference model](scripts/gdp_core.py) of whole instructions, with the [object operators](scripts/gdp_objects.py) and [those on locks and blocks](scripts/gdp_storage.py) and [creation](scripts/gdp_create.py), [ports](scripts/gdp_port.py) and [process switching](scripts/gdp_switch.py), compared with AdaPX by `python3 scripts/check_programs.py PATH/libadapx.so 50000` (about one minute). Single floating-point instructions: `scripts/check_float_adapx.py`.
- RTL in `src/`: fetch unit, decoder, sequencer with its ROM, and `intel_gdp_core.sv`, which connects the blocks of both chips. Results: [report](report/final_report.md). All checks: `scripts/run_all.sh`, about three minutes.
- Plans for both chips together: [implementation](plans/implementation_plan.md), [test](plans/testplan.md), [formal](plans/formal_plan.md).
