# Step `sim`

directed, SCELBAL 200k, ring differential + legacy witness, opcode ledger, native pin tests, native mutants

- Command (from repo root): `sh design/intel_mcs8/intel_8008/scripts/run_sim.sh`
- Result: PASS, 119 s
- Timestamp: 2026-12-02 01:24:21
- Source hash: 2b1a02a8f0a80b42
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/sim.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
killed: ready_ignored ([180] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program )
killed: no_wait_hold ([200] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program )
killed: int_mid_instruction ([1140] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program)
killed: int_ignored_stopped ([40] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program 0)
killed: sync_phase ([20] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program 0)
killed: lmr_two_exec ([1780] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program)
killed: ret_cond_exec ([50320] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: progra)
killed: jump_not_taken_exec ([24100] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: progra)
killed: pcw_data_late ([1820] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program)
killed: cc_swap ([920] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program )
killed: bus_contention_t3 ([80] %Fatal: tb_native.sv:81: Assertion failed in tb_native.unnamedblk1: native: program 0)
PASS: 11 of 11 native mutants killed
```
