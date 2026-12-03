# Step `micral_n`

Micral N system regression (native 8008 via intel_8008_bus)

- Command (from repo root): `MICRAL_TEST_PORT=${MICRAL_TEST_PORT:-18081} sh system/micral_n/scripts/run_all.sh`
- Result: PASS, 33 s
- Timestamp: 2026-12-03 00:01:35
- Source hash: 2a9429c902aa8ff1
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/micral_n.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=sby has no --version; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 129ns; walltime 0.006 s; speed 20.949 us/s
- Verilator: cpu 0.006 s on 1 threads; allocated 6 MB
PASS: host POKE every clock never swallowed a CPU store (12 collisions with CPU stores)
- /projects/sandbox/ai_hw_engineer/system/micral_n/tb/tb_poke.sv:62: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 28ns; walltime 0.002 s; speed 12.943 us/s
- Verilator: cpu 0.002 s on 1 threads; allocated 6 MB
Prepared /projects/sandbox/ai_hw_engineer/system/micral_n/src/rom/mo5_input_output.bin -> /projects/sandbox/ai_hw_engineer/system/micral_n/build/mo5_input_output.hex
Composed /projects/sandbox/ai_hw_engineer/system/micral_n/src/rom/micral_bootloader.bin + /projects/sandbox/ai_hw_engineer/system/micral_n/src/rom/micral_monitor.bin -> /projects/sandbox/ai_hw_engineer/system/micral_n/build/micral_rom.hex
PASS: HTTP/Verilator backend MO5 demo, 3369 instructions, port 23 data a4, TRAP at 0001
PASS: MIC-01 monitor over HTTP ? panel procedure boots the ROM, prompt, unknown-command '?', M prompt, and CR cancel all round-trip through the ASR-33
```
