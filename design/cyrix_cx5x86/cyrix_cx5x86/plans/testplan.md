# Test plan

| Test | Checks |
| --- | --- |
| `tb/directed.s` | Identification, added instructions, prediction, interlocks, interrupts, cache modes, snoops and device writes; at two memory wait settings |
| `tb/tb_cyrix_cx5x86_l1.sv` | Random reads, writes, snoops, device writes, flushes and mode changes against a flat reference memory |
| `tb/native_compare.py` | Random 32-bit programs compared with the host x86 CPU in four configurations: plain, prediction, write-back, paging with timer interrupts |
| Linux 1.2.13 | Boot to user space and run smoke tests, write-back and write-through |
| Intel 486 regression | The shared pipeline with the parameter off |

The host comparison needs an x86-64 Linux host that can run 32-bit binaries. It
compares only architecturally defined results.
