# Step `micral_n`

Micral N system regression (functional core)

- Command (from repo root): `MICRAL_TEST_PORT=${MICRAL_TEST_PORT:-18081} sh system/micral_n/scripts/run_all.sh`
- Result: PASS, 1 s
- Timestamp: 2026-12-02 04:47:50
- Source hash: 72b7a858efb836ae
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/micral_n.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
- Verilator: cpu 0.002 s on 1 threads; allocated 6 MB
PASS: MIC-01 monitor boots via the manual panel procedure, 
prints its prompt, echoes, cancels unknown commands, and prompts for M 
(901 instructions, 18 TTY bytes)
- /projects/sandbox/ai_hw_engineer/system/micral_n/tb/tb_monitor.sv:132: Verilog $finish
- S i m u l a t i o n   R e p o r t: Verilator 5.49
- Verilator: $finish at 17ns; walltime 0.002 s; speed 9.285 us/s
- Verilator: cpu 0.002 s on 1 threads; allocated 6 MB
Prepared /projects/sandbox/ai_hw_engineer/system/micral_n/src/rom/mo5_input_output.bin -> /projects/sandbox/ai_hw_engineer/system/micral_n/build/mo5_input_output.hex
Composed /projects/sandbox/ai_hw_engineer/system/micral_n/src/rom/micral_bootloader.bin + /projects/sandbox/ai_hw_engineer/system/micral_n/src/rom/micral_monitor.bin -> /projects/sandbox/ai_hw_engineer/system/micral_n/build/micral_rom.hex
PASS: HTTP/Verilator backend MO5 demo, 3201 instructions, port 23 data 8f, TRAP at 0001
PASS: MIC-01 monitor over HTTP — panel procedure boots the ROM, prompt, unknown-command '?', M prompt, and CR cancel all round-trip through the ASR-33
```
