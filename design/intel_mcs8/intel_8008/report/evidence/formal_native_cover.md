# Step `formal_native_cover`

SymbiYosys native cover

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -f intel_8008_native.sby cover`
- Result: PASS, 4 s
- Timestamp: 2026-12-02 04:09:42
- Source hash: 1dfa7bbcea1dfb17
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_native_cover.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  4:09:41 [intel_8008_native_cover] summary:   reached cover statement intel_8008_native._witness_.check_intel_8008_native_sv_241_cover_229 at intel_8008_native.sv:241.13-241.54 step 4
SBY  4:09:41 [intel_8008_native_cover] summary: cover trace: intel_8008_native_cover/engine_0/trace1.vcd
SBY  4:09:41 [intel_8008_native_cover] summary:   reached cover statement intel_8008_native._witness_.check_intel_8008_native_sv_242_cover_233 at intel_8008_native.sv:242.13-242.54 step 5
SBY  4:09:41 [intel_8008_native_cover] summary: cover trace: intel_8008_native_cover/engine_0/trace2.vcd
SBY  4:09:41 [intel_8008_native_cover] summary:   reached cover statement intel_8008_native._witness_.check_intel_8008_native_sv_238_cover_219 at intel_8008_native.sv:238.13-238.55 step 9
SBY  4:09:41 [intel_8008_native_cover] summary: cover trace: intel_8008_native_cover/engine_0/trace3.vcd
SBY  4:09:41 [intel_8008_native_cover] summary:   reached cover statement intel_8008_native._witness_.check_intel_8008_native_sv_244_cover_241 at intel_8008_native.sv:244.13-244.26 step 10
SBY  4:09:41 [intel_8008_native_cover] summary: cover trace: intel_8008_native_cover/engine_0/trace4.vcd
SBY  4:09:41 [intel_8008_native_cover] summary:   reached cover statement intel_8008_native._witness_.check_intel_8008_native_sv_243_cover_237 at intel_8008_native.sv:243.13-243.53 step 10
SBY  4:09:41 [intel_8008_native_cover] summary: and 2 further traces
SBY  4:09:41 [intel_8008_native_cover] summary: see intel_8008_native_cover/PASS for a complete summary
SBY  4:09:41 [intel_8008_native_cover] DONE (PASS, rc=0)
```
