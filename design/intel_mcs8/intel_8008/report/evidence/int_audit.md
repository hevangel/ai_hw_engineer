# Step `int_audit`

interrupt and reset audit (T1I jam, RST vectors, HLT wake, wait, held request)

- Command (from repo root): `sh design/intel_mcs8/intel_8008/scripts/run_int_audit.sh`
- Result: PASS, 0 s
- Timestamp: 2026-12-02 04:17:31
- Source hash: bb713e5da3ac8114
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/int_audit.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
int_audit: 100 checks, 0 errors
PASS: interrupt/reset audit, 100 checks
- /projects/sandbox/ai_hw_engineer/design/intel_mcs8/intel_8008/tb/tb_int_audit.sv:168: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 15ns; walltime 0.001 s; speed 16.712 us/s
- Verilator: cpu 0.001 s on 1 threads; allocated 6 MB
```
