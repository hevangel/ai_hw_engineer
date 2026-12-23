# Linux 1.2.13 bring-up

The shared boot test runs the Slackware 3.0 Linux 1.2.13 kernel and its
archived shell on the 386 model and the 486 transaction reference profiles. It checks `uname`, ATA
root mounting, file I/O, demand paging, fork and wait, and copy-on-write. See the
[fixture specification](spec/spec.md) and [bring-up checks](plans/testplan.md).

Download the Slackware 3.0 **bare** boot image and **color.gz** root image.
The script verifies both SHA-256 hashes and prepares a temporary disk
with a test init. Run from the repository root with Verilator, GNU binutils,
Python 3 and a C++ toolchain.

```sh
LINUX12_BOOT_DISK=/path/to/bare LINUX12_ROOT_DISK=/path/to/color.gz \
  bash system/linux_1_2_13/scripts/run_boot.sh
```

To select variant configurations, set `LINUX12_CPUS` on the same
invocation. The names are `486a` for the Intel i486DX A-step opcode map,
`486sx` for the early Intel i486SX, `am486dx` for the AMD Am486DX Bx,
`cx486dlc`, `cx486slc` and `cx486dx` for the Cyrix Cx486 models with their
on-chip caches enabled, and `am5x86` or `am5x86wt` for the AMD Am5x86 in
write-back or write-through mode. The Am5x86 runs at its bus pins with a 4x
core clock while a second bus master snoops recently used lines.

[Slackware 3.0 bare boot image](https://www.ibiblio.org/pub/historic-linux/distributions/slackware-3.0/bootdsks.144/bare)
 · [Slackware 3.0 color root image](https://www.ibiblio.org/pub/historic-linux/distributions/slackware-3.0/rootdsks/color.gz)

## Verification

The reference simulations mounted the Minix partition at `/dev/hda1`, ran the test
init, and printed `LINUX BRINGUP OK`. The archived `uname` reported release
`1.2.13` and the matching processor on each run.

| CPU | Test interface | Clocks | Timer IRQs | Disk IRQs | ATA sectors read |
| --- | --- | ---: | ---: | ---: | ---: |
| i386DX | Native pins | 83,279,872 | 2,272 | 455 | 452 |
| 486 transaction reference | Word transactions | 77,463,552 | 2,134 | 455 | 452 |
| 486 reference with Intel A-step opcodes | Word transactions | 77,463,552 | 2,134 | 455 | 452 |
| i486SX | Word transactions | 77,463,552 | 2,134 | 455 | 452 |
| Am486DX Bx | Word transactions | 77,463,552 | 2,134 | 455 | 452 |
| Am5x86, write-back, 4x | Native pins | 23,486,464 | 668 | 455 | 452 |
| Am5x86, write-through, 4x | Native pins | 24,420,352 | 695 | 455 | 452 |

Clocks are bus clocks.

The i386 lint and directed review passed, with 86 DX and 15 SX checks.
The 486 reference suite also passed, including the existing Bochs and FreeDOS
boot regression.
