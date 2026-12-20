# Intel 8086 / 8088 — distinct external-bus profiles

Two canonical chip issues, each with its own public timeline card. This folder groups their implementations because they share an architecture, but a shared execution unit does not make the chips pin-compatible.

| Chip | Canonical issue | Implementation / sourced history |
| --- | --- | --- |
| Intel 8086 (1978) | [#22](https://github.com/hevangel/ai_engineer/issues/22) | [intel_8086](intel_8086/README.md) |
| Intel 8088 (1979) | [#271](https://github.com/hevangel/ai_engineer/issues/271) | [intel_8088](intel_8088/README.md): the shared 8086 execution unit behind a native four-byte byte-fetch BIU |

The two issues were one family tracker (#22 with sub-issues #270 and #271) until the 2026-11-03 split. The IBM PC 5150 and XT 5160 are gated by the 8088 issue; the IBM PS/2 Model 30 by the 8086 issue.

Historical dates, source qualifications and verification limits remain in member READMEs and the [design index](../README.md). Different RTL models of one chip share its issue. Shared Apple II package models are linked from their member profiles; no RTL is duplicated. Generic/unknown parts remain explicit inventory gaps.

## Back-to-back bus cycles (issue 320)

Both native BIUs start the next bus cycle directly from T4 when an eligible request exists, giving four-clock T1 spacing for continuous no-wait CODE fetch (previously five). The theoretical bus-limited prefetch rate rises 0.4 to 0.5 bytes per clock (8086) and 0.2 to 0.25 (8088); no overall CPU speedup is claimed. The shared EU, queue-resume timing, instruction cycle counts and electrical behavior remain outside this scope. Mutation controls, randomized BIU sweep and benchmark are part of each chip's `scripts/run_all.sh`. UVM (xezim) was not run in the sandbox. Only the PS/2 Model 30 system instantiates a native BIU (`intel_8086_chip`).

## EU request handshake (issue 322)

The shared EU now publishes the next distinct bus request on a lookahead channel (`bus_next_*`, accepted once through `eu_next_accept_o`) so the BIU can start it directly from T4. Only requests the EU can fully determine before T4 are offered: the second half of an odd-address word, every independent intra-instruction pair (see the 8086 spec) and, on the 8088 only, the second interrupt acknowledge. Those pairs go from 7 to 4 clocks between T1s; all other EU-to-EU pairs (for example MOVS read then write, stack pushes) are unchanged and still pass through IDLE or a CODE fill. No whole-program speedup is claimed. The level request, 8088 word split, LOCK, arbitration, HALT, READY/Tw and flush behavior are preserved. Details: each chip's `spec/spec.md`; numbers: `intel_8086/report/biu_benchmark.md` (native section). Formal, mutation (new `chain_*` mutants) and the BIU sweep cover the handshake; UVM (xezim) was not run.

PR 324 review follow-up: the lookahead now covers every independent intra-instruction EU-to-EU pair (not only odd words and INTA), the 8086 keeps two idle clocks between its INTA cycles, and a joint EU + BIU bounded formal harness plus a stronger BIU sweep check request/response association. Dependent pairs (RMW writeback, MOVS read then write, PUSH/POP m, CMPS/SCAS repeat) and cross-instruction pairs are unchanged. See each chip's verification plan.
