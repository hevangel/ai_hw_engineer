# Step `lint`

strict verilator lint, core and native top

- Command (from repo root): `sh design/intel_mcs8/intel_8008/scripts/run_lint.sh`
- Result: PASS, 0 s
- Timestamp: 2026-12-02 03:43:18
- Source hash: 1dfa7bbcea1dfb17
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/lint.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
- V e r i l a t i o n   R e p o r t:  rev vUNKNOWN-built20260516-4e853d8
- Verilator: Built from 0.056 MB sources in 2 modules, into 0.394 MB in 3 C++ files needing 0.000 MB
- Verilator: Walltime 0.029 s (elab=0.002, cvt=0.019, bld=0.000); cpu 0.029 s on 1 threads; allocated 23.016 MB
Intel 8008 strict lint passed
- V e r i l a t i o n   R e p o r t:  rev vUNKNOWN-built20260516-4e853d8
- Verilator: Built from 0.101 MB sources in 3 modules, into 0.428 MB in 3 C++ files needing 0.000 MB
- Verilator: Walltime 0.032 s (elab=0.002, cvt=0.020, bld=0.000); cpu 0.032 s on 1 threads; allocated 23.398 MB
Intel 8008 native top strict lint passed
```
