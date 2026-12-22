# Cx486DX test plan

| Level | What it checks | Oracle |
| --- | --- | --- |
| `tb/tb_cx486dx.sv` with `dx_program.s` | 25 reports: reset identity, configuration registers, SMI_LOCK, FPU, 486 instructions | Expected values from the sources in the specification |
| `tb/tb_cx486dx_native32.sv` | Boot smoke test through the pin bus | Program completion |
| `system/linux_1_2_13` | Linux 1.2.13 boots with the on-chip cache filling from RAM | Kernel reaches user space |

The shared core and FPU keep their own verification in their design folders.
