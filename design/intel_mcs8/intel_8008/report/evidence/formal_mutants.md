# Step `formal_mutants`

formal negative controls; every mutant must FAIL

- Command (from repo root): `sh design/intel_mcs8/intel_8008/scripts/run_formal_mutants.sh`
- Result: PASS, 9 s
- Timestamp: 2026-12-02 04:10:22
- Source hash: 1dfa7bbcea1dfb17
- Log (not committed): `design/intel_mcs8/intel_8008/build/logs/formal_mutants.log`
- Tools: verilator=rev vUNKNOWN-built20260516-4e853d8; yosys=Yosys 0.71 (git sha1 b4c586fd3, Release, Clang /workspace/YoWASP/yosys/wasi-sdk-33.0-x86_64-linux/share/cmake/../..//bin/clang++ 22.1.0); sby=usage: sby [options] [<jobname>.sby [tasknames] | <dirname>]; z3=Z3 version 5.4.1 - 64 bit; yices=Yices 2.6.5; python=Python 3.11.15

Last log lines:

```
killed int_dropped: 
killed int_mid_instruction: 
killed pc_imm_skip: 
killed phase_commit_twice: 
killed phase_sync_alter: 
killed ready_ignored_core: 
killed ring_depth_ret: 
killed ring_push_lost: 
killed ring_sp_skip: 
killed stopped_deaf: 
killed wait_ready_ignored: 
PASS: 15 of 15 formal mutants killed
```
