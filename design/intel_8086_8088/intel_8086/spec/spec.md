# Intel 8086 specification

## Scope and authority

This chip implements the documented original Intel 8086 architecture and a native digital minimum/maximum-mode interface. Technical authority is Intel's [8086 Family User's Manual, October 1979](https://www.inf.pucrs.br/~calazans/undergrad/orgcomp_EC/mat_microproc/intel-8086_family_Users_Manual.pdf), chapters 2 and 4, and the [Intel 8086 datasheet](https://www.inf.pucrs.br/calazans/undergrad/orgcomp_EC/mat_microproc/intel-8086_datasheet.pdf), especially the pin descriptions, arbitration rules and bus timing diagrams. The initial specification and implementation plan preceded RTL; this specification supersedes the first milestone's subset contract.

The native top is `intel_8086_chip`; `intel_8086` remains its execution unit and an architectural transaction interface. Bidirectional pins have separate input, output and output-enable ports. RTL models complete clock phases, not analog voltages, transistor delays or sub-clock setup/hold timing. EU scheduling, instruction cycle counts, prefetch overlap and arbitration latency need not match every original-silicon clock. The supported bus phase, lane, wait, ownership and architectural contracts below must hold. This is a chip design and verification environment, without a board, operating system or front panel product.

## Architectural state and addresses

Eight 16-bit general registers use encoding order AX, CX, DX, BX, SP, BP, SI, DI. AL/CL/DL/BL and AH/CH/DH/BH alias halves of the first four. Segment order is ES, CS, SS, DS. IP wraps at 16 bits. Physical addresses are `(segment << 4) + offset`, truncated to 20 bits. A word crossing offset FFFFh transfers its high byte at offset 0000h in the same segment, including stack, string and far-pointer operations. Memory and I/O are little endian; port offsets wrap at 16 bits.

FLAGS implements CF[0], PF[2], AF[4], ZF[6], SF[7], TF[8], IF[9], DF[10], OF[11]. Reserved readback bits normalize to F002h. Defined flags follow Intel's instruction descriptions. Undefined flags have no architectural guarantee; comparisons use the external oracle's masks, including the undefined flag bytes pushed by divide errors.

EU reset is synchronous active-low `rst_n`; native reset is synchronous active-high `reset_i`. Reset sets CS=FFFFh, IP=0000h, ES/SS/DS=0, FLAGS=F002h and clears pending control state and the queue. General registers become zero as a deterministic implementation choice. The first fetch after reset is FFFF0h. Reset aborts in-flight transactions. Native inputs must satisfy their clocked interface requirements; `min_mode_i` is a constant mode strap. The physical datasheet's reset width and electrical requirements remain the integrator's responsibility.

## Complete documented instruction families

| Encoding | Behavior |
|---|---|
| 00–05, 08–0D, 10–15, 18–1D, 20–25, 28–2D, 30–35, 38–3D | ADD, OR, ADC, SBB, AND, SUB, XOR, CMP in every documented form |
| 06/07, 0E, 16/17, 1E/1F | PUSH/POP segment registers, including PUSH CS |
| 26/2E/36/3E | Segment overrides; last override wins |
| 27/2F/37/3F | DAA, DAS, AAA, AAS |
| 40–4F, 50–5F | INC/DEC and PUSH/POP word registers; original PUSH SP stores decremented SP |
| 70–7F, 80/81/83 | All conditional branches and immediate arithmetic groups |
| 84–8B, 8C/8E, 8D, 8F /0 | TEST/XCHG/MOV, segment MOV, LEA, POP r/m16 |
| 90–99, 9A, 9B, 9C–9F | NOP/XCHG AX, CBW/CWD, far CALL, WAIT, PUSHF/POPF/SAHF/LAHF |
| A0–AF | Accumulator memory transfers, MOVS/CMPS/STOS/LODS/SCAS, immediate TEST |
| B0–BF, C4/C5, C6/C7 /0 | Immediate MOV, LES/LDS, immediate r/m MOV |
| C2/C3/CA/CB, CC/CD/CE/CF | Near/far RET with optional adjustment; INT3/INT/INTO/IRET |
| D0–D3, D4/D5, D7, D8–DF | Shifts/rotates, AAM/AAD, XLAT and ESC |
| E0–E3, E4–E7/EC–EF, E8–EB | LOOP family/JCXZ, byte/word IN/OUT, near CALL and near/far/short JMP |
| F0, F2/F3, F4/F5, F8–FD | LOCK, REP/REPE/REPNE, HLT/CMC, CLC/STC/CLI/STI/CLD/STD |
| F6/F7, FE/FF | TEST/NOT/NEG/MUL/IMUL/DIV/IDIV, INC/DEC, indirect near/far CALL/JMP, PUSH |

All documented ModR/M addressing forms, signed disp8, disp16, byte aliases and segment defaults are implemented. BP-based addressing defaults to SS; other data addressing defaults to DS. Stack references use SS and string destinations use ES. LEA does not read memory. Far pointers read two segmented words, with offset wrapping.

CL shifts use all eight count bits, without a later-CPU count mask. Count zero preserves flags and operand. Original IDIV quotient range is -127..127 or -32767..32767; divide errors save the next IP, not a later-CPU fault restart IP. AAM/AAD accept a nonstandard immediate base, with zero-base AAM generating type 0. DIV, IDIV and AAM use a 32-step iterative restoring divider on operand magnitudes, with signs applied afterwards, so results, IDIV range checks and divide errors are unchanged. Clock counts still differ from silicon (assumption A2). MUL and IMUL remain single-cycle. ESC emits its opcode/effective-address event and performs the original dummy memory read for memory operands; 8087 arithmetic belongs to the external coprocessor.

The documented instruction set is supplemented by the original 8086 aliases and undocumented instructions verified against physical silicon and die analysis: `60h–6Fh` (`70h–7Fh` Jcc aliases), `82h` (`80h` immediate ALU alias, exercised by original DEBUG.COM), `C0h`/`C1h`/`C8h`/`C9h` (`C2h`/`C3h`/`CAh`/`CBh` return aliases), `D6h` (`SALC`: `AL = CF ? FFh : 00h`, flags unchanged), `F1h` (`LOCK` prefix alias), `F6h`/`F7h /1` (`TEST` aliases), `D0h–D3h /6` (`SETMO`/`SETMOC`), `FFh /7` (`PUSH` alias), `8Ch`/`8Eh` with bit 5 of ModR/M ignored (including `MOV CS` `/1` and `/5`), `8Fh /1–7`, `C6h`/`C7h /1–7`, and `0Fh` (`POP CS`). `POP CS` and `MOV CS` flush/redirect the BIU prefetch queue cleanly to the new `CS:IP` (`redirect_o`) rather than continuing execution out of stale pre-loaded queue bytes from the previous segment, and retain the one-instruction segment-load interrupt/trap shadow. REP-prefixed IDIV quotient negation is independently covered by physical vectors. Only encodings without defined 8086 silicon datapath behavior (`FEh /2–7`, register `mod=3` forms of `8Dh`/`C4h`/`C5h`, and register `mod=3` forms of `FFh /3` and `FFh /5`) remain rejected into sticky `fault_o`. This signal is a diagnostic, not an original 8086 invalid-opcode exception. See the complete [encoding ledger](../report/encoding_coverage.md), including upstream classification disagreements.

## Interrupts and asynchronous control

Internal INT/INTO/divide events complete before external interrupt selection. At an instruction boundary, NMI has priority over enabled INTR, which has priority over a pending single-step trap. NMI is edge-latched, including during stalls and bus ownership loss, and may nest before IRET. INTR is level-sensitive and requires IF. An NMI edge arriving in the clock a pending NMI is accepted stays latched for the next NMI. Once a REP string, WAIT or HLT yields to INTR, the acknowledge is committed even if INTR is withdrawn before the instruction boundary (assumption A9). Two locked INTA cycles fetch the vector from the second cycle; CODE prefetch is suspended across acknowledge and interrupt entry.

Interrupt entry reads the vector before pushing FLAGS, CS and return IP, matching the [original interrupt microcode](https://www.righto.com/2023/02/8086-interrupt.html). This ordering is observable if the stack aliases the vector table. IF/TF clear on entry. IRET restores IP, CS and FLAGS. TF is sampled at instruction start; POPF/IRET that set TF begin single stepping with the following instruction. A higher-priority interrupt can be followed by the pending trap at handler entry.

STI and IRET defer enabled INTR until after the following instruction. MOV/POP of the documented segment registers inhibit interrupts/traps through the following instruction, following Intel 1979 section 2.6. When that following instruction is a REP string, the shadow covers the whole string (assumption A7); WAIT is exempt (assumption A8). REP checks interrupt boundaries after each completed element, retaining partial SI/DI/CX state. Original RPTI backs IP up by two, losing earlier prefixes in a multi-prefix instruction; see the [die-derived string microcode](https://www.righto.com/2023/04/8086-microcode-string-operations.html). WAIT polls active-low TEST and can be interrupted with its own opcode as the return address. HLT retires and waits for NMI, enabled INTR or a pending trap.

LOCK inhibits ownership changes until the instruction completes; the native LOCK output follows decode/completion one clock later. Memory XCHG does not assert implicit LOCK on this original CPU: Intel's 1979 section 2.5 requires the prefix. An unlocked odd-address word also inhibits ownership changes between its two byte transfers, without asserting LOCK.

## EU transaction interface

| Port | Meaning |
|---|---|
| `bus_req_o`, `bus_ready_i` | Transfer completes on their joint rising edge |
| `bus_addr_o[19:0]`, `bus_be_o[1:0]` | Aligned physical address; lanes 01 low, 10 high, 11 whole aligned word |
| `bus_write_o`, `bus_wdata_o`, `bus_rdata_i` | Direction and lane-positioned 16-bit data |
| `bus_fetch_o`, `bus_first_o` | Instruction byte fetch and first-byte/prefix classification |
| `bus_io_o`, `bus_intack_o`, `bus_segment_o` | I/O/interrupt-acknowledge space and segment status |
| `intr_i`, `nmi_i`, `hold_i`, `test_n_i` | Interrupt, ownership and WAIT controls |
| `lock_o`, `hlda_o`, `redirect_o` | Lock, functional ownership acknowledgement and queue flush event |
| `prefetch_suspend_o`, `arbitration_inhibit_o` | Interrupt-entry prefetch suspension and atomic odd-word ownership guard |
| `esc_valid_o`, `esc_opcode_o`, `esc_address_o` | ESC observation for verification/integration |
| `retire_o`, `halted_o`, `fault_o` | Completed instruction pulse, HLT state and diagnostic stop |
| `regs_o`, `segs_o`, `ip_o`, `flags_o` | Architectural observation; lowest register index in least-significant bits |

Requests remain stable under arbitrary ready stalls. Aligned words use one transaction; odd words use two lane transfers. The functional core freezes while HLDA is asserted. The native top instead applies ownership at the BIU, allowing the EU to consume queued instructions while the bus is granted.

## Native BIU and pins

The six-byte queue fills with aligned words when two slots are free; an odd starting IP first fetches one byte. Taken transfers flush the queue and permanently discard an in-flight prefetch response from the abandoned stream, including repeated redirects before that response completes. Ordinary writes do not invalidate queued instructions. QS reports first byte, subsequent byte or flush during the following clock.

Bus phases are IDLE, T1, T2, T3, optional Tw, T4. T1 supplies the multiplexed address and BHE; T2 changes AD direction; READY sampled at T2 determines wait insertion and READY in Tw permits completion. Read data is captured at completion. Write data and data enable are held through T4. Maximum-mode status remains active across an extended wait until completion. S3/S4 encode the segment, S5 follows IF and S6 is zero. S7 has no defined functional meaning and is driven high.


Next-transfer selection runs from IDLE and from T4, so an eligible next cycle starts at T1 directly after T4 (four-clock T1 spacing for continuous no-wait CODE fetch, minimum and maximum mode). The same priority logic serves both points: reset/flush/ownership grant/LOCK rules first, then a distinct EU data, I/O or INTA request, then a background CODE fill, otherwise IDLE. The request presented by the EU at the T4 of its own transfer is the one completing (`eu_ready_o`), so it is never re-accepted; after an EU transfer only a CODE fill may follow directly, and a following EU request is accepted from IDLE (one idle clock). After a CODE cycle, a pending EU data request is accepted directly at T4. The fill decision at T4 uses the post-completion queue count and fetch pointer (simultaneous pop and push included). A flush, HALT, suspension, inhibit, a full queue or a pending ownership request leaves the BIU in IDLE. The abandoned-cycle discard monitor restarts at IDLE and at T4.

Minimum mode produces ALE, M/IO, DT/R, DEN, RD, WR, INTA and HOLD/HLDA. Maximum mode produces S2:S0, QS, LOCK and bidirectional RQ/GT0/1. AD floats throughout INTA; BHE is low during the first INTA T1. Maximum-mode command strobes belong to an external 8288, while the chip exposes status and RD. Explicit output-enable ports represent floating AD, upper address/status, BHE and control pins during ownership loss.

HALT entry produces a single indication once the bus is idle (Intel 1979 8086 datasheet p. B-7; AP-67 p. A-39). Maximum mode drives S2:S0=011 for one clock, after which status returns passive; the 8288 derives one ALE from that passive-to-HALT transition. Minimum mode drives one ALE clock with RD, WR, DEN and INTA inactive. While halted, the indication is reissued once each time the bus is returned after HOLD/HLDA or an RQ/GT grant.

Requests sampled by T2 may receive ownership at T4; later requests are handled at a subsequent idle boundary. RQ/GT0 wins simultaneous requests; a pending RQ/GT1 survives the first grant and release. Grant/release pulses occupy one clock. Two clocks separate release recognition from bus redriving. Ownership requests outrank pending INTR, cannot split INTA, locked instructions or odd words, and are honored before the reset-vector fetch when asserted at reset release. Native tests cover these rules independently of instruction vectors.

## Back-to-back bus cycles: scope, idle reasons and limits (issue 320)

- Target: with no READY waits, an eligible next cycle starts four clocks after the previous T1 (T1 spacing 4, was 5) in minimum and maximum mode. Measured on pins by an independent checker in the native tests (`I8086_EXPECT_T1_SPACING`, default 4) and by the BIU requester sweep (`scripts/run_biu_tb.sh`). With waits the spacing is 4 plus the Tw count.
- Theoretical bus-limited prefetch rate only: aligned fetch 0.4 to 0.5 bytes per clock. This is not overall CPU speed. No 25 percent (or any) whole-program speedup is claimed; the before/after table in `intel_8086/report/biu_benchmark.md` shows BIU-level request profiles, not instruction-accurate runs.
- Legitimate IDLE reasons after T4: no eligible request (queue full, or free bytes below the fetch threshold), HALT, prefetch suspension for interrupts, arbitration inhibit, an ownership grant or pending request taking the bus, a flush or redirect on that edge, reset, and an EU request that follows an EU transfer (see below). Any other IDLE after T4 is a failed formal `legal idle` property.
- EU handshake limits: the shared EU holds `bus_req` until `bus_ready`, so at the T4 that completes an EU transfer it still presents the finished request. The BIU tracks ownership (`eu_ready_o` marks the completing request) and never re-accepts it. The EU cannot present the next distinct operand early, so EU transfer to EU transfer keeps one IDLE clock, and only a CODE fill follows an EU transfer directly. After a CODE cycle a pending EU request is accepted at T4. Address and data equality are never used to identify a request.
- Preserved: sticky abandoned-cycle discard across T4->T1, READY and Tw sampling, LOCK, HOLD and RQ/GT boundaries (no grant between the bytes of a protected word, none on the grant edge), HALT indication, QS coding, status and output enables.
- Remaining timing gaps, unchanged by this issue: shared EU scheduler and instruction cycle counts, queue-resume timing after a full queue (A8), exact original EU/BIU overlap, and electrical behavior. This change removes avoidable BIU bubbles and does not certify cycle-accurate 8086.
- Not run in this sandbox: the UVM bench (xezim unavailable) and the physical-chip temporal differential target; the full 3,007,000-vector 8088 sign-off was not re-run (default corpus only).

## EU request handshake and EU-to-EU back-to-back cycles (issue 322)

- Interface. The existing level request (`bus_req_o`/`eu_req_i`, completed by `bus_ready_i`/`eu_ready_o` at T4) is unchanged. A second, explicit lookahead channel is added between the shared EU and the BIU: EU outputs `bus_next_valid_o` and `bus_next_{write,io,intack,addr,be,segment,wdata}_o`; BIU input `eu_next_*_i`, BIU output `eu_next_accept_o`, EU input `bus_next_accept_i`.
- Edge semantics. `bus_next_valid_o` is high only while a data (non-CODE) transfer is on the interface and the next distinct transfer is already fully determined and independent of the current response. The offer is stable until the current transfer completes. The BIU asserts `eu_next_accept_o` only on the T4 clock of the completing EU transfer (`eu_ready_o`), when it owns the bus, no flush or arbitration event intervenes (same window as a CODE fill; LOCK and inhibit keep the window open), and, on the 8088, not between the bytes of a split word. On that edge the BIU starts T1 with exactly the offered fields and the EU, seeing `bus_next_valid_o && bus_next_accept_i && bus_ready_i`, completes the old transfer and loads the offered one into its transfer registers while staying in its bus state, folding the intermediate `MEM_FIRST_DONE`/`MEM_SECOND_REQUEST` or `IRQ_SECOND` states. An offer that is not accepted is not consumed. The EU then runs its normal path and re-presents the transfer later as an ordinary level request. A request is therefore accepted exactly once: the level request completing at T4 is never re-accepted, and address or data equality is never used to identify a request.
- Offered pairs (the only ones the EU microarchitecture can supply before T4, because every other EU transfer is built at least two EU states after the previous response and often depends on its data): second half of an odd-address word access (memory or I/O, read or write; for the 8086 the high byte then the low byte at the next even address; for the 8088 two byte requests) and the second INTA of an interrupt acknowledge. Aligned or dependent pairs (e.g. read then write in MOVS, PUSH/POP sequences, stack pushes of an interrupt) still go through IDLE or a CODE fill and keep the #320 behavior. No four-clock spacing is promised for them.
- Priority. After an EU transfer a CODE fill can still start first from T4 when no offer is valid, delaying the next EU request by one bus cycle. With a valid offer the EU request wins. The remaining case is unavoidable without an early request, because the BIU cannot know whether the EU will present one, so the CODE-first priority is kept and recorded here.
- Preserved: 8088 aligned-word second byte and odd-word split, LOCK (incl. LOCK# in maximum mode and the acknowledge lock), arbitration (HOLD/HLDA, RQ/GT, inhibit between the halves of an odd word), HALT indication, READY and Tw sampling (a stalled cycle holds all fields), flush and abandoned-cycle discard.
- Verification: directed pin-level tests in `tb/tb_native.cpp` (`I8086_EXPECT_EU_SPACING`, default 4; the old RTL gives 7 clocks and fails); one effect per accepted request for identical consecutive addresses and data and for side-effecting I/O; no-wait and random-wait runs in both modes. Formal (BMC, prove, cover) asserts offer-only-with-completion, exact field hand-over, no replay, and a CODE-then-distinct-EU no-bubble property; the vacuous `$past(eu_ready_o && !eu_fetch_i)` check is replaced by a response-only-at-T4 and no-consecutive-completion assertion. The BIU sweep (`scripts/run_biu_tb.sh`) models offers, accepts and deferred requests and now also varies `lock_i`, `inhibit_i`, `suspend_i` and `halted_i`. Five new mutants (`chain_*`) replay the current request, drop the valid qualifier, ignore the start window, or use stale fields; all are killed (`report/mutation_report.md`).
- Measurement (`report/biu_benchmark.md`, native section). Pin-counted adjacent EU-to-EU bus cycles that start directly: see the report. Odd-address word pairs, odd-port IN/OUT and the INTA pair drop from 7 to 4 clocks between T1s. Other pairs are unchanged. No universal speedup is claimed.

## Assumption ledger

| ID | Choice, source and validation |
|---|---|
| A1 | GPR reset values are unspecified by Intel; deterministic zero values are an implementation choice. Historical software initializes the registers it needs. |
| A2 | EU scheduling and overlap differ from silicon. Architectural vectors run through EU and both native modes; bus protocol has separate directed tests. No original instruction-cycle-count or electrical timing claim is made. |
| A3 | Segment-offset word wrap is required by physical fixture A1:1633 and Intel's [80386 compatibility notes, item 7](https://www.scs.stanford.edu/05au-cs240c/lab/i386/s14_07.htm). UVM/native tests validate wrap directly. |
| A4 | Undefined flags have no promised value; external metadata masks them. Division-error stack masks apply only to the two FLAGS bytes, never the return address or other writes. |
| A5 | `fault_o` is a diagnostic outside the native architecture asserted only for unimplemented ModR/M forms (`FEh /2–7`, `8Dh`/`C4h`/`C5h` `mod=3`, and `FFh /3, /5` `mod=3`); all 256 first-opcode bytes execute and historical software must complete without `fault_o`. |
| A6 | Invalid-BCD DAA/DAS inputs follow physical P80C86 vectors: incoming AF changes the high-adjust threshold to 9Fh. Intel only documents valid packed-BCD use; original NMOS identity for invalid inputs is not asserted. All available DAA/DAS vectors pass. |
| A7 | An STI/IRET or segment-load shadow covers the whole following REP string: no INTR (after STI/IRET) and no NMI, INTR or trap (after MOV/POP to a segment register) is taken between its elements. Intel 1979 p. 2-24 states the shadow lasts "after the following instruction" and, in a footnote, that repeated strings accept interrupts mid-instruction, without saying which wins. This follows the shadow text and the project spec, as review #286 expects (`STI; REP MOVSB` and `MOV SS,AX; REP MOVSB` each complete all elements first). Not yet validated against silicon: single-instruction physical vectors cannot observe it. |
| A8 | WAIT is exempt from the shadows. With TEST high, `STI; WAIT` takes a held INTR and `MOV SS; WAIT` takes an NMI while waiting, returning to the WAIT. Holding the shadow would leave WAIT uninterruptible for as long as TEST stays high. The manual says WAIT can be interrupted while waiting and does not address a preceding STI. This keeps the previous behaviour, which directed tests now pin. Not yet validated against silicon. |
| A9 | When a REP string, WAIT or HLT yields to INTR, that decision is latched and the two INTA cycles follow even if INTR is withdrawn before the instruction boundary. This models the original microcode leaving for its interrupt sequence (righto.com string-microcode analysis, already cited above), and the 8259A's documented behaviour when a request is withdrawn after acknowledgement begins. Without the latch, a withdrawn request left HLT with no interrupt, or restarted the REP from its REP byte with no interrupt, dropping an earlier segment override. Intel 1979 calls INTR level-sensitive and does not require it to be held until INTA. Not yet validated against silicon. |
| A10 | Back-to-back T4->T1 starts for a CODE fill after any cycle, for an EU request after a CODE cycle, and (issue 322) for an EU request the shared EU offers through the lookahead handshake (second half of an odd word, second INTA). Other EU-to-EU pairs keep one IDLE clock because the EU cannot expose the next operand before T4. The original 8086 EU/BIU overlap, queue-resume timing and electrical timing are not reproduced, and no whole-program speedup is claimed. |

Sign-off evidence and practical limits are recorded in the [final report](../report/final_report.md). Passing finite tests and safety properties is not an exhaustive proof of every CPU state or electrical implementation.
## Coprocessor observation outputs

`esc_modrm_o` exports the captured ModR/M byte; `esc_instruction_o` exports
the physical CS:instruction-start address. `waiting_o` identifies WAITING.
The XT uses these alongside the existing ESC operand/opcode and TEST input
to connect the architectural 8087 interface. Native wrappers leave these
observation outputs unused.
