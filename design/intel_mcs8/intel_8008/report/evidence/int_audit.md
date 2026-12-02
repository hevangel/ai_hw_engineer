# Step `int_audit`

interrupt and reset audit (T1I jam, RST vectors, HLT wake, wait, held request)

- Command (from repo root): `sh design/intel_mcs8/intel_8008/scripts/run_int_audit.sh`
- Result: PASS, 6 s
- Timestamp: 2026-12-02 03:16:00
- Source hash: 43a2804c61f4c9ac
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/int_audit.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
  122 |         mem[8'h28] = 8'h00;
      |            ^
%Warning-WIDTHEXPAND: /projects/sandbox/ai_hw_engineer/design/intel_mcs8/intel_8008/tb/tb_int_audit.sv:132:44: Bit extraction of array[16383:0] requires 14 bit index, not 8 bits.
                                                                                                             : ... note: In instance 'tb_int_audit'
  132 |         mem[0] = 8'h06; mem[1] = 8'h11; mem[8'h08] = 8'h00;
      |                                            ^
int_audit: 100 checks, 0 errors
PASS: interrupt/reset audit, 100 checks
- /projects/sandbox/ai_hw_engineer/design/intel_mcs8/intel_8008/tb/tb_int_audit.sv:168: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 15ns; walltime 0.001 s; speed 15.616 us/s
- Verilator: cpu 0.001 s on 1 threads; allocated 6 MB
```
