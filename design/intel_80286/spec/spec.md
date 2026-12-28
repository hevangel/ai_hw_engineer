# Intel 80286 processor specification

**Status:** recovered baseline; implementation incomplete.

## Architectural target

Implement the Intel 80286 as specified by the
[80286 and 80287 Programmer's Reference Manual, order 210498-005](https://bitsavers.trailing-edge.com/components/intel/80286/210498-005_80286_and_80287_Programmers_Reference_Manual_1987.pdf).
The target is the documented 16-bit processor architecture with a 24-bit
physical address space, real-address mode and protected virtual-address mode.
Protected mode includes the descriptor, privilege, event, and task-state
mechanisms defined by that 286 manual. Do not substitute later 80386-or-newer
semantics where the 286 has different behavior.

For protected string memory-fault register state, target the corrected
post-C2 behavior in Intel's 15 October 1984 restartability memo, including
the handler-repair rules in its LOADALL memo. INS, MOVS, STOS, OUTS and CMPS
have integrated directed cases. Intel order 210498-005 defines CMPS flags from
the source element at DS:SI minus the destination element at ES:DI. See the
source links and exact rules in the
[integration contract](protected_mode_integration.md#native-ins-fault-state-and-handler-repair).
Earlier stepping errata are not implemented as a selectable profile. Native
I/O side-effect timing remains assumption A20 and requires independent closure.

Intel documents the 80286 as introduced in 1982 and identifies the IBM PC/AT
as a major adoption of the processor in its
[history overview](https://timeline.intel.com/1982/the-286-changes-personal-computing).
Historical context does not narrow the architectural completion target.

## Required behavior

- Reset enters the documented real-address state and preserves compatibility
  with documented 8086/8088 software behavior.
- Instruction execution, system instructions, flags, addressing, memory, and
  I/O match the 80286 manual, including defined exceptions and undefined or
  mode-restricted encodings.
- Protected-mode state changes, descriptor access, segment-cache commits,
  privilege checks, exceptions, interrupts, IRET, and task-state operations
  follow 286-specific rules and are committed at documented architectural
  boundaries.
- External bus requests remain stable while held by wait states. Reset,
  faults, and restart preserve precise CPU-visible state and account for
  accepted external side effects.
- Tests assert the exact resulting PC and next instruction, as well as the
  observable register, flag, memory, and I/O effects.

## Current supported slice and open scope

The integrated protected-mode slice includes ring-0 GDT execution, selected
ring-3 selector and CALL/event/IRET transitions, bounded GDT/LDT CALL gates,
and the documented IOPL/IF rules for port instructions and flag restoration.
These features have focused evidence, not full architectural coverage. Task
switching, nested-fault escalation, broader privilege/fault combinations, and
the complete 80286 instruction set remain open. The
[integration contract](protected_mode_integration.md),
[IOPL contract](iopl_control.md) and
[completion ledger](../plans/completion_requirements.md) define the current
scope and remaining work. No item is complete solely because an unsupported
path stops visibly.

Protected `IN`/`OUT`/`INS`/`OUTS` IOPL checks and POPF/IRET IOPL/IF
restoration are specified in the [IOPL contract](iopl_control.md); directed
evidence is recorded in the
[IOPL report](../report/2026-10-27-iopl-controls.md).
Protected HLT's CPL-0 restriction is specified in the
[HLT privilege contract](hlt_privilege.md), with the directed result in the
[HLT privilege report](../report/2026-10-27-hlt-privilege.md).
Protected LGDT, LIDT, LMSW and CLTS are also checked as CPL-0-only operations;
the [system-register contract](system_register_execution.md#protected-system-instruction-privilege-checks)
records the bounded #GP(0) behavior and its evidence.

The source-backed CPU-pin contract for the 80286 local bus is in
[native_bus_interface.md](native_bus_interface.md). It defines the architectural
pin boundary and required protocol evidence; the current byte-transaction core
does not yet implement that native interface.

Unspecified details require an `ASSUMPTION:` entry in this spec and in the
affected RTL, plus independent evidence before sign-off. Record any such
assumption next to the relevant clause; do not silently infer 386 behavior.

ASSUMPTION A26: the standalone processor-extension channel samples PEREQ low
between requests before accepting another. The datasheet specifies withdrawal,
but this particular sampling rule needs validation against a real 80287 or an
independent pin trace. See [the channel contract](processor_extension_channel.md).

ASSUMPTION A27: the 82C284 RES synchronizer in `intel_80286_82c284_reset`
powers up holding "RES asserted", so RESET is high from power-up until RES has
been sampled high for the configured one- or two-CLK delay. The 82284 data
sheet (210453-004, printed page 4-141) and Intel 210760-002 (pages 3-41/3-42)
require RES to be held low until VCC and CLK are stable and RESET to be high
for at least 16 CLK, but give no RESET state before the first CLK edge.
`RES_SYNC_DELAY_CLKS` other than 1 or 2 is rejected at elaboration.

### Error-code EXT bit and NMI reset behavior

Protected-mode error codes set bit 0 (EXT) when the fault is detected while an
event external to the program is being delivered: INTR, NMI, single step,
#NM (7), extension segment overrun (9) and #MF (16). That includes faults in
the IDT gate, the handler CS/SS and, for a task gate, the incoming task.
Software `INT n`, `INTO`, `INT3` and other exceptions leave EXT clear. Sources:
Intel 210498-005 section 9.4 (printed page 9-5), Appendix B (pages B-8 and
B-50) and Table 9-5. `intel_80286_segment_check` and `intel_80286_code_check`
return EXT-free codes; the core ORs EXT in once, when it records the fault in
its event packet, and the handler-invocation faults below add it from the
event being delivered.

### Faults while invoking a protected-mode handler

A protection check that fails while the core invokes the handler for an event
(IDT entry, gate, handler CS, inner stack from the TSS, frame room, or the
task-gate TSS) raises an exception instead of stopping. Intel 210498-005
section 9.6.2 (page 9-10): if the event being delivered is #DE, #TS, #NP, #SS
or #GP the second fault becomes #DF with a null error code; a fault while
delivering #DF enters shutdown; for every other event (vectors 1-7, 9, 16,
INTR, NMI, `INT n`) the new fault is delivered with the error code from
Appendix B pages B-49/B-50, plus EXT when the event was external. A fault on
a software interrupt points at the `INT` instruction; other events keep their
saved return address. Task-gate TSS checks follow Table 8-1 order (not
present #NP, busy #GP, limit below 43 #TS), with any other non-available-TSS
type #GP per page B-50.

ASSUMPTION A28: when an inner-privilege event needs the SS:SP pair for the new
CPL from the current TSS and the TSS limit does not cover it, the core raises
#TS(TR selector). The 286 text gives no rule for this case; validate against
independent 286 evidence before sign-off.

### Stack wraparound and real-mode shutdown

The 1985 iAPX 286 Programmer's Reference Manual (Appendix A "Shutdown",
Table 5-2, Appendix B POP/PUSH/PUSHA/INT/IRET/RET) defines these cases,
which the core implements instead of development stops:

- Real mode, a word at offset FFFF (POP/POPA/POPF/LEAVE/IRET/RETF reads,
  ENTER level reads, PUSHA with SP=7..15, an instruction running past FFFF):
  segment overrun exception 13, no error code, restartable.
- Real mode, a CALL, INT or PUSH that wraps the stack with odd SP (PUSH/CALL
  with SP=1, far CALL with SP=1/3, PUSHA or any event frame with SP=1/3/5):
  shutdown.
- Real mode, exception 8, or exception 13 (a fault, not `INT 0Dh`), whose
  vector lies outside the IDT limit: shutdown. Other vectors raise 8.
- Protected mode, any stack word or frame past offset FFFF exceeds every SS
  limit: #SS(0).
- A real-mode NMI leaves shutdown when its IVT frame commits. A real-mode
  delivery that fails during recovery (odd SP below 6, vector 2 or 8 outside
  the limit) needs RESET.

Even-SP stack wraps are legal (SP=0 pushes to FFFE). A real-mode IRET with
SP=FFFC/FFFE or RETF with SP=FFFE reads its aligned frame word by word,
wrapping from offset FFFE to 0000.

ASSUMPTION A29: Intel lists no real-mode ENTER exception, but physical
Harris-286 C8 captures with odd SP=000Fh raise exception 13 when a push would
wrap, with SP unchanged and the frame at the original SP. ENTER therefore
raises 13 on a wrapping push and shuts down only when that frame itself would
wrap (SP<6, by analogy with PUSHA on B-84; no capture covers it). The manual's
NMI exit condition "IDT limit at least 000FH and SP greater than 0005H" is
treated as a consequence of these rules, so an NMI with even SP below 6 is
delivered. Validate both against independent 286 evidence before sign-off.

ASSUMPTION A40: in real mode a 4-byte memory operand (LES, LDS, BOUND, far
CALL/JMP through memory) is checked one word at a time. Offset FFFDh (second
word at FFFFh) raises 13, and offset FFFEh reads its second word from offset
0000h of the same segment. Physical Harris-286 62, C4, C5, FF.3 and FF.5
captures show both. Protected mode keeps Intel's whole-operand limit check.

ASSUMPTION A39: IDIV divides the operand magnitudes one quotient bit per step
with an operand-width partial remainder, dropping the bit shifted out, and
has no high-half overflow pre-check; only the final signed quotient range
check raises exception 0. This model reproduces all 5,000 F6.7 and 4,967 F7.7
physical Harris-286 records (`scripts/analyze_idiv_captures.py`),
including four byte divisions whose true quotient is below -128 yet return
80h without a fault. Intel documents only the range check.

ASSUMPTION A37: a real-mode POP r/m whose memory destination raises
exception 13 keeps its SP increment; the frame is pushed below the new SP and
the saved IP still names the POP. Physical Harris-286 8F captures (SI=FFFFh
destinations) show this. Protected-mode POP r/m faults are not captured and
stay restartable with SP unchanged.

ASSUMPTION A38: AAM with a zero immediate raises exception 0 after clearing
OF, SF, AF and CF and setting ZF and PF from AL shifted right by one, as all
eleven zero-divisor records in the physical Harris-286 D4 captures show.
Intel leaves these flags undefined.

ASSUMPTION A36: string behavior that Intel does not state is taken from the
pinned physical Harris-286 string captures (A4-A7, AA-AF; 50,000 records,
`scripts/prepare_string_hardware.py`). F2h before MOVS, STOS or LODS acts as
REP, and REP LODS repeats. A repeat prefix before a non-string opcode is
covered by A43. At a word access to offset FFFFh, #13 leaves the
pointers and CX advanced for the accesses reached; the table is in
[the failure note](../../failure_notes/2026-11-04-intel80286-string-fault-state-and-rep-forms.md).
Protected-mode MOVS, CMPS and STOS limit faults keep the restartability memo
values, which differ from these captures for CMPS. The port I/O captures
(E4-E7, EC-EF, 6C-6F; every IN reads FFh) add the same rule for INS/OUTS
at a word-FFFFh operand. INS advances DI and reduces REP CX by 2. OUTS
advances SI and reduces REP CX by 1; the memo says 2 for OUTS.

ASSUMPTION A35: the same Intel note lists the only exclusions from "any
undefined opcode causes exception 6". F1h is a prefix with no function that
counts toward the ten-byte limit. 0F 04h and 0F 05h raise exception 13 with
error code 0 in protected mode at CPL>0. Every other undefined opcode,
including 65h-67h and 0F 07h-FFh, raises exception 6. The exception note
swaps the two encodings (it names LOADALL 0F04h, then says 0F05h "stops
normal execution"). The same document's LOADALL section (pp. 1-4,
[PCjs copy](https://www.pcjs.org/documents/manuals/intel/80286/loadall/))
encodes LOADALL as 0F 05h. So 0F 05h executes LOADALL in real mode and at
CPL 0, and 0F 04h in real mode or at CPL 0 remains a stop (`fault_code_o=1`).
No physical captures exist for these opcodes in the pinned SingleStepTests
revision.

LOADALL reads the 102-byte image at physical 000800h-000865h in ascending
order and loads every register from Intel's field table. That includes the
ES/CS/SS/DS, LDT and TSS descriptor caches and the GDTR and IDTR. Each
cache's access-byte present bit becomes its valid bit, and MSW.PE stays set
once set. ASSUMPTION A43: a REP, REPE or REPNE prefix before a non-string opcode is
ignored: the instruction executes once and CX is unchanged. Intel App. B says
REP "cannot be applied to anything other than string operations" and does not
define the result. The 8086 ignores such prefixes, and later x86 processors do
too for compatibility. The pinned physical 286 captures contain no such
record, so this is unconfirmed on the 286. The 8086's sign inversion of
REP-prefixed multiply and divide is microcode-specific and is not modeled.

ASSUMPTION A42: protected-mode ENTER raises restartable #SS(0) when the
allocated SP (frame SP minus the first operand) falls outside the SS limit.
For expand-up SS that means above the limit, including a 16-bit wrap; for
expand-down SS it means at or below the limit. This reads App. B's "if SP were
to go outside of the stack limit within any part of the instruction
execution" as covering the final allocation as well as the pushes. No
protected-mode capture confirms it.

ASSUMPTION A41 (revised for issue #284, finding 14): CPL is a register of
its own, not the CS selector RPL. Reset sets it to 0; real-mode CS loads and
LMSW leave it unchanged, so setting PE keeps level 0 until the first
protected CS load (210498-005 section 10.4.2, page 10-7); every protected CS
load, gate or interrupt entry and task switch writes the new CS RPL; LOADALL
writes the CS cache DPL, as Intel defines CPL after LOADALL. The core also
uses the trusted-CS fetch rule, so an execute-only, execute/read
or writable-data CS cache can all fetch. The TSS and LDT cache access bytes
supply only their valid bits.

ASSUMPTION A34: undocumented opcodes follow Intel's "Undocumented iAPX 286
Test Instruction" note (pp. 13-14, [PCjs copy](https://www.pcjs.org/documents/manuals/intel/80286/exceptions/)):
shift `/6` is SHL, 82h is 80h, and D6h sets AL to FFh if CF=1 else 00h without
changing flags. All non-revoked physical Harris register captures agree:
1,248-1,249 per C0/C1/D0-D3 `/6` file, 1,255-1,256 per 82h `/n` file and 1,000
D6h records (`scripts/analyze_alias_captures.py`). Memory forms are not yet
replayed against captures.

ASSUMPTION A32: processor-extension operand requests (PEREQ) are served at
instruction boundaries, during HLT and while WAIT/ESC wait on BUSY. A
protected-mode memory ESC checks only its first operand word before the
command phase. ASSUMPTION A33: interrupt 9 saves the boundary at which the
overrun is detected. See the
[processor-extension channel spec](processor_extension_channel.md).

The 2026-11-09 review fixed five protected-mode rules; see the
[review report](../report/2026-11-09-review-fixes.md).

- A far CALL to a code segment that passes the type and privilege checks but
  is not present raises #NP(selector), as the far JMP does (App. B CALL).
- The LOCK prefix raises #GP(0) when CPL is greater than IOPL (App. B LOCK).
- An outer-level RETF whose 8+immediate frame bytes run past offset FFFF
  raises #SS(0), as the outer-level IRET does (App. B RET).
- Unused and reserved descriptor fields are ignored: byte 4 of interrupt,
  trap and task gates, bits 7-5 of a call gate's word-count byte, a task
  gate's offset word, and the last word of every gate and TSS descriptor.
  Intel requires zero there only for 80386 compatibility. This retires the
  provisional task-gate rule formerly recorded as A26 in the
  privilege-transition spec.
- ASSUMPTION A44: a frame pushed from SP=0000 lies at the top of the stack
  segment (offsets FFFx-FFFF), like any push, and fits when the SS limit
  covers it. This applies to same-level interrupt delivery, same-level far
  CALL, the inner-level stack taken from the TSS for an interrupt or call
  gate, and the error-code push after a task switch. A frame that would only
  partly wrap (0<SP<frame size) still raises #SS(0); Intel's "stack must have
  room" text does not define that case and no physical capture covers it.
  Since 2026-11-12 protected-mode PUSHA follows the same rule for its
  16-byte frame (even 0<SP<16 is #SS(0); SP=0000 uses FFF0-FFFF) and checks
  the whole frame against the SS limit before its first write, so a limit
  fault leaves memory unchanged. Before this, PUSHA wrapped word by word and
  wrote the words that fit before faulting (PCE-286 oracle
  `stack_frames.pusha.sp000[2468].*`). PCE-286 agrees with this rule; 86Box
  wraps PUSHA word by word. Real-mode PUSHA is unchanged (B-84, per-word wrap
  for even SP).

The 2026-11-12 PCE-286 oracle loop (see
[the loop](../plans/pce_oracle_loop.md) and its
[report](../report/2026-11-12-pce-oracle-loop.md)) changed these rules.

- A fault taken in an incoming task enters its same-level handler with the
  incoming SP minus the frame size (section 8.3). The handler SP previously
  came from the outgoing task.
- A far CALL or JMP through a task gate whose target is not an available TSS
  raises #GP(TSS selector), as the IDT task-gate path already did; only a
  short available TSS is #TS (Table 8-1).
- Protected-mode PUSHA checks its whole 16-byte frame before the first write.
- ASSUMPTION A45: LAR accepts system descriptor types 1-5 (TSS, LDT, call
  gate, task gate) and rejects interrupt and trap gates. Intel 210498-005
  gives LAR's conditions as the selector index within the table limit and
  descriptor DPL >= CPL and >= selector RPL (Appendix B LAR, page B-60;
  section 11.3, page 11-3) and names no type exclusion, so the type filter
  rests on PCE-286 and 86Box, which agree.
- ASSUMPTION A46: WAIT raises exception 7 only when MSW.MP and MSW.TS are
  both set. Intel 210498-005 supports this: Table 10-2 (page 10-5) lists WAIT
  as causing exception 7 only for the MP=1 encodings with TS=1, section 10.2
  (page 10-5) says "If MP=1 and TS=1, escape and wait instructions will
  cause exception 7", and the CLTS page (B-31) says WAIT and ESC are trapped
  "if the MP flag of MSW is set and the task switched flag is set". PCE-286
  agrees.
- ASSUMPTION A47: In protected mode, a near JMP, Jcc, LOOP/LOOPZ/LOOPNZ/JCXZ,
  CALL or RET whose target IP is beyond the CS limit raises #GP(0) at the
  transfer instruction (saved IP = the instruction), with no register change:
  LOOP does not decrement CX, RET does not advance SP. Intel 210498-005
  Appendix B lists #GP(0) for an out-of-limit target under JMP (p. B-58),
  CALL (p. B-25) and RET; it does not state the saved IP or partial effects.
  A near CALL checks the return-address push room first (#SS(0)), matching
  the far-CALL stack-before-IP order, then raises #GP(0) without writing the
  stack. The check is applied only in protected mode; real-mode transfers wrap
  within the 64 KiB segment as before (PCE-286 also checks a real-mode CS
  limit, which differs from FFFFh only after LOADALL). PCE-286
  (`e86_check_near_target`, `ea.c` lines 457-464; `opcodes.c` Jcc, LOOP,
  CALL/JMP rel and r/m, RET) applies the same check before any state change. The
  `near_limit` PCE oracle family (23 scenarios, issue #284 finding 10)
  matches on this source; 9 of its scenarios mismatch the earlier source.
- ASSUMPTION A48: the MOV SS/POP SS and STI interrupt shadows cover the whole
  next instruction, including a WAIT that is still polling BUSY, as they
  already cover every element of a REP string. Intel 210498-005 Appendix B
  (MOV, page B-73) says a move into SS inhibits all interrupts "until after
  the execution of the next instruction", and the 1983 iAPX 286/10 handbook
  says WAIT may be interrupted while BUSY is active; neither says which rule
  wins for a WAIT right after the move. The STI page (B-106) states no delay
  at all; the STI shadow rests on the pinned 86Box 286 flag handler (see
  protected_execution.md). The shadow is applied to the whole next
  instruction, so `STI; WAIT` takes a held INTR, and `MOV SS,AX; WAIT` a
  new NMI, only after WAIT completes (issue #284, finding 15).
- An IRET to an outer privilege level opens no interrupt shadow. Intel
  describes the shadow only for MOV SS and POP SS, and the outer-level RETF
  has none; an earlier source held off NMI and INTR for one instruction after
  an outer IRET (issue #284, finding 17).
- An NMI edge in the clock that selects an already pending NMI is a second
  NMI: it stays pending, blocked until the first handler's IRET (issue #284,
  finding 16).
- ASSUMPTION A49: a task JMP or task IRET reads the outgoing TSS access byte
  under LOCK just before it clears Busy, so a change that another bus master made
  during the 14-word save is kept. If the byte is no longer a system descriptor,
  it is written back unchanged. App. B SWITCH_TASKS only says "set the AR byte of
  current TSS descriptor to Available TSS", so the extra IRET read is not sourced.

ASSUMPTION A31: Intel 210498-005 disagrees internally on an invalid
outer-level return SS: Table 7-4 (RET table, page 7-22) lists "SF" for every
SS row, whereas Appendix B lists the same rules for both IRET (page B-52) and
RET (page B-95): #GP(selector) for null, limit, RPL, non-data, read-only, and
DPL checks, and #SS(selector) only for not-present. The core follows Appendix
B for both outer IRET and outer RETF (matching PCE-286 and 86Box); physical
286 evidence remains uncaptured. See
[the privilege-transition spec](protected_privilege_transition.md).

ASSUMPTION A30: ESC D9h-DFh use the D8h command protocol captured on a physical
286 (command word, IP, CS, then operand offset and segment at FCh), with their
own opcode byte. See [the ESC report](../report/2026-11-03-esc-command-phase.md).

NMI is edge-triggered (210760-002 page 3-12) and not recognized during reset
(page 3-67). The event controller samples the NMI level through reset, so a
level already high at reset release is not an edge. An NMI pending before
shutdown still exits shutdown (210498-005 sections 9.6.2 and 11.6). After a
fault during that NMI's processing, shutdown is exited only by RESET, so the
controller then discards any pending NMI.
