# Intel 8008 microprocessor

Intel introduced the 8008 in **April 1972**, according to [Intel's historical account](https://www.intel.com/content/www/us/en/history/virtual-vault/articles/the-8008.html). It was Intel's first 8-bit microprocessor and the processor behind early systems including the Micral N and SCELBI. Its 14-bit program counter addresses 16 KiB, while an eight-register circular address ring that includes the PC supports seven nested subroutines.

The repository core is a synthesizable, synchronous functional reconstruction. It implements the 8008 instruction families, flags, the eight-register address ring (issue #318: the PC is one ring register, the eighth nested call overwrites the oldest return), interrupts, memory, and 32 I/O ports. It presents separate memory and I/O handshakes instead of the original time-multiplexed 18-pin electrical interface. See the [specification](spec/spec.md), [implementation plan](plans/implementation_plan.md), [test plan](plans/testplan.md), [formal plan](plans/formal_plan.md), [verification report](report/final_report.md), and [coverage report](report/coverage_report.md).

## Sources and local copies

- [Intel MCS-8 User Manual, November 1973 (PDF)](../../../references/intel_mcs8_users_manual_nov1973.pdf), downloaded from [DeRamp's Intel archive](https://deramp.com/downloads/mfe_archive/050-Component%20Specifications/Intel/Microprocessors%20and%20Support/8008%20Family/i8008UM%20Nov%2073.pdf); [searchable Markdown transcription](references/intel_mcs8_users_manual_nov1973.md).
- [SIMH's independent 8008 model](references/simh_i8008.c), downloaded from [SIMH](https://github.com/simh/simh/blob/master/Intel-Systems/common/i8008.c). The regression model in `scripts/make_scelbal_vectors.py` follows this model's instruction semantics.
- [Authentic SCELBAL binary](references/scelbal_sc1.bin), downloaded from [Mike Willegal's SCELBI archive](https://www.willegal.net/scelbi/software/sc1.bin), following [SIMH's SCELBI instructions](https://github.com/simh/simh/blob/master/Intel-Systems/scelbi/scelbi.txt). The SIMH load address `100` is octal, or hex `0x40`.

The SCELBI Museum's separate `scelbal.hex` was inspected but contains two malformed Intel HEX records, so it is not used by the regression.

## Verification

From the repository root in the project tool image, run `sh design/intel_mcs8/intel_8008/scripts/run_all.sh` (fast flow), `run_all.sh long` (resumable full flow through `scripts/run_steps.sh`, including formal mutants and the SCELBI 8B and Micral N regressions; relaunch the same command after an interruption), or `run_all.sh hardware` (deferred, exits 2). This runs strict Verilator lint, formal proof and cover, a directed exact-PC test, a 200,000-instruction comparison against authentic SCELBAL, and Yosys synthesis. The SCELBAL run compares PC, all seven registers, all flags, stack depth, and final memory, with 475 input and 637 output transfers in the fixed regression, and emits an opcode histogram with a family-coverage report (`build/scelbal_opcount.txt`); 15 of the 19 defined instruction families come from the authentic trace, and the directed test closes the rest.


Issue #318 additions: `scripts/ref_ring.py` (independent manual-derived model, `gen` writes the vectors for `tb/tb_ring.sv`, `scelbal` cross-checks the SIMH-derived trace), `scripts/gen_opcode_ledger.py` writing [spec/opcode_ledger.md](spec/opcode_ledger.md) (256 encodings), `tb/legacy/` (pre-fix RTL, must fail the witness run), and `scripts/setup_tools.sh` (pip-only tool install). Status of the issue checklist items is tracked in the [final report](report/final_report.md).

Native pin-level top (issue #318 P1): `src/intel_8008_native.sv` (multiplexed D0-D7, S0-S2, SYNC, READY waits, T1I interrupt, STOPPED; BOOT_STOPPED parameter), `scripts/gen_native.py` (independent per-state expected sequence plus generated [spec/native_ledger.md](spec/native_ledger.md)), `tb/tb_native.sv` (pin test), `tb/tb_native_scelbal.sv` (native SCELBAL, optional SIM8-01 style 3205/3404 address path), `scripts/run_native.sh` and `scripts/run_native_mutants.sh` (RTL mutation controls). All run from `scripts/run_sim.sh`.

Issue #318 completion: `tb/tb_int_audit.sv` (interrupt and reset audit), `scripts/run_formal_mutants.sh` (formal negative controls), `formal/intel_8008_native.sby` (pin-level proofs), and `scripts/run_steps.sh` (resumable driver: `status`, `reset STEP`, `only STEP`, per-step logs, done-markers and commits). The SCELBI 8B and Micral N systems run on the native top: `board/intel_8008_bus.sv` adds the address latches, cycle decode and T3 data multiplexing, and both boards instantiate it. Results, commands, tool versions and deferred items are in the [final report](report/final_report.md); assumptions are in the spec's assumption ledger.

## Roadmap ownership

Chip member: [ai_engineer#264](https://github.com/hevangel/ai_engineer/issues/264); canonical parent [#18](https://github.com/hevangel/ai_engineer/issues/18). Multiple models of the same chip use this one member issue.
