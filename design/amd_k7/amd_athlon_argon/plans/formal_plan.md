# AMD Athlon Model 1: formal plan

Tools: Yosys with `read_slang` and its SAT solver, as for the K6. Each proof has a cover that must be reachable.

**State:** alignment, ICU, future file, integer scheduler, LS2, D-cache, TLBs, write buffers, check bits, order of loads, the bus unit, events between instructions, breakpoints, the machine-check log and the hold of a locked instruction are proved (`scripts/run_formal.sh`, [report](../report/final_report.md)).
The rest has not run yet.

| Module | Property | Method |
| --- | --- | --- |
| Alignment (`k7_scan`, `k7_align1`) | Each instruction leaves once, in order, with its own bytes | Induction; SCAN proves the contract that ALIGN1 assumes |
| ICU | Lines retire in order; nothing younger than a fault, a wrong branch or a store that changes code in flight changes architectural state | Induction, three lines |
| Future file | After recovery it equals the architectural file; each reader gets the youngest older value | Induction, three lines and registers |
| Integer scheduler | An operation issues once, with all operands; an oldest ready operation is not starved | Induction |
| FP rename (`k7_fstat`) | No physical register has two owners and none is lost, whatever retires | Induction, 25 registers, any one of them |
| FP scheduler (`k7_fsched`) | No operation is picked before its registers exist, twice, or after its removal; no two results meet on a bus; no MacroOp is in two places | Induction, three lines |
| LS2 | A load gets the bytes of the youngest older stores, or waits | One step from any state, one arbitrary byte: stronger than the bounded proof planned first |
| D-cache | At most one way hits; no write to a line in state S, O or I; changed data leave only towards memory | Induction, 16 sets |
| TLBs | At most one hit; a flush removes everything it should | Induction, 4 entries and 2 sets; LRU alone |
| Write combining | Each byte leaves once, with its last value; closing events of OPT table 9 | Bounded |
| Check bits of the L2 | One wrong bit of 72 is corrected, two are found | SAT over all pairs, for zeros; the code is linear, and simulation tries all pairs with random data |
| LS2, order of loads | A line leaves, a load of it is done and an older load is not: something at least as old is done again | One step from any state, any two entries |
| Bus unit (`k7_biu`) | Requests never exceed the credits; each ID is free before reuse; one victim buffer is always left for a probe; no read of a line that is in a victim buffer; writes leave in order | Induction. Receiver, transmitter, connection and probe unit are replaced by anything the protocol allows |
| Probes (`k7_bprb`) | Each is answered once, in order, with what it found | Induction, an arbitrary one of the first eight probes |
| Packets (`k7_btx`) | Four transfers, clocks with the data, an answer in one packet only | Induction |
| Check bits of the bus | One wrong bit of 72 is corrected, two are found | SAT over all pairs |
| Events (`k7_event`) | None inside an instruction, behind MOV SS or in Stop Grant; INTR only with IF; SMI# and INIT# not in SMM, NMI not before IRET; no request is lost; a return to Halt is over with the next event | Induction |
| Breakpoints (`k7_debug`) | An access meets a breakpoint exactly if they have a byte in common | Induction, any byte |
| Machine check (`k7_msr`) | The first uncorrected error stays in the log until software clears it; no exception is lost | Induction |
| LOCK (`k7_miss`) | While a locked instruction holds its lines, none comes or leaves | Induction |
| Connection | Only the transitions of DS-G figure 7 | Induction |

Sequencer and microcode have no proof of their own. That a line of microcode retires as a whole or not at all is part of the proof of the ICU; what the words do
is compared with Unicorn. Multipliers and dividers are too wide for these tools. They are covered by simulation against exact arithmetic and the host; DIV holds
AMD's own proof of the algorithm. `scripts/gen_recip.py` proves with integers that the first estimates are as good as that proof needs, for every interval.
