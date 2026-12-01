# Step `formal_core_cover`

SymbiYosys core cover

- Command (from repo root): `cd design/intel_mcs8/intel_8008/formal && sby -f intel_8008.sby cover`
- Result: PASS, 46 s
- Timestamp: 2026-12-01 23:40:34
- Source hash: f10ec24a304dbed9
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_core_cover.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; python=Python 3.11.15

Last log lines:

```
SBY 23:40:33 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_672_cover_1128 at ../src/intel_8008.sv:672.17-672.37 step 2
SBY 23:40:33 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace1.vcd
SBY 23:40:33 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_673_cover_1130 at ../src/intel_8008.sv:673.17-673.68 step 2
SBY 23:40:33 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace10.vcd
SBY 23:40:33 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_683_cover_1161 at ../src/intel_8008.sv:683.17-683.55 step 4
SBY 23:40:33 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace11.vcd
SBY 23:40:33 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_687_cover_1171 at ../src/intel_8008.sv:687.17-687.38 step 4
SBY 23:40:33 [intel_8008_cover] summary: cover trace: intel_8008_cover/engine_0/trace12.vcd
SBY 23:40:33 [intel_8008_cover] summary:   reached cover statement intel_8008._witness_.check____src_intel_8008_sv_682_cover_1157 at ../src/intel_8008.sv:682.17-682.63 step 6
SBY 23:40:33 [intel_8008_cover] summary: and 8 further traces
SBY 23:40:33 [intel_8008_cover] summary: see intel_8008_cover/PASS for a complete summary
SBY 23:40:33 [intel_8008_cover] DONE (PASS, rc=0)
```
