# Original Am486DX Bx bring-up

The transaction-level `amd_am486dx` top reuses the 486 integer,
write-through cache, and integrated x87 RTL.

The reset ROM passed on Verilator 5.048. The first physical fetch was
`FFFFFFF0h`, EDX read `00000411h`, and CR0 read `60000010h` even after a
software attempt to clear ET. EFLAGS.ID stayed clear. CPUID raised #UD at
`F000:003C` and WAIT with MP and TS set raised #NM at `F000:0063`.
FNINIT, FLD1 and FSTP stored `3F800000h` in RAM with no external
coprocessor cycle. The test reached HLT with a successor offset of
`00A6h`.

```sh
design/intel_80486dx/scripts/run_variants.sh
```

The [Linux 1.2.13 fixture](../../../../system/linux_1_2_13/README.md)
booted the pinned Slackware kernel with `LINUX12_CPUS=am486dx`. The
test init and archived shell completed in 77,463,552 clocks after 2,134
timer IRQs, 455 disk IRQs and 452 ATA sectors. The guest mounted its Minix
root, entered ring 3 and passed file I/O and copy-on-write checks.

Native pin timing, boundary scan, BIST, and the later AMD variants
remain open.
