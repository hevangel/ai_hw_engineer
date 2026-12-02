# Step `formal_native_prove`

SymbiYosys native prove (free core stub)

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -f intel_8008_native.sby prove`
- Result: PASS, 0 s
- Timestamp: 2026-12-02 04:09:37
- Source hash: 1dfa7bbcea1dfb17
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_native_prove.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  4:09:36 [intel_8008_native_prove] engine_0: CNF compute =     0.00 sec (  2.28 %)
SBY  4:09:36 [intel_8008_native_prove] engine_0: Refinement  =     0.00 sec (  0.00 %)
SBY  4:09:36 [intel_8008_native_prove] engine_0: TOTAL       =     0.09 sec (100.00 %)
SBY  4:09:36 [intel_8008_native_prove] engine_0: Property proved.  Time =     0.10 sec
SBY  4:09:36 [intel_8008_native_prove] engine_0: Counter-example is not available.
SBY  4:09:36 [intel_8008_native_prove] engine_0: finished (returncode=0)
SBY  4:09:36 [intel_8008_native_prove] engine_0: Status returned by engine: PASS
SBY  4:09:36 [intel_8008_native_prove] summary: Elapsed clock time [H:MM:SS (secs)]: 0:00:00 (0)
SBY  4:09:36 [intel_8008_native_prove] summary: Elapsed process time [H:MM:SS (secs)]: 0:00:00 (0)
SBY  4:09:36 [intel_8008_native_prove] summary: engine_0 (abc pdr) returned PASS
SBY  4:09:36 [intel_8008_native_prove] summary: engine_0 did not produce any traces
SBY  4:09:36 [intel_8008_native_prove] DONE (PASS, rc=0)
```
