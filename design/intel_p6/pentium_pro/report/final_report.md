# Report: Pentium Pro

**State: in progress.** The core runs 16- and 32-bit integer programs: fetch, decoders, microcode sequencer,
out-of-order engine and data cache together. x87, segment loads, paging, exceptions, the L2 cache and the bus are
missing. An instruction that needs them stops the core and reports it.

| Block | Tests |
|---|---|
| Predictor (`p6_bpu`) | Patterns and loops from FOG 3.3, resolved after 2, 8 and 25 clocks |
| Rename, reorder buffer, reservation station (`p6_ooo`) | 9 random runs of 300,000 micro-ops against a sequential model |
| Memory order buffer and data cache (`p6_mob`) | 18 random runs of 200,000 micro-ops, half of them with a second processor that writes the same lines |
| Integer units (`p6_port0`, `p6_port1`) | 1,000,000 vectors taken from a real x86 processor |
| Core (`p6_core`) | 360 random programs with every integer instruction the decoders know, and ten C programs, compared with Unicorn after every instruction: registers, flags, next address; memory at the end |
| Decoders and front end | Micro-op counts against OPT appendix C (differences are listed in the [specification](../spec/spec.md)); clocks and mispredictions of directed loops (`tb/test_front.py`) |

`scripts/run_all.sh` repeats them. Every unit is lint-clean with `-Wall` and passes generic synthesis.
Size and clock rate have not been measured.

## Decoder size

The first decoder described the micro-ops of each instruction directly, once for D0, D1, D2 and the sequencer. Now a translator
(`p6_xlat`) finds a line in a microcode memory (`p6_urom`), and `p6_fill` puts registers, sizes and constants in. D0 delivers the
lines of long sequences too, so the sequencer needs no table of its own.

| | Before | Now |
|---|---|---|
| D0, gates | 37,496 | 7,849 |
| D1 and D2, gates each | 9,331 | 2,874 |
| Sequencer, gates | 28,712 | none, part of D0 |
| Decoders together | 84,871 | 13,597 |
| Longest path of D1, gates | 59 | 35 |
| `p6_front`, generic cells of `run_synth.sh` | 1.08 million | 19,058 |
| Synthesis of `p6_front` | 6 minutes | 2 seconds |

Gates are two-input gates and multiplexers after optimization with ABC. The path was measured in a run that keeps the depth
(D1 has 3,459 gates there). Clocks of the C programs did not change. Instructions of more than four micro-ops start one clock
earlier: CMPSB with three NOPs takes 4.1 clocks instead of 5, PUSHAD and POPAD 11 instead of 12.

`tb/tb_decode.sv` compares both decoders over every opcode, register field and operand form with random values:
6.5 million instructions, 11.4 million micro-ops, all equal, and every line is used. The old decoder is kept for this as `tb/p6_flow_ref.sv`.
This shows that nothing changed; that the micro-ops are right is shown by the programs compared with Unicorn.

## Speed of compiled programs

Clocks for the same C programs (`tb/bench/bench.c`, gcc -O2 for the Pentium instruction set) on three processors of this
repository, with their data in the first-level caches (`scripts/compare.sh`):

| Program | P6 | K5 | Pentium | K5 / P6 | Pentium / P6 |
|---|---|---|---|---|---|
| SORT, quicksort | 180,287 | 159,803 | 178,832 | 0.89 | 0.99 |
| CRC, table lookups | 123,123 | 121,928 | 194,783 | 0.99 | 1.58 |
| LIST, linked list | 58,840 | 73,970 | 130,005 | 1.26 | 2.21 |
| MATRIX, 16-bit product | 65,887 | 116,234 | 182,944 | 1.76 | 2.78 |
| LZ, packer | 94,039 | 121,672 | 157,578 | 1.29 | 1.68 |
| VM, bytecode interpreter | 144,859 | 108,484 | 153,953 | 0.75 | 1.06 |
| CALLS, recursion | 31,942 | 43,556 | 44,985 | 1.36 | 1.41 |
| STRING, words of a text | 170,950 | 203,111 | 213,189 | 1.19 | 1.25 |
| BITS, cipher rounds | 27,619 | 40,502 | 37,651 | 1.47 | 1.36 |
| Geometric mean | | | | 1.18 | 1.51 |

