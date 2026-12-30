# Interface between the 43201 and 43202, and their pins

Sources: [DS] = data sheet 171873-001 (February 1981, Release 1.0), [ARM] = 171860-004 (Release 3.2), [ICA] = 172487-001 (December 1982). A numbers refer to the [43201 ledger](spec.md#7-assumption-and-discrepancy-ledger), B numbers to the [43202 ledger](../../intel_43202/spec/spec.md#7-assumption-and-discrepancy-ledger).

**Intel's microinstruction coding is not documented.** Sections 2 to 5 are this project's own design. A chip built from them cannot work with an original partner chip. `intel_43201_sequencer` and `intel_43202_execute` implement it up to stage 7 of the [plan](../plans/implementation_plan.md): operands, data operators, branches, context-level faults, trace events, the object operators up to CALL and RETURN, and those of stage 8, object creation included.

## 1. Pins, and what of the data sheet still holds (A5)

| Item in [DS] | Release 3.x evidence | Decision |
| --- | --- | --- |
| ACD15:0, PRQ, ICS, BOUT: request, stretch, cancel | The 43204 data sheet and [ICA] describe the same processor bus | Kept; rules in the [43204 specification](../../intel_43204/spec/spec.md), section 11 |
| Access lengths 1, 2, 4, 6, 8 and 10 bytes; 16 and 32 "not implemented" | The 43204 accepts up to 16 | The processor uses only 1, 2, 4, 8 and 10 |
| Access modifiers: instruction, stack, context control, other | None found | Kept as printed. Memory ignores them |
| Interconnect address 0 = processor ID, address 2 = message register | [ICA] p.B-20 and the 43204 | Kept |
| Message bits: 0 local, 1 global, 2 reconfiguration | [ICA] confirms the reconfiguration message; [ARM] p.6-6 the other two | Kept |
| PCLK/: one clock low advances the system timer, longer clears it | [ARM] uses the system timer but does not name the pin | Kept |
| INIT/, CLR/, FATAL/, MASTER, HERR/, CLKA, CLKB | [ARM] pp.6-7, 6-8 describe initialization, fatal state, and master and checker | Kept |
| ALARM/ | [ARM] p.6-7: the pin enters alarm mode | Pin kept, effect from [ARM] |
| RDROM/ shows the microprogram ROM on uI15:0 | None | Kept, with this project's ROM |
| How a processor learns of its own checker's error (diagnostic mode, [ARM] p.6-8) | HERR/ is documented as an output only | **Open**, A7 |

Electrical values and set-up times are taken from [DS] only. Stage 11 builds the pads.

## 2. Exchange

- **uI15:0**, 43201 to 43202: one 16-bit word per clock. A microinstruction has one word, or a first word and an extension word. `FORM` has up to 7 extension words.
- **IS6:0**, 43202 to 43201, every clock:

| Bits | Name | Meaning |
| --- | --- | --- |
| 6 | READY | All earlier microinstructions are finished; COND and the class are valid |
| 5 | COND | Result of the last test. After `END`, and when a context starts: a trace event comes before the next instruction |
| 4:0 | Class | 0 none, 1 fault (code in `FAULT_CODE`), 2 bus error, 3 cannot continue: FATAL/, 4 no more instruction bytes (answer to `FETCH`), 5 the service period has ended, 16 to 31 new instruction stream: bits 3:0 are the bits 3:0 of the new IP |

- A new microinstruction may start only in the clock after one in which READY was high and the 43201 sent no word. READY is late by one clock, so in the clock of a word it still belongs to the microinstruction before. The words of one microinstruction follow without a gap. In every other clock the 43201 sends NOP.
- A class is valid only together with READY. Class 3 also answers a microinstruction whose stage is not built yet.
- After an `END` that replaced the IP, and when a context starts, the class is 16 to 31. The 43201 then empties its instruction buffer and begins at that bit. The 43202 keeps the address of the next fetch itself, so `FETCH` needs no operand.
- An instruction is announced with `LEN`, then `BREF` if it has a branch reference, then one `FORM` per operand. Then comes the routine from the ROM.
- `BC` and `FAULT` wait for READY.
- After a fault the 43202 performs no more accesses for this instruction. The 43201 sends the operator's ID with `LIT16` to W4 and starts the routine `FAULT`. Until its `END` the 43202 keeps the fault information of the first fault; another fault gives class 3.
- If COND is set after `END` or a start, the 43201 waits for the next instruction as usual, then starts a trace routine in its place: `TRACE_RET` or `TRACE_RET_FAULT` before these two operators, else `TRACE`. `ENDNT` ends an instruction after which no trace event may come.
- The 43202 counts the pulses of PCLK/: one low clock advances the system timer and the time used of the service period, which `WRS` to `PRCS_CLOCK` starts. When it is used up at an `END` and no trace event is due, the class is 5, and the 43201 starts the routine `TIMEOUT` instead of the next instruction. `WAIT 0` lasts until the timer advances; the processor idles in it.
- The conditions IPC and ALARM are known in the 43201: ALARM/ is its pin, and it sees messages on ICS.

`LEN` has a bit for operators that can replace the IP. For all others an instruction that ends beyond the last address faults at once (43202 ledger B36). A second bit says that the result goes to memory, for the fault data area.

[`microinstructions.tsv`](microinstructions.tsv) lists all 64 microinstructions with their bits.

## 3. FORM: address of an operand

The decoder sends one `FORM` per operand, with all lengths already expanded to 16 bits:

| Extension word | Content |
| --- | --- |
| 1, bits 1:0 | Data reference mode, coded as in the instruction |
| 1, bits 3:2 | Access selection mode, coded as in the instruction |
| 1, bits 5:4 and 7:6 | Base and index indirect reference: 0 none, 1 stack, 2 intrasegment, 3 general |
| 1, bits 10:8 | Operand length: 0 = 1 byte, 1 = 2, 2 = 4, 3 = 8, 4 = 10. It also sets the index scale |
| 1, bit 11 | Fetch the operand at once into its place, see below. 0 for a destination, and for a source that the routine reads itself |
| 1, bits 13:12 | 0 read, 1 write, 2 read and write |
| 1, bit 14 | Operand is on the operand stack. If operand 2 lies on top of operand 1, its `FORM` is sent first. No further word follows |
| 1, bit 15 | Same access selector and displacement as the operand given in bits 1:0, which was formed before. Length and kind of access are its own. No further word follows |
| Access selection | Direct: selector. General: selector, displacement. Stack: nothing |
| Direct value | Displacement, index or base. Missing for a dynamic array element |
| Base, then index | Intrasegment: displacement. General: selector, displacement. Stack: nothing |

If two operands share a data reference, only the first `FORM` describes it. The second one uses bit 15. Otherwise stack parts would be popped twice (A9).

The longest case is a dynamic array element with three general indirect parts: 1 + 2 + 2 + 2 = 7 words. Stack parts are popped in the order base, index, access selector, whatever the word order. With bit 11 set, the 43202 fetches the operand before it reports READY: operand 1 to W0, W1 and A, operand 2 to W2, W3 and B. Operand 2 of an order-2 operator is a destination, so its routine reads it with `GET` or `GETL` if it needs the old value.

## 4. Registers of the 43202 that a microprogram uses

| Register | Width | Use |
| --- | --- | --- |
| W0 to W15 | 32 | Working registers. W0 to W3 hold the source operands at entry; the others are undefined |
| A, B, R | 80 | Data operands and result. An `LD` or `ST` of 8 or 10 bytes uses them |
| S0 to S15 | - | Translated objects: base, lengths, rights, level, type. S0 context, S1 to S3 entered environments, S4 process, S5 processor, S6 instruction object, S7 object table directory, S8 to S15 free |
| SLOT | - | Place of the AD that `SEL` found last |
| Special registers | up to 32 | SP, IP, DAI, status, process ID, clocks, fault information, and the pointers and status word of the fault data area. Numbers in `gdp_uasm.py`. `NEW_SP`, `NEW_DAI` and `NEW_IP` start another context, `QUIET` says that no trace event comes before this instruction |

A new DAI written with `WRS` counts from the `END` on; `RDS` gives the old one until then. A, B and R are 0 at the start of each instruction. After a fault A and B hold the operands that were read, and R the exceptional result, or operand 1 for an integer operator.

`GETL` and `PUTU` are the two halves of a read-modify-write of an operand; `GETL` also copies the value to R, and `PUTUR` writes R as the second half. `PUSH` pushes a register. `RESI` is `RES` for an interconnect object. `PHYS` points a register at 8 bytes of physical memory, to write a new segment, and `PHYSI` at 8 bytes of the interconnect space, for the message register. `GET` of an 8-byte operand fills two registers. `WRS` to `MEM_SEL` sets the access selector that a fault of `LD` and `ST` names, until the `END`.

`GETR` and `PUTR` move operand n to and from R. `TOPR` copies the top of the operand stack without a pop, for the SAVE operators. `DATA` runs the integer or the floating-point unit; its codes are in [`data_operations.tsv`](data_operations.tsv). It names the type of A, and the type of B if that differs, as in `DATA ADD SR TR`. The type chooses the unit. After a floating-point overflow, underflow or inexact fault R holds the exceptional result.

The parts of an object in `LD` and `ST` are DP (data part, offset in bytes), AP (access part, offset in ADs), SLOT and ICT (interconnect).

Checks are done by the 43202: valid AD, valid descriptor, type, rights and length. A failed check gives the fault code itself. The microprogram checks only what is special to an operator.

## 5. ROM and its source

The ROM has 4,096 words of 16 bits, as many as [DS] gives for the original. Source files are in [`microcode/`](../microcode):

```
        .entry NULL_AD 10-68        ; operator, page in [ARM], attributes
        GET   W0 1
        LIT   W8 0
        SEL   W9 W0 1
        CALL  store_ad
        END
```

`label:` marks an address and `;` a comment. Operands are in the order of the table's `fields` column. A fault is written by its name in `gdp_r32_faults.tsv`. [`gdp_uasm.py`](../scripts/gdp_uasm.py) assembles the source and refuses unknown names, values out of range and more than 4,096 words.

Attributes of an entry change how the decoder's microinstructions are formed: `read`, `write` or `modify` for the last operand, if it is not a plain destination, and `flow` for operators that can replace the IP. `late` is a destination whose routine changes the stack pointer before it stores the result. `.routine` names one that no operator starts: `FAULT` and the three trace routines.

[`gen_microcode.py`](../scripts/gen_microcode.py) builds `intel_43201_rom.sv` from `data.uc`, `float.uc`, `branch.uc`, `object.uc`, `context.uc`, `storage.uc`, `create.uc`, `process.uc`, `port.uc` and `fault.uc`: 3,635 of 4,096 words, for 245 operators with 224 opcodes of 256 possible ones. It follows every path from every entry and refuses a path that leaves the program, has no end, or nests more than 4 calls. `run_tables.sh` checks that the file in `src/` is current.

## 6. Is this interface enough?

Stage 0 tried nine object operators before any RTL existed, in a small simulator. All of them are in the ROM now, and the trial source and its simulator are gone. [`check_microcode.py`](../scripts/check_microcode.py) checks the table against the whole ROM: codes do not overlap, and assembler and decoder agree on every word. What the microprogram does is checked by the program test.

`TLTS`, `POP` and `EVT` are in the table, but no routine uses them yet, so the 43202 does not implement them and answers with class 3.

The object operators needed five more microinstructions in stage 7: `ODR` makes an object descriptor itself readable and writable, `MOVS` and `CLR` change object registers when a context changes, `LVLB` and `DLEN` give level and length. Stage 8 added `RESI`, `PUTUR` and `PHYS`. Loading a register with a physical address, for the first directory, is missing until stage 10.

Everything else is shown by the programs that run on `intel_gdp_core` ([report](../report/final_report.md)). Codes may still be added in the stages that build them.
