# Step `formal_core_cover`

SymbiYosys core cover

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -f intel_8008.sby cover`
- Result: PASS, 46 s
- Timestamp: 2026-12-02 04:42:41
- Source hash: bb713e5da3ac8114
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_core_cover.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
SBY  4:42:41 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_718_cover_1132 at ../src/intel_8008.sv:718.17-718.37 step 2
SBY  4:42:41 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace1.vcd
SBY  4:42:41 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_719_cover_1134 at ../src/intel_8008.sv:719.17-719.68 step 2
SBY  4:42:41 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace10.vcd
SBY  4:42:41 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_729_cover_1165 at ../src/intel_8008.sv:729.17-729.55 step 4
SBY  4:42:41 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace11.vcd
SBY  4:42:41 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_733_cover_1175 at ../src/intel_8008.sv:733.17-733.38 step 4
SBY  4:42:41 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace12.vcd
SBY  4:42:41 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_728_cover_1161 at ../src/intel_8008.sv:728.17-728.63 step 6
SBY  4:42:41 [intel_8008_cover] summary: and 8 further traces
SBY  4:42:41 [intel_8008_cover] summary: see intel_8008_cover/PASS for a complete summary
SBY  4:42:41 [intel_8008_cover] DONE (PASS, rc=0)
```
