// Microcode of the vector path (specification 8.5 to 8.9). Syntax: ucode/uasm.py.
//
// Rule: nothing that a program can see changes before the last operation that can fault. A line retires as a whole, so
// changes may stand in the same line as that operation. T0 to T7 are temporary.

// An operand of two parts, such as a far pointer: the address of the second part does not wrap at 64K. It is a violation of the limit.

// ---- Decimal ----
entry AAA r
        aaa.w/ozc AX, AX ; end
entry AAS r
        aas.w/ozc AX, AX ; end
entry DAA r
        daa.b/ozc AX, AX ; end
entry DAS r
        das.b/ozc AX, AX ; end
entry AAM r
        movzx.d T0, AX
        div.b T1, T0, #IMB, _ | mulr T2
        mov.b AH, T1 | or.b/ozc T3, T2, T2 | mov.b AX, T2 ; end
entry AAD r
        movzx.d T0, AH | movzx.d T1, AX
        imul.d _, T0, #IMB, _ | mulr T0
        add.b/ozc T2, T1, T0 | mov.w AX, T2 ; end

// ---- Multiplication, division ----
entry MUL r
        mul.o AX, AX, RM, DX | mulr?1/ozc DX ; end
entry MUL m
        load.o T0, [OP]
        mul.o AX, AX, T0, DX | mulr?1/ozc DX ; end
entry IMUL r
        imul.o AX, AX, RM, DX | mulr?1/ozc DX ; end
entry IMUL m
        load.o T0, [OP]
        imul.o AX, AX, T0, DX | mulr?1/ozc DX ; end
entry IMUL2 r
        imul.v _, REG, RM, REG | mulr/ozc REG ; end
entry IMUL2 m
        load.v T0, [OP]
        imul.v _, REG, T0, REG | mulr/ozc REG ; end
entry IMUL3 r
        imul.v _, RM, #IMM, REG | mulr/ozc REG ; end
entry IMUL3 m
        load.v T0, [OP]
        imul.v _, T0, #IMM, REG | mulr/ozc REG ; end
entry DIV r
        div.o T0, AX, RM, DX | mulr T1 ; if byte DIVB
DIVV:   mov.v AX, T0 | mov.v DX, T1 ; end
DIVB:   mov.b AX, T0 | mov.b AH, T1 ; end
entry DIV m
        load.o T2, [OP]
        div.o T0, AX, T2, DX | mulr T1 ; if byte DIVB
        ; goto DIVV
entry IDIV r
        idiv.o T0, AX, RM, DX | mulr T1 ; if byte DIVB
        ; goto DIVV
entry IDIV m
        load.o T2, [OP]
        idiv.o T0, AX, T2, DX | mulr T1 ; if byte DIVB
        ; goto DIVV

// ---- Bits and shifts ----
entry BSF r
        bsf.v/z REG, REG, RM ; end
entry BSF m
        bsf.v/z REG, REG, [OP] ; end
entry BSR r
        bsr.v/z REG, REG, RM ; end
entry BSR m
        bsr.v/z REG, REG, [OP] ; end
entry BT m
        lea T1, [OP] | bto.v T0, REG
        bt.v/c [DSO:T1+T0*o]a, REG ; end
entry BTS r
        bts.v/c RM, RM, REG ; end
entry BTS m
        lea T1, [OP] | bto.v T0, REG
        load.v T2, [DSO:T1+T0*o]a
        bts.v/c T3, T2, REG | store.v [DSO:T1+T0*o]a, T3 ; end
entry BTR r
        btr.v/c RM, RM, REG ; end
entry BTR m
        lea T1, [OP] | bto.v T0, REG
        load.v T2, [DSO:T1+T0*o]a
        btr.v/c T3, T2, REG | store.v [DSO:T1+T0*o]a, T3 ; end
entry BTC r
        btc.v/c RM, RM, REG ; end
entry BTC m
        lea T1, [OP] | bto.v T0, REG
        load.v T2, [DSO:T1+T0*o]a
        btc.v/c T3, T2, REG | store.v [DSO:T1+T0*o]a, T3 ; end
entry BTSI r
        bts.v/c RM, RM, #IMM ; end
