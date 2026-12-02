# Step `formal_native_bmc`

SymbiYosys native bmc

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -f intel_8008_native.sby bmc`
- Result: PASS, 30 s
- Timestamp: 2026-12-02 04:44:35
- Source hash: bb713e5da3ac8114
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_native_bmc.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  4:44:35 [intel_8008_native_bmc] engine_0: Runtime:  CNF = 0.1 sec (0.5 %)  UNSAT = 28.1 sec (99.4 %)  SAT = 0.0 sec (0.0 %)  UNDEC = 0.0 sec (0.0 %)
SBY  4:44:35 [intel_8008_native_bmc] engine_0: LStart(P) = 10000  LDelta(Q) = 2000  LRatio(R) = 80  ReduceDB = 21  Vars = 129638  Used = 118940 (91.75 %)
SBY  4:44:35 [intel_8008_native_bmc] engine_0: Buffs = 19949. Dups = 0.   Hash hits = 3920.  Hash misses = 97194.  UniProps = 0.
SBY  4:44:35 [intel_8008_native_bmc] engine_0: No output asserted in 30 frames. Resource limit reached (conf limit 0). Time =    28.24 sec
SBY  4:44:35 [intel_8008_native_bmc] engine_0: Counter-example is not available.
SBY  4:44:35 [intel_8008_native_bmc] engine_0: finished (returncode=0)
SBY  4:44:35 [intel_8008_native_bmc] engine_0: Status returned by engine: PASS
SBY  4:44:35 [intel_8008_native_bmc] summary: Elapsed clock time [H:MM:SS (secs)]: 0:00:30 (30)
SBY  4:44:35 [intel_8008_native_bmc] summary: Elapsed process time [H:MM:SS (secs)]: 0:00:30 (30)
SBY  4:44:35 [intel_8008_native_bmc] summary: engine_0 (abc bmc3) returned PASS
SBY  4:44:35 [intel_8008_native_bmc] summary: engine_0 did not produce any traces
SBY  4:44:35 [intel_8008_native_bmc] DONE (PASS, rc=0)
```
