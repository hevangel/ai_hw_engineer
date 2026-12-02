# Step `formal_core_alu_logic`

core PDR ALU result/flags for AND, OR (per source), XOR A and INR/DCR

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -j 8 -f intel_8008.sby alu8 a4s0 a4s1 a4s2 a4s3 a4s4 a4s5 a4s6 a5s0 a6s0 a6s1 a6s2 a6s3 a6s4 a6s5 a6s6`
- Result: PASS, 616 s
- Timestamp: 2026-12-02 04:07:34
- Source hash: 1dfa7bbcea1dfb17
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_core_alu_logic.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  4:07:33 [intel_8008_a4s6] engine_0: CNF compute =    17.39 sec (  2.85 %)
SBY  4:07:33 [intel_8008_a4s6] engine_0: Refinement  =     0.00 sec (  0.00 %)
SBY  4:07:33 [intel_8008_a4s6] engine_0: TOTAL       =   609.10 sec (100.00 %)
SBY  4:07:33 [intel_8008_a4s6] engine_0: Property proved.  Time =   609.11 sec
SBY  4:07:33 [intel_8008_a4s6] engine_0: Counter-example is not available.
SBY  4:07:33 [intel_8008_a4s6] engine_0: finished (returncode=0)
SBY  4:07:33 [intel_8008_a4s6] engine_0: Status returned by engine: PASS
SBY  4:07:33 [intel_8008_a4s6] summary: Elapsed clock time [H:MM:SS (secs)]: 0:10:16 (616)
SBY  4:07:33 [intel_8008_a4s6] summary: Elapsed process time [H:MM:SS (secs)]: 0:49:22 (2962)
SBY  4:07:33 [intel_8008_a4s6] summary: engine_0 (abc pdr) returned PASS
SBY  4:07:33 [intel_8008_a4s6] summary: engine_0 did not produce any traces
SBY  4:07:33 [intel_8008_a4s6] DONE (PASS, rc=0)
```