entry BTSI m
        load.v T2, [OP]
        bts.v/c T3, T2, #IMM | store.v [OP], T3 ; end
entry BTRI r
        btr.v/c RM, RM, #IMM ; end
entry BTRI m
        load.v T2, [OP]
        btr.v/c T3, T2, #IMM | store.v [OP], T3 ; end
entry BTCI r
        btc.v/c RM, RM, #IMM ; end
entry BTCI m
        load.v T2, [OP]
        btc.v/c T3, T2, #IMM | store.v [OP], T3 ; end
// The count is CL or a constant: the sequencer looks at the opcode
entry SHLD r
        shld.v/ozc RM, RM, REG, CX, #IMM ; end
entry SHLD m
        load.v T0, [OP]
        shld.v/ozc T1, T0, REG, CX, #IMM | store.v [OP], T1 ; end
entry SHRD r
        shrd.v/ozc RM, RM, REG, CX, #IMM ; end
entry SHRD m
        load.v T0, [OP]
        shrd.v/ozc T1, T0, REG, CX, #IMM | store.v [OP], T1 ; end
entry RCL m
        load.o T0, [OP]
        rcl.o/oc T1, T0, CX, #IMM | store.o [OP], T1 ; end
entry RCR m
        load.o T0, [OP]
        rcr.o/oc T1, T0, CX, #IMM | store.o [OP], T1 ; end

// ---- Exchange. ASSUMPTION A72: the comparisons always write ----
entry XCHG r
        mov.o T0, RM | mov.o RM, REG | mov.o REG, T0 ; end
entry XCHG m
        load.o T0, [OP]
        store.o [OP], REG | mov.o REG, T0 ; end
entry XCHGA r
        mov.v T0, OPR | mov.v OPR, AX | mov.v AX, T0 ; end
entry XADD r
        mov.o T0, RM | add.o/ozc T1, RM, REG | mov.o REG, T0
        mov.o RM, T1 ; end
entry XADD m
        load.o T0, [OP]
        add.o/ozc T1, T0, REG | store.o [OP], T1 | mov.o REG, T0 ; end
entry CMPXCHG r
        mov.o T0, RM | cmp.o/ozc AX, RM | cmov.o?4 RM, RM, REG
        cmov.o?5 AX, AX, T0 ; end
entry CMPXCHG m
        load.o T0, [OP] | xor.o T2, T0, AX
        sel.o T1, T0, REG, T2 | cmp.o/ozc AX, T0 | store.o [OP], T1
        cmov.o?5 AX, AX, T0 ; end
entry CMPXCHG8B m
        lea T6, [OP] | load.d T0, [OP] | load.d T1, [DSO:T6+4]d
        xor.d T2, T0, AX
        xor.d T3, T1, DX | or.d T2, T2, T3 | sel.d T4, T0, BX, T2
        sel.d T5, T1, CX, T2
        store.d [OP], T4 | store.d [DSO:T6+4]d, T5 | setz.d/z T2
        cmov.d?5 AX, AX, T0 | cmov.d?5 DX, DX, T1 ; end

// ---- Flags ----
entry LAHF r
        rdf.b AH, #2 ; end
entry SAHF r
        wrf.b/zc AH ; end
entry CLD r
        and.d EF, EF, #K | mov.d DF, #1 ; end k=0xfffffbff
entry STD r
        or.d EF, EF, #K | mov.d DF, #-1 ; end k=0x400
entry CLI r
        and.d EF, EF, #K ; end k=0xfffffdff
entry STI r
        or.d EF, EF, #K ; end k=0x200
entry PUSHF r
        rdf.d T0, EF
        and.d T0, T0, #K | push.v T0 ; end k=0x00fcffff
entry POPF r
        load.v T6, [SS:SP]s
        and.d T7, T6, #K ; if d32 POPF32 k=0x247700
        and.d T5, EF, #K ; goto POPFX k=0xffff88ff
POPF32: and.d T5, EF, #K ; k=0xffda88ff
POPFX:  add.s SP, SP, #PS | wrf.d/ozc T6 | or.d EF, T5, T7
        dfs DF, T6 ; end

