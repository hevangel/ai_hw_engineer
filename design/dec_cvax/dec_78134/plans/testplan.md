# CFPA 78134 Testplan
- Verilator 5.054 `--lint-only -Wall`: 0 warnings.
- Differential simulation vs host SIMH `/usr/bin/vax` V3.8-1: 429+ vectors across F/D/G ops, rounding ties, `CVT*`/`CVTR*`, `EMODF/D/G`, `MULL`/`DIVL`/`EMUL`/`EDIV`, traps/faults, dirty-zero, and 300 random vectors.
- Hardware latency check in `tb_dec_78134.sv`: assert every `MUL` completes in `<= 6` cycles (confirming 4-cycle radix-16 datapath).
- Yosys 0.71 `read_slang` synthesis: `check -assert`, 0 problems.
