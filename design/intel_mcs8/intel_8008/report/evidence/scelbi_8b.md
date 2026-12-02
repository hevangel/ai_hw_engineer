# Step `scelbi_8b`

SCELBI 8B system regression (functional core)

- Command (from repo root): `SCELBI_TEST_PORT=${SCELBI_TEST_PORT:-18080} sh system/scelbi_8b/scripts/run_all.sh`
- Result: PASS, 116 s
- Timestamp: 2026-12-02 04:47:48
- Source hash: 4fc6cbd90dec119e
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/scelbi_8b.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
- Verilator: $finish at 3ns; walltime 0.000 s; speed 18.742 us/s
- Verilator: cpu 0.000 s on 1 threads; allocated 6 MB
RTL retired 2167972 instructions, 67 console bytes
- /projects/sandbox/ai_hw_engineer/work/tb_oracle/tb_oracle.sv:71: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 43us; walltime 4.661 s; speed 9.339 us/s
- Verilator: cpu 4.618 s on 1 threads; allocated 6 MB
oracle: 1465000 instructions, 199 console bytes
rtl: 1999999 instructions, 199 console bytes
PASS: 1465000 instructions and 199 console bytes agree exactly (rtl continues past the oracle's stop)
Composed /projects/sandbox/ai_hw_engineer/system/scelbi_8b/src/rom/scelbal_sc1.bin -> /projects/sandbox/ai_hw_engineer/system/scelbi_8b/build/scelbal.hex
SCELBI 8B complete flow passed
```
