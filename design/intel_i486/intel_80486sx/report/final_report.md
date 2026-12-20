# Early i486SX bring-up

The transaction-level `intel_80486sx` top uses the 486 integer and
write-through cache RTL. The x87 engine is omitted during elaboration.

The initial reset ROM passed on Verilator 5.048. The first physical fetch was
`FFFFFFF0h`, EDX read `00000420h`, and CR0 read `60000010h` even after a
software attempt to clear ET. EFLAGS.ID stayed clear. CPUID raised #UD at
`F000:003C` and WAIT with MP and TS set raised #NM at `F000:0063`.
With EM and TS clear, FNINIT retired and the three status/control probes
returned `FFFFh`. With EM enabled, FLD raised #NM at `F000:0096` before
accessing the operand. The test reached HLT with a successor offset of
`00A6h`.

```sh
design/i486_reference/scripts/run_variants.sh
```

The [Linux 1.2.13 fixture](../../../../system/linux_1_2_13/README.md)
booted the pinned Slackware kernel with `LINUX12_CPUS=486sx`. The kernel
ran its early x87 detection probe before loading its interrupt table.
The test init and archived shell completed in 77,463,552 clocks after
2,134 timer IRQs, 455 disk IRQs and 452 ATA sectors. The guest mounted
its Minix root, entered ring 3 and passed file I/O and copy-on-write
checks.

Package pins, the Intel487 SX upgrade path, BIST, and the other ESC
forms with EM and TS clear remain open.
