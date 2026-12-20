# Verification Plan — AMD Am29050

- **Lint**: `verilator --lint-only -Wall` on `amd_am29050` + FPU + 1 KB BTC + shared ALU/MMU.
- **FPU Unit Lockstep**: 957 IEEE-754 single/double vectors (`FADD/DADD/FSUB/DSUB/FMUL/DMUL/FDIV/DDIV/FDMUL/FEQ/DEQ/FGT/DGT/FGE/DGE/SQRT/CONVERT`) checked bit-for-bit against independent Python IEEE-754 oracle.
- **CPU Simulation Stages 1–4**:
  - Stage 1: Multi-seed, multi-timing lockstep against independent Python oracle.
  - Stage 2: Bus protocols, arbitration, `TEST_n`/`MSERR_n`, 1 KB BTC hit/invalidate.
  - Stage 3: 4 KB TLB + RMU0 translation + Am29050 FPU end-to-end (`FADD`/`FMUL`/`FDIV`/`SQRT`/`FMAC`/`MTACC`/`MFACC`/`DADD`/`FGT`/`FEQ`) + CC Accumulator (`gr2`/`gr3`) + `CFG.PRL == 0x20` + Hardware Breakpoint `IBA0`/`IBC0` + Monitor Mode (`RSN == 15`, ROM `0x10`) + Timer/WAIT/INTR/`WARN_n`.
  - Stage 4: Compiled 29K kernels + 453-step authentic 1997 G11 boot ROM.
- **Formal & Synthesis**: SBY `bmc`/`prove`/`cover` (`smtbmc yices`) and Yosys `synth -top amd_am29050 -noabc` + `check -assert`.