// ---- Addresses ----
entry LEA16 m
        lea T0, [OP] | mov.w REG, T0 ; end
entry XLAT r
        movzx.d T0, AX | mov.b AX, [DSO:BX+T0*1]a ; end
entry BOUND m
        lea T2, [OP] | load.v T0, [OP] | load.v T1, [DSO:T2+PS]d
        trps.v?12 REG, T0, #BR | trps.v?15 REG, T1, #BR ; end

// ---- Stack ----
entry POPR r
        load.v T0, [SS:SP]s | add.s SP, SP, #PS | mov.v OPR, T0 ; end
entry POPM r
        load.v T0, [SS:SP]s | add.s SP, SP, #PS | mov.v RM, T0 ; end
// The address is computed with the new stack pointer
entry POPM m
        load.v T0, [SS:SP]s | add.s SP, SP, #PS | store.v [OP], T0 ; end
entry PUSHM r
        push.v RM ; end
entry PUSHM m
        load.v T0, [OP] | push.v T0 ; end
// Both ends first: then the rest cannot fault (ASSUMPTION A67)
entry PUSHA r
        ; if d32 PUSHAD
        store.w [SS:SP-2]s, AX | store.w [SS:SP-16]s, DI | store.w [SS:SP-4]s, CX
        store.w [SS:SP-6]s, DX | store.w [SS:SP-8]s, BX | store.w [SS:SP-10]s, SP
        store.w [SS:SP-12]s, BP | store.w [SS:SP-14]s, SI | add.s SP, SP, #-16 ; end
PUSHAD: store.d [SS:SP-4]s, AX | store.d [SS:SP-32]s, DI | store.d [SS:SP-8]s, CX
        store.d [SS:SP-12]s, DX | store.d [SS:SP-16]s, BX | store.d [SS:SP-20]s, SP
        store.d [SS:SP-24]s, BP | store.d [SS:SP-28]s, SI | add.s SP, SP, #-32 ; end
entry POPA r
        ; if d32 POPAD
        load.w T0, [SS:SP]s | load.w T1, [SS:SP+2]s | load.w T2, [SS:SP+4]s
        load.w T3, [SS:SP+8]s | load.w T4, [SS:SP+10]s | load.w T5, [SS:SP+12]s
        load.w T6, [SS:SP+14]s | add.s SP, SP, #16 | mov.w DI, T0
POPAX:  mov.v SI, T1 | mov.v BP, T2 | mov.v BX, T3
        mov.v DX, T4 | mov.v CX, T5 | mov.v AX, T6 ; end
POPAD:  load.d T0, [SS:SP]s | load.d T1, [SS:SP+4]s | load.d T2, [SS:SP+8]s
        load.d T3, [SS:SP+16]s | load.d T4, [SS:SP+20]s | load.d T5, [SS:SP+24]s
        load.d T6, [SS:SP+28]s | add.s SP, SP, #32 | mov.d DI, T0 ; goto POPAX
entry LEAVE r
        load.v T0, [SS:BP]s | mov.s SP, BP | add.s SP, SP, #PS
        mov.v BP, T0 ; end
// T3 is the stack pointer, T1 the new frame, T0 runs through the old frame
entry ENTER r
        mov.d T7, #LVL | ctr.d T7 ; count ENTER0
        sub.s T3, SP, #PS | store.v [SS:T3]s, BP | mov.d T0, BP
        mov.d T1, T3 | dec.d T7, T7 | ctr.d T7 ; count ENTERX
ENTERL: sub.s T0, T0, #PS | load.v T2, [SS:T0]s | sub.s T3, T3, #PS
        store.v [SS:T3]s, T2 ; loop ENTERL else ENTERX
ENTERX: sub.s T3, T3, #PS | store.v [SS:T3]s, T1
ENTERC: sub.s SP, T3, #IMZ | mov.s BP, T1 ; end
ENTER0: sub.s T3, SP, #PS | store.v [SS:T3]s, BP | mov.d T1, T3 ; goto ENTERC

// ---- Near transfers ----
entry CALLN r
        push.v #NEXT | jmp.v #IMM ; end
