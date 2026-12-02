# Step `formal_core_g1g2`

core PDR groups G1 (bus strobes, write bounds, READY freeze) and G2 (ring invariant, PC wrap)

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -j 2 -f intel_8008.sby prove_g1 prove_g2`
- Result: PASS, 23 s
- Timestamp: 2026-12-02 03:45:06
- Source hash: 1dfa7bbcea1dfb17
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_core_g1g2.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  3:45:06 [intel_8008_prove_g2] engine_0: CNF compute =     0.37 sec (  1.76 %)
SBY  3:45:06 [intel_8008_prove_g2] engine_0: Refinement  =     0.00 sec (  0.00 %)
SBY  3:45:06 [intel_8008_prove_g2] engine_0: TOTAL       =    21.26 sec (100.00 %)
SBY  3:45:06 [intel_8008_prove_g2] engine_0: Property proved.  Time =    21.26 sec
SBY  3:45:06 [intel_8008_prove_g2] engine_0: Counter-example is not available.
SBY  3:45:06 [intel_8008_prove_g2] engine_0: finished (returncode=0)
SBY  3:45:06 [intel_8008_prove_g2] engine_0: Status returned by engine: PASS
SBY  3:45:06 [intel_8008_prove_g2] summary: Elapsed clock time [H:MM:SS (secs)]: 0:00:23 (23)
SBY  3:45:06 [intel_8008_prove_g2] summary: Elapsed process time [H:MM:SS (secs)]: 0:00:25 (25)
SBY  3:45:06 [intel_8008_prove_g2] summary: engine_0 (abc pdr) returned PASS
SBY  3:45:06 [intel_8008_prove_g2] summary: engine_0 did not produce any traces
SBY  3:45:06 [intel_8008_prove_g2] DONE (PASS, rc=0)
```
