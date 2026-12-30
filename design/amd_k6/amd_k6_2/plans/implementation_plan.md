# AMD-K6-2 implementation plan

The K6-2 is the K6 with other multimedia units, 21 new instructions and new memory control. Both stay one source tree:
the files that they share live in [`amd_k6/src`](../../amd_k6/src) and take a parameter `GEN` (0 K6, 1 Model 8/[7:0],
2 Model 8/[F:8]). Files that only the K6-2 has are in [`src`](../src). With `GEN` 0 nothing of the K6 may change.

**State:** steps 1 to 6 are done. Results are in the [report](../report/final_report.md).

| Step | Content | Done when |
| --- | --- | --- |
| 1 | Specification from the data sheet, the 3DNow! manual and AMD's papers and patents; the table of PFRCP and PFRSQRT | Each rule has a source or is an assumption; accuracy as published |
| 2 | 3DNow! ALU and multiplier, second MMX ALU, shared shifter | Units match an oracle written from the manual, and the host for MMX |
| 3 | Decoding of DS2 tables 14 to 17 and of the suffix byte; two multimedia operations per clock | Each row of the tables; OPT table 5 clock by clock |
| 4 | PREFETCH, prefetching of data lines, FEMMS, CPUID, reset values | Random programs with 3DNow! instructions; rules |
| 5 | Model 8/[F:8]: EFER, UWCCR, PSOR, PFIR, WHCR, write merge buffer, EWBEC, global pages, ratio 6.0, its boundary scan | Rules for each; random programs with random ranges and order |
| 6 | Top `k6_2.sv`; proofs, synthesis; regression of the K6 | All scripts pass for `GEN` 0, 1 and 2 |

## How the shared files differ by `GEN`

| File | Change |
| --- | --- |
| `k6_decode`, `k6_predecode`, `k6_long`, `k6_opgen` | Parameter `M8`: 3DNow! and PREFETCH, MMX in both short decoders, ADC and SBB from the ROM |
| `k6_sched` | Parameter `TWO`: multimedia operations in both pipelines, one of two waits for a shared unit |
| `k6_exec` | `k6_mmx2` in place of `k6_mmx` |
| `k6_mmx` | Split into `k6_mmx_alu`, `k6_mmx_shift` and `k6_mmx_mul`, which `k6_mmx2` uses too |
| `k6_tlb` | Parameter `GLOBAL`: a bit for global pages |
| `k6_lsu`, `k6_mem` | PREFETCH, data prefetching, ranges, PFIR, the translation that PFIR needs |
| `k6_core` | The write merge buffer between store path and memory control, only for `GEN` 2 |
| `k6_biu` | Writes that others need not wait for, and EWBE# switched off. Unused inputs in the K6 |
| `k6_sys`, `ucode/` | Registers. The microcode is one ROM for all: it reads what depends on the model from index registers |
| `k6`, `k6_chip`, `k6_pins` | Identification, boundary scan order, ratio 6.0 |

## Left for later

A run of games on the PC board of the K6 (`GEN=2 ../amd_k6/scripts/run_games.sh`): the script takes the K6-2, but the disk
images and ROMs are not in the repository. The K6-2 as part of a system is outside of the issue's scope.