entry CALLR r
        mov.v T0, RM | push.v #NEXT | jmpr.v T0 ; end
entry CALLR m
        load.v T0, [OP] | push.v #NEXT | jmpr.v T0 ; end
entry RETN r
        load.v T0, [SS:SP]s | add.s SP, SP, #PS | jmpr.v T0 ; end
entry RETNI r
        load.v T0, [SS:SP]s | add.s T1, SP, #PS
        add.s SP, T1, #IMZ | jmpr.v T0 ; end
entry JCXZ r
        jcx.v?opc CX, #IMM ; end
entry LOOP r
        dec.a CX, CX | jcx.v?opc CX, #IMM ; end
entry LOOPE r
        dec.a CX, CX | jcx.v?opc CX, #IMM ; end
entry LOOPNE r
        dec.a CX, CX | jcx.v?opc CX, #IMM ; end

// ---- Segment registers in real mode ----
entry MOVFSR r
        mov.v RM, SEGR ; end
entry MOVFSR m
        store.w [OP], SEGR ; end
entry MOVTSR r
        and.d T1, RM, #K ; k=0xffff
MOVTS:  shl.d T2, T1, #4 | mov.d SEGR, T1 | wsr T2, #SRR ; after end
entry MOVTSR m
        load.w T1, [OP] ; goto MOVTS
entry PUSHS r
        push.v SEGO ; end
entry POPS r
        load.v T1, [SS:SP]s
        and.d T1, T1, #K | add.s SP, SP, #PS ; k=0xffff
        shl.d T2, T1, #4 | mov.d SEGO, T1 | wsr T2, #SRO ; after end
entry LFP m
        lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d
        shl.d T2, T1, #4
        mov.v REG, T0 | mov.d SEGL, T1 | wsr T2, #SRL ; after end

// ---- Far transfers in real mode: T0 offset, T1 selector. The offset is compared with the limit before anything changes ----
entry JMPF r
        mov.d T0, #IMM | mov.d T1, #IMM2
FARJ:   rsr T3, #9 | shl.d T2, T1, #4
        trps.d?2 T3, T0, #GP | mov.d CS, T1 | wsr T2, #1 ; after
        jmpf.v T0 ; end
entry JMPFM m
        lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; goto FARJ
entry CALLF r
        mov.d T0, #IMM | mov.d T1, #IMM2
FARC:   rsr T3, #9 | shl.d T2, T1, #4
        trps.d?2 T3, T0, #GP | push.v CS | push.v #NEXT
        mov.d CS, T1 | wsr T2, #1 ; after
        jmpf.v T0 ; end
entry CALLFM m
        lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; goto FARC
entry RETF r
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+PS]s | mov.d T4, SP
FARR:   rsr T3, #9 | and.d T1, T1, #K | shl.d T2, T1, #4 ; k=0xffff
        trps.d?2 T3, T0, #GP | add.s T4, T4, #PS
        add.s SP, T4, #PS | mov.d CS, T1 | wsr T2, #1 ; after
        jmpf.v T0 ; end
entry RETFI r
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+PS]s | add.s T4, SP, #IMZ ; goto FARR
entry IRET r
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+PS]s | add.s T5, SP, #PS
        rsr T3, #9 | and.d T1, T1, #K | shl.d T2, T1, #4 ; k=0xffff
        trps.d?2 T3, T0, #GP | load.v T6, [SS:T5+PS]s | add.s T4, T5, #PS
        and.d T7, T6, #K ; if d32 IRET32 k=0x257700
        and.d T5, EF, #K ; goto IRETX k=0xffff88ff
IRET32: and.d T5, EF, #K ; k=0xffda88ff
IRETX:  add.s SP, T4, #PS | wrf.d/ozc T6 | or.d EF, T5, T7 ; drain
        dfs DF, T6 | mov.d CS, T1 | wsr T2, #1 ; after
        jmpf.v T0 ; end

// ---- Interrupts and exceptions in real mode: T5 vector, T6 where to come back to ----
entry INT3 r
        mov.d T5, #3 | mov.d T6, #NEXT ; goto DELIVER
