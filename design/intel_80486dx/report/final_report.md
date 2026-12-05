# Intel i486 DX verification

From the design directory, run `bash scripts/run_all.sh` with Verilator,
Yosys, a C++ toolchain and GNU binutils on the path. Results below use
Verilator 5.048 and Yosys 0.52.

| Check | Result |
| --- | --- |
| Cache array | 3,115 directed lookups passed across all ways and sets, including all 16 store masks. Yosys proved the invariants at representative set zero and found a reachable fill followed by a hit. |
| Cache controller | Directed fill, replacement, store, bypass, snoop and stalled-transfer cases passed. Eight-step SAT checks passed against an abstracted array, with a reachable fill. |
| Native 32-bit sequencer | The pin-level simulation passed wait-state, cache-burst, READY#/BRDY#, HOLD and LOCK# checks. Eight-step SAT checks passed with a reachable transfer. |
| Processor reset program | Both interfaces reached HLT with 33 exact post-instruction addresses and 53 instruction bus words. The program checked reset, BSWAP, XADD, CMPXCHG, misaligned transfers, INVD, WBINVD, x87 arithmetic, FERR# and IGNNE#. |
| Protected-mode paging ROM | Passed with exact faulting EIPs and error codes for three #PF, two #AC and one #GP. PTE read counts were 2/1/2/1/1 across one TLB set, exercising replacement and single-page INVLPG. The bus monitor verified PCD/PWT on both halves of a split read and observed no data write for the faulting unaligned store. |
| Lint and synthesis | Both processor tops passed Verilator lint. The cache controller and native bus sequencer passed Yosys generic synthesis and structural checks. |

The shared core also passed the existing 386 lint and review scripts in
`design/intel_80386/intel_80386dx/scripts/`. The DX review passed 86 checks and the SX
review passed 15 checks.

The reset program is a directed test ROM. Historical BIOS and DOS runs,
full integer and x87 instruction coverage, composite-operand alignment,
locked page-table re-reads, remaining native bus behavior and physical
validation are still open.
