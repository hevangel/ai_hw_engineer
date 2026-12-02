# Step `formal_core_g3`

core PDR group G3 (retirement contract), 16 partitions by class and op[7:6]

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -j 16 -f intel_8008.sby g3c0h0 g3c0h1 g3c0h2 g3c0h3 g3c1h0 g3c1h1 g3c1h2 g3c1h3 g3c2h0 g3c2h1 g3c2h2 g3c2h3 g3c3h0 g3c3h1 g3c3h2 g3c3h3`
- Result: PASS, 856 s
- Timestamp: 2026-12-02 04:32:12
- Source hash: bb713e5da3ac8114
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_core_g3.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: CNF compute =    20.71 sec (  2.44 %)
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: Refinement  =     0.00 sec (  0.00 %)
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: TOTAL       =   849.50 sec (100.00 %)
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: Property proved.  Time =   849.51 sec
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: Counter-example is not available.
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: finished (returncode=0)
SBY  4:32:12 [intel_8008_g3c3h1] engine_0: Status returned by engine: PASS
SBY  4:32:12 [intel_8008_g3c3h1] summary: Elapsed clock time [H:MM:SS (secs)]: 0:14:16 (856)
SBY  4:32:12 [intel_8008_g3c3h1] summary: Elapsed process time [H:MM:SS (secs)]: 0:28:23 (1703)
SBY  4:32:12 [intel_8008_g3c3h1] summary: engine_0 (abc pdr) returned PASS
SBY  4:32:12 [intel_8008_g3c3h1] summary: engine_0 did not produce any traces
SBY  4:32:12 [intel_8008_g3c3h1] DONE (PASS, rc=0)
```
