# Original Am486DX Bx bring-up

The transaction-level `amd_am486dx` top reuses the 486 integer,
write-through cache, and integrated x87 RTL.

The initial reset ROM passed on Verilator 5.048. The first physical fetch was
`FFFFFFF0h`, EDX read `00000411h`, and CR0 read `60000010h` even after a
software attempt to clear ET. EFLAGS.ID stayed clear. CPUID raised #UD at
`F000:003C` and WAIT with MP and TS set raised #NM at `F000:0063`.
FNINIT, FLD1 and FSTP stored `3F800000h` in RAM with no external
coprocessor cycle. The test reached HLT with a successor offset of
`00A6h`.

```sh
design/i486_reference/scripts/run_variants.sh
```

The extended variant ROM verified the revised byte and word CMPXCHG
encodings and their locked memory form. The legacy word opcode raised
#UD at `F000:00B5`, and the test retired HLT at successor offset
`00ECh`.

The [Linux 1.2.13 fixture](../../../../system/linux_1_2_13/README.md)
booted the pinned Slackware kernel with `LINUX12_CPUS=am486dx`. The
test init and archived shell completed in 77,463,552 clocks after 2,134
timer IRQs, 455 disk IRQs and 452 ATA sectors. The guest mounted its Minix
root, entered ring 3 and passed file I/O and copy-on-write checks.

Native electrical timing, BIST, and the later AMD variants remain open.

## Native package verification

```sh
design/amd_am486/amd_am486dx/scripts/run_package.sh
yosys -p 'read_verilog -sv design/amd_am486/amd_am486dx/src/amd_am486dx_tap.sv; synth -noabc -top amd_am486dx_tap; check -assert'
```

The package diagnostic passed on Verilator 5.048. It read `00411013h`
after TAP reset, confirmed the four-bit instruction capture and one-bit
BYPASS paths, and scanned the 104-cell boundary register through
SAMPLE/PRELOAD and EXTEST. It checked TDO enables, pause/resume, and
independence from processor RESET. In normal operation, the first fetch
used physical `FFFFFFF0h`, then the boot stub retired HLT and completed
the Halt special cycle. Yosys 0.52 synthesized the TAP and reported no
structural problems.

The Bx package model has no transistor timing model. The RUNBIST
instruction reports failure pending a BIST implementation.
