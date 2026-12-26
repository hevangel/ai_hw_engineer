# RCA CDP1802 Implementation Plan

1. **Specification (`spec/spec.md`)**: Document register file, mode pins, full opcode table, DMA/interrupt semantics, and assumption ledger.
2. **RTL (`src/rca_1802.sv`)**: Implement a single synthesizable IEEE 1800-2017 SystemVerilog module with synchronous active-low `rst_n`, full 256-opcode decode, `LOAD`/`RESET`/`PAUSE`/`RUN` modes, `DMA-IN`/`DMA-OUT`, interrupt entry/return, and inline `` `ifdef FORMAL `` hook.
3. **Formal (`formal/rca_1802_props.sv`, `formal/rca_1802.sby`)**: Prove reset invariants (`X=0, P=0, Q=0, IE=1, R[0]=0`), `SEQ`/`REQ`, `SEP`/`SEX`, `PAUSE` freeze, and reachable `cover` properties for interrupt entry, DMA transfer, and `IDL`.
4. **Verification (`tb/tb_rca_1802.cpp`)**: Build a lockstep C++ reference oracle covering all instruction groups (including `SD`/`SM`/`SDB`/`SMB` borrow conventions, short/long branches & skips, `MARK`/`SAV`/`RET`/`DIS`, `OUT`/`INP`, `DMA-IN`/`DMA-OUT`, `LOAD` mode, `INT` entry/exit, and `IDL`), plus an authentic COSMAC Elf-style monitor/LED-blink (`SEQ`/`REQ` + `B1` loop) and 16-bit counter/checksum program.
5. **Synthesis & Scripts (`scripts/`)**: Run Verilator lint (`-Wall`), SymbiYosys (`bmc`/`cover`), Verilator C++ simulation, and Yosys generic synthesis (0 `$dlatch`).
6. **Documentation**: Add `design/rca_1802/README.md`, `report/final_report.md`, and update `design/README.md`.
