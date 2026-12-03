# Step `scelbi_8b`

SCELBI 8B system regression (native 8008 via intel_8008_bus)

- Command (from repo root): `SCELBI_TEST_PORT=${SCELBI_TEST_PORT:-18080} sh system/scelbi_8b/scripts/run_all.sh`
- Result: PASS, 1008 s
- Timestamp: 2026-12-03 00:18:26
- Source hash: 395c4dd2c5a9c953
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/scelbi_8b.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=sby has no --version; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
- Verilator: $finish at 16ns; walltime 0.001 s; speed 21.796 us/s
- Verilator: cpu 0.001 s on 1 threads; allocated 6 MB
RTL retired 2000000 instructions, 67 console bytes
- /projects/sandbox/ai_hw_engineer/work/tb_oracle/tb_oracle.sv:73: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 318us; walltime 14.422 s; speed 22.071 us/s
- Verilator: cpu 14.421 s on 1 threads; allocated 6 MB
oracle: 1465000 instructions, 199 console bytes
rtl: 1999999 instructions, 199 console bytes
PASS: 1465000 instructions and 199 console bytes agree exactly (rtl continues past the oracle's stop)
Composed /projects/sandbox/ai_hw_engineer/system/scelbi_8b/src/rom/scelbal_sc1.bin -> /projects/sandbox/ai_hw_engineer/system/scelbi_8b/build/scelbal.hex
SCELBI 8B complete flow passed
```
