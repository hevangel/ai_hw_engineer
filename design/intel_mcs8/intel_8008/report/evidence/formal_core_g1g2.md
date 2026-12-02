# Step `formal_core_g1g2`

core PDR groups G1 (bus strobes, write bounds, READY freeze) and G2 (ring invariant, PC wrap)

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -j 2 -f intel_8008.sby prove_g1 prove_g2`
- Result: PASS, 24 s
- Timestamp: 2026-12-02 03:16:26
- Source hash: 43a2804c61f4c9ac
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_core_g1g2.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  3:16:25 [intel_8008_prove_g2] engine_0: CNF compute =     0.40 sec (  1.77 %)
SBY  3:16:25 [intel_8008_prove_g2] engine_0: Refinement  =     0.00 sec (  0.00 %)
SBY  3:16:25 [intel_8008_prove_g2] engine_0: TOTAL       =    22.79 sec (100.00 %)
SBY  3:16:25 [intel_8008_prove_g2] engine_0: Property proved.  Time =    22.80 sec
SBY  3:16:25 [intel_8008_prove_g2] engine_0: Counter-example is not available.
SBY  3:16:25 [intel_8008_prove_g2] engine_0: finished (returncode=0)
SBY  3:16:25 [intel_8008_prove_g2] engine_0: Status returned by engine: PASS
SBY  3:16:25 [intel_8008_prove_g2] summary: Elapsed clock time [H:MM:SS (secs)]: 0:00:24 (24)
SBY  3:16:25 [intel_8008_prove_g2] summary: Elapsed process time [H:MM:SS (secs)]: 0:00:26 (26)
SBY  3:16:25 [intel_8008_prove_g2] summary: engine_0 (abc pdr) returned PASS
SBY  3:16:25 [intel_8008_prove_g2] summary: engine_0 did not produce any traces
SBY  3:16:25 [intel_8008_prove_g2] DONE (PASS, rc=0)
```