The K5 wins in SORT and VM. Their branches depend on random data, or are one indirect jump with many targets, and the
P6 predictor cannot follow them. Each miss costs 10 to 12 clocks, near Intel's minimum of 9; the short pipeline of the K5
loses fewer. The real P6 accepted this for a higher clock rate, which these numbers leave out.

Clocks with one feature switched off, second-level cache answering after 20 clocks (`scripts/run_core.sh`):

| Off | SORT | CRC | LIST | MATRIX | LZ | VM | CALLS | STRING | BITS | WALK |
|---|---|---|---|---|---|---|---|---|---|---|
| nothing | 180,596 | 123,246 | 59,802 | 66,021 | 94,622 | 145,063 | 32,262 | 171,295 | 27,763 | 48,778 |
| branch prediction | 231,131 | 142,660 | 90,081 | 102,264 | 129,600 | 189,596 | 67,907 | 313,590 | 27,766 | 49,834 |
| decoders D1 and D2 | 227,705 | 167,790 | 115,561 | 134,562 | 160,058 | 178,805 | 43,326 | 228,917 | 45,258 | 49,564 |
| out-of-order execution | 305,576 | 239,745 | 166,372 | 181,818 | 194,320 | 199,210 | 74,305 | 333,753 | 45,262 | 233,726 |
| store forwarding | 196,904 | 123,246 | 59,802 | 65,605 | 95,913 | 145,063 | 35,137 | 192,235 | 27,763 | 48,778 |
| more than one miss at a time | 180,596 | 123,246 | 59,802 | 66,021 | 94,622 | 145,063 | 32,262 | 171,322 | 27,763 | 184,302 |

WALK reads and writes 64 Kbytes, so it is the one program that misses all the time. MATRIX is 0.6 % faster without forwarding;
the reason has not been examined.

## What each feature saves

Clocks for the same micro-ops without the front end, from `scripts/run_sim.sh`:

| Test | With | Without |
|---|---|---|
| 300 groups of two ALU operations and a load, out of order or in order | 307 | 907 |
| Chain of loads beside unrelated ALU work, out of order or in order | 906 | 1,805 |
| 200 loads from different lines, L2 latency 6, four misses at a time or one | 936 | 2,811 |
| 100 loads from different lines, latency 40, four misses or one | 1,240 | 4,903 |
| 20 misses of 40 clocks among hits and ALU work, four misses or one | 614 | 1,047 |
| 200 stores, each read back at once, with or without forwarding | 1,003 | 1,818 |

Latencies match the specification: ALU 1, multiply 4 (one per clock), load 3. The divide micro-op takes 17, 21 or 37
clocks, which leaves two clocks for the other micro-ops of a DIV to reach Intel's 19, 23 and 39.

## Deliberate errors

All of these were caught in the end: 21 in the engine and predictor, 25 in the memory order buffer, 20 in the integer units,
32 in the front end and core,
25 in the new decoder and front end.
Errors that escaped at first led to stronger tests or to the removal of logic that did nothing.

In the front end they also led to a flaw in the design. The return stack repaired only its position after a misprediction,
so a call on the wrong path destroyed a return address. It also had four entries where the P6 has 16 (FOG 3).
Both are corrected and tested.

## Known limits

- No formal proofs yet.
- `p6_front` still has the longest path measured, 63 gates in one clock: decoder, branch correction and queue. The other units have not
  been measured. The real P6 spreads decoding over more than one pipeline stage; that would raise the cost of a misprediction.
- Code that was changed in the data cache is not seen by the instruction cache. This comes with the L2 cache and the bus (step 7).
- Unicorn 2.1.4 computes wrong SF and PF for a locked NEG and rejects F6 /1; the bench runs the first without its prefix,
  and the second is not tested.
- Stores and loads in the same cache bank share it, and loads go first (P8): 200 pairs take 364 clocks
  instead of 221 in different banks.
- Everything after step 5 of the [plan](../plans/implementation_plan.md), and the x87 part of step 3, is still to do.