entry INT r
        mov.d T5, #IMB | mov.d T6, #NEXT ; goto DELIVER
entry INT1 r
        mov.d T5, #1 | mov.d T6, #NEXT ; goto DELIVER
entry INTO r
        tstf?0 ; test INTO4
        nop ; end
INTO4:  mov.d T5, #4 | mov.d T6, #NEXT ; goto DELIVER
exception: mov.d T5, #VEC | mov.d T6, #NEXT
DELIVER: rsr T2, #IDTB | shl.d T0, T5, #2 | add.d T4, T0, #3
        rsr T3, #IDTL | rdf.d T7, EF | add.d T2, T2, T0
        trps.d?2 T3, T4, #GP | load.d T1, [FLAT:T2]d
        rsr T3, #9 | shr.d T4, T1, #16 | shl.d T0, T4, #4
        and.d T1, T1, #K | trps.d?2 T3, T1, #GP ; k=0xffff
        store.w [SS:SP-2]s, T7 | store.w [SS:SP-4]s, CS | store.w [SS:SP-6]s, T6
        add.s SP, SP, #-6 | mov.d CS, T4 | wsr T0, #1 ; after
        and.d EF, EF, #K | jmpf.w T1 ; end k=0xfffafcff

// ---- Strings. DF is 1 or -1 ----
entry LODS r
        mov.o AX, [DSO:SI]a | step.a SI, SI, DF, #LOG ; end
entry LODS m
        ctr.a CX ; count NONE
LODSL:  mov.o AX, [DSO:SI]a | step.a SI, SI, DF, #LOG | dec.a CX, CX ; loop LODSL done
NONE:   nop ; end
entry STOS r
        store.o [ES:DI]a, AX | step.a DI, DI, DF, #LOG ; end
entry STOS m
        ctr.a CX ; count NONE
STOSL:  store.o [ES:DI]a, AX | step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop STOSL done
entry SCAS r
        cmp.o/ozc AX, [ES:DI]a | step.a DI, DI, DF, #LOG ; end
entry SCAS m
        ctr.a CX ; count NONE
SCASL:  cmp.o/ozc AX, [ES:DI]a | step.a DI, DI, DF, #LOG | dec.a CX, CX
        jccr.d?rep #NEXT ; loop SCASL done
entry CMPS r                                // ASSUMPTION A77: the source faults first
        load.o T0, [DSO:SI]a | cmp.o/ozc T0, [ES:DI]a | step.a SI, SI, DF, #LOG
        step.a DI, DI, DF, #LOG ; end
entry CMPS m
        ctr.a CX ; count NONE
CMPSL:  load.o T0, [DSO:SI]a | cmp.o/ozc T0, [ES:DI]a | step.a SI, SI, DF, #LOG
        step.a DI, DI, DF, #LOG | dec.a CX, CX | jccr.d?rep #NEXT ; loop CMPSL done
entry MOVS r
        load.o T0, [DSO:SI]a | store.o [ES:DI]a, T0 | step.a SI, SI, DF, #LOG
        step.a DI, DI, DF, #LOG ; end
// Groups of three if DF is 0 and the destination does not begin 1 to 11 bytes behind the source (modulo 64K for 16-bit addresses, which wrap): then no element of a group reads what another
// one has written. After a fault in a group: one at a time
entry MOVS m
        rsr T0, #0 | lea T2, [FLAT:DI]a | ctr.a CX ; count NONE
        rsr T1, #SRM | lea T3, [FLAT:SI]a | inc.d T4, DF ; if !three MOVSL
        add.d T2, T2, T0 | add.d T3, T3, T1 ; if slow MOVSL
        sub.d T2, T2, T3 | dec.d T2, T2 | sel.d T2, T2, #0, T4
        tsts.a?2 T2, #11 | mov.d T5, #2 | mov.d T6, #3 ; test MOVSL
MOVSG:  load.o T0, [DSO:SI]a | load.o T1, [DSO:SI+DF*o]a | load.o T3, [DSO:SI+T5*o]a ; multi
        store.o [ES:DI]a, T0 | store.o [ES:DI+DF*o]a, T1 | store.o [ES:DI+T5*o]a, T3 ; multi
        step.a SI, SI, T6, #LOG | step.a DI, DI, T6, #LOG | sub.a CX, CX, #3 ; loop MOVSN dec=3 done
