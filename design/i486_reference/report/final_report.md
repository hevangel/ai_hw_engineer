# 486 transaction reference verification

From the design directory, run `bash scripts/run_all.sh` with Verilator,
Yosys, a C++ toolchain and GNU binutils on the path. Results below use
Verilator 5.048 and Yosys 0.52. The [design README](../README.md) lists
the ROM fixtures for the optional firmware checks. [i486DX issue](https://github.com/hevangel/ai_hw_engineer/issues/399)

| Check | Result |
| --- | --- |
| Cache array | 3,115 directed lookups passed across all ways and sets, including all 16 store masks. Yosys proved the invariants at representative set zero and found a reachable fill followed by a hit. |
| Cache controller | Directed fill, replacement, store, bypass, snoop and stalled-transfer cases passed. Eight-step SAT checks passed against an abstracted array, with a reachable fill. |
| Native bus sequencer | The pin-level simulation passed wait-state, cache-burst, dynamic width and physical lane checks, plus READY#/BRDY#, HOLD, LOCK#, BOFF# restart, AHOLD, the two-cycle INTA handshake, data parity on accepted physical lanes, and PLOCK# during cache-fill and narrow-bus continuations. Eight-step SAT checks passed with a reachable transfer. |
| Processor reset program | The transaction top and native bus with 32-, 16-, and 8-bit reads reached HLT with 41 exact post-instruction addresses and 61 instruction bus words per run. The program checked reset, BSWAP, XADD, CMPXCHG, misaligned transfers, INVD, WBINVD, x87 arithmetic, FERR#, IGNNE# and A20M# cache aliasing. |
| Protected-mode paging ROM | Passed with exact faulting EIPs and error codes for three #PF, two #AC and one #GP. PTE read counts were 2/1/2/1/1 across one TLB set, exercising replacement and single-page INVLPG. The bus monitor verified PCD/PWT on both halves of a split read and observed no data write for the faulting unaligned store. It also verified that locked PDE and PTE rereads preserve concurrent changes and use the updated page frame. |
| Hardware IRQ and snoop ROM | The native pins delivered the second INTA byte as the vector and used four recovery clocks. The handler returned through IRET with the expected stack frame. AHOLD/EADS# invalidated a cached line and exposed the externally updated memory. |
| Bochs legacy BIOS | The pinned 64 KiB image reached PIC initialization after 313,882 retirements. The bench matched 45 I/O transactions at their exact instruction offsets and verified keyboard initialization, the RTC-derived tick count, and timer and video vectors. |
| Bochs VGA option ROM | The pinned 32 KiB image entered at `C000:0003` and installed INT 10h at `C000:0147`. The BIOS data area showed 80-column mode 3, and the bench found the system BIOS banner in text memory after returning to `F000:E232` at 554,272 retirements. |
| Bochs POST and FreeDOS 1.4 | POST completed at INT 19h after 596,332 retirements with one ATA disk detected. The BIOS loaded the MBR at `0000:7C00` with DL=`80h`. FreeCOM printed `I486 DOS BOOT OK` after 3,241,984 retirements, 370 ATA sector reads, and 1,016 timer IRQs. |
| Windows 3.1 standard mode | The PCjs disk booted PC DOS 3.30, loaded HIMEM, and launched `WIN /S`. Program Manager received `WM_CREATE` and `WM_PAINT` on both cores. The i486DX word interface reached the paint check after 13,857,826 retirements. The i386DX pins reached it after 14,487,930 retirements. Both observed 95,834 VGA aperture writes. |
| Lint and synthesis | Both processor tops passed Verilator lint. The cache controller and native bus sequencer passed Yosys generic synthesis and structural checks. |

The shared variant ROM also passed with the Intel `A_STEP` option.
The Intel A-step accepted `0F A6/A7` for byte and word CMPXCHG and
reported #UD at `F000:00C7` on the rejected revised word form. The
Am486DX Bx and Intel i486SX took #UD on the older forms, including the
word form at `F000:00B5`. Each profile completed a locked CMPXCHG read
and write on its supported encoding and retired HLT at successor
offset `00ECh`. The A-step opcode profile also passed the Slackware
Linux 1.2.13 boot, including ATA I/O and copy-on-write.
[Linux fixture and results](../../../system/linux_1_2_13/README.md)

The shared core also passed the existing 386 lint and review scripts in
`design/intel_80386/intel_80386dx/scripts/`. The DX review passed 86 checks and the SX
review passed 15 checks.

The boot test uses the word-transaction interface with modeled peripherals.
The ATA fixture exercises read-only PIO16, and the simulated PIT uses an
accelerated IRQ0 period. The DOS disk copy runs a minimal conventional-memory
startup with the upstream kernel and command interpreter.

Full integer and x87 instruction coverage, composite-operand alignment,
remaining native bus behavior and physical validation are still open.

## Protection cases (2026-12-23, issue #602)

`scripts/run_privilege.sh` with Verilator 5.055:

| Model | 32-bit cases | Debug, x87, delivery | 16-bit cases | Pentium cases |
| --- | --- | --- | --- | --- |
| 80286 | - | - | 82, 3 open | - |
| 386 core, 386 profile | 164, 1 open | 26 | 79 | - |
| 386 core, 486 profile | 173, 1 open | 30 | 79 | - |
| 80486DX pipeline | 174 | 30 | - | - |
| Pentium P5 | 172 | 30 | 78 | 31 |

Every other case matches. The open cases are those on which Intel's manuals
disagree. See [tb/privilege](../tb/privilege/README.md). The debug cases found
that the 486 profile did not check the alignment of x87 operands; it does now.

## Bus arbitration (2026-12-27, issue #623)

`scripts/run_arbitration.sh` with Verilator 5.054 passes all 166 runs on 13 models. The
RTL before the fixes failed 57 of the first 141. See [tb/arbitration](../tb/arbitration/README.md).

| Check | Result |
| --- | --- |
| Snoop during the first word of a fill, with BS8# and BS16# | The line is discarded. Before: old data in 199 and 197 of 200 loops |
| Descriptor updates against a second master | 0 undone. Before: 716 in 1500 loops |
| `run_formal.sh`, with a new assertion that no snooped line is installed | pass; the old controller fails it |
| `run_sim.sh`, `run_variants.sh`, `run_privilege.sh`, `run_synth.sh` | pass |
| Linux 1.2.13 boot | pass, 77,463,552 clocks |

The Cx486 simulations pass too. The boots of FreeDOS and Windows were not repeated. See the
[failure note](../../../failure_notes/2026-12-27-x86-second-bus-master.md).
