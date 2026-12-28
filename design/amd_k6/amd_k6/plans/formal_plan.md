# AMD-K6 formal plan

Run by `scripts/run_formal.sh` with Yosys `sat`. Each proof has a cover that must
be reachable, so that it cannot pass because its assumptions exclude everything.

| Unit | Properties | Kind |
| --- | --- | --- |
| `k6_operand` | For every needed byte, a ready operand is the value of the youngest older operation that writes that byte, or of the register file if there is none; it is not ready without that value, and does not wait if one source has all bytes | Any contents of the scheduler |
| `k6_sched` | Listed below | Induction, without a limit in clocks |

Scheduler, properties written at the end of `src/k6_sched.sv`:

1. **Issue.** The issued load, store and operation for unit X are the oldest waiting
   ones of their kind; unit Y gets a younger one that it can run. Each stage of
   each unit holds one operation, the second stage of unit X for MMX multiplications too, which unit Y never gets. Loads stay in order, and so do stores.
2. **Renaming.** A result does not change after it is there. The register file gets
   it only when everything older is finished without a fault or wrong branch, so
   no older operation can still read the register or write it later. Until then
   the entry keeps its byte marks, and `k6_operand` finds it. Together these mean
   that an operation reads what it would read in program order.
3. **Retirement.** Groups leave in the order in which they came, and none is lost.
   A group leaves finished, or with everything behind it discarded.
4. **Branches.** None passes row 4 undecided, except behind a fault or another
   wrong branch. After a wrong one nothing enters before the abort.

| Unit | Properties of step 3 |
| --- | --- |
| `k6_storeq` | A discard empties the queue. Any other store that enters keeps its contents and its place and leaves in order. Each byte given to a load is from the youngest older store that has it, whatever is in the queue |
| `k6_tlb` | A hit gives the last translation filled for that page, and nothing after a flush or INVLPG. No page has two entries |
| `k6_dcache`, `k6_icache` | Whatever the memory control does: a sector is in one way at most; a line is there only if it was filled after its sector came in; a data line has the state written last |
| `k6_sched` | Stores commit in order, and only when everything older is finished without a fault. Reads that may go to the bus have nothing unfinished before them. Once a store is noted to have hit younger code, that code is discarded when the instruction ends (one in the ROM goes on to its last group); that every hit is noted is not proven, only simulated |

| Unit | Properties of step 4 (`formal/k6_biu_props.sv`) |
| --- | --- |
| `k6_biu` | For any core, any caches, any board and any clock ratio from 2 up. A second state machine, written from DS figure 44 and moved only by pins, is always in the same state: ADS# comes only where the figure allows it, and at once where nothing forbids it. The requests start in order with their address and control on the pins, or behind the write-back that an inquiry needs, which follows HITM# by two clocks; after BOFF# they start again. Each ends once, after the right number of transfers, with KEN# and WB/WT# from the first BRDY# or NA#. Write data is right and is driven only in write cycles. No bus is driven under HLDA, BOFF# or, for the address, AHOLD. LOCK# spans exactly the locked sequence. Inquiries count when DS 5.19 says so; HIT# and HITM# follow one edge later. A store may change the cache only when no single write is left and EWBE# was low |

Parity (AP, DP, PCHK#, APCHK#) is not in this proof; the bus monitor checks it in every clock of every simulation.

The properties are proven by one-step induction, those of the TLBs and caches with fewer sets: eight in the caches
and the code TLB, two sets and two large pages in the data TLB. The sets do not
influence each other; that the full size behaves the same is assumed, not proven.
Yosys leaves an `anyconst` of SystemVerilog without a value here. Constants are therefore
registers that take an input during reset.

Not proven: that the scheduler never stops (simulation found three such
deadlocks, see the report), and the units' results, which are compared in simulation.

| Unit | Properties of step 8 |
| --- | --- |
| `k6_btc` | A hit gives what was filled last for that branch, with its target, and nothing after a clear or a store to its code. Proven with four entries |
| `k6_storeq` | A drop leaves exactly the older complete stores, and no part of one if that is asked for |
| `k6_sched` | A wrong branch in any row takes what is younger with it. New invariants: one branch in a row; a flag reader is of unit X and in no stage of unit Y; row 3 is held only for a reader that waits in row 4 or 5 |

Step 9 has no proofs. The boundary scan, the self-test and the clock control are checked in simulation only. The proofs of the caches and TLBs
assume that the test port is idle.