MOVSN:  ; if three MOVSG
MOVSL:  load.o T0, [DSO:SI]a | store.o [ES:DI]a, T0 | step.a SI, SI, DF, #LOG
        step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop MOVSL done

// ---- Ports. INS reads its destination first (ASSUMPTION A70) ----
entry IN r
        mov.o AX, [IO:_+IMB]d ; end
entry INDX r
        and.d T1, DX, #K | mov.o AX, [IO:T1]d ; end k=0xffff
entry OUT r
        store.o [IO:_+IMB]d, AX ; end
entry OUTDX r
        and.d T1, DX, #K | store.o [IO:T1]d, AX ; end k=0xffff
entry INS r
        and.d T1, DX, #K | load.o T2, [ES:DI]a ; k=0xffff
        load.o T0, [IO:T1]d
        store.o [ES:DI]a, T0 | step.a DI, DI, DF, #LOG ; end
entry INS m
        and.d T1, DX, #K | ctr.a CX ; count NONE k=0xffff
INSL:   load.o T2, [ES:DI]a
        load.o T0, [IO:T1]d
        store.o [ES:DI]a, T0 | step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop INSL done
entry OUTS r
        and.d T1, DX, #K | load.o T0, [DSO:SI]a ; k=0xffff
        store.o [IO:T1]d, T0 | step.a SI, SI, DF, #LOG ; end
entry OUTS m
        and.d T1, DX, #K | ctr.a CX ; count NONE k=0xffff
OUTSL:  load.o T0, [DSO:SI]a
        store.o [IO:T1]d, T0 | step.a SI, SI, DF, #LOG | dec.a CX, CX ; loop OUTSL done

// ---- Special registers. Serializing instructions wait until all stores have left (`drain`). What the decoders depend on needs a new fetch behind it ----
entry MOVFCR r
        rsr RM, #CRN ; end
entry MOVTCR r
        wsr RM, #CRN ; drain after
        resume.d #NEXT ; end
entry MOVFDR r
        rsr RM, #DRN ; end
entry MOVTDR r
        wsr RM, #DRN ; drain after end
entry CLTS r
        rsr T0, #CR0
        and.d T0, T0, #-9 | wsr T0, #CR0 ; drain after
        resume.d #NEXT ; end
entry SMSW r
        rsr T0, #CR0
        mov.v RM, T0 ; end
entry SMSW m
        rsr T0, #CR0
        store.w [OP], T0 ; end
entry LMSW r
        mov.d T1, RM
LMSW1:  rsr T0, #CR0 | and.d T1, T1, #15
        and.d T2, T0, #-15 | or.d T2, T2, T1 | wsr T2, #CR0 ; drain after
        resume.d #NEXT ; end
entry LMSW m
        load.w T1, [OP] ; goto LMSW1
entry SGDT m
        rsr T0, #GDTL
        rsr T1, #GDTB | lea T2, [OP]
        store.w [OP], T0 | store.d [DSO:T2+2]d, T1 ; end
entry SIDT m
        rsr T0, #IDTL
        rsr T1, #IDTB | lea T2, [OP]
        store.w [OP], T0 | store.d [DSO:T2+2]d, T1 ; end
entry LGDT m
        lea T2, [OP] | load.w T0, [OP] | load.d T1, [DSO:T2+2]d ; if d32 LGDT1
        and.d T1, T1, #K ; k=0xffffff
LGDT1:  wsr T0, #GDTL
        wsr T1, #GDTB ; drain after end
entry LIDT m
        lea T2, [OP] | load.w T0, [OP] | load.d T1, [DSO:T2+2]d ; if d32 LIDT1
        and.d T1, T1, #K ; k=0xffffff
LIDT1:  wsr T0, #IDTL
        wsr T1, #IDTB ; drain after end
entry INVLPG m
        rsr T1, #SRM | lea T0, [OP]
        add.d T0, T0, T1 | wsr T0, #INVLPG ; drain after
        resume.d #NEXT ; end
