// Microcode of the vector path (specification 8.5 to 8.9). Syntax: ucode/uasm.py.
//
// Rule: nothing that a program can see changes before the last operation that can fault. A line retires as a whole, so
// changes may stand in the same line as that operation. T0 to T12 are temporary. ER holds the selector for an error code; an earlier
// line than the one that faults has to write it.
// The line behind `after` waits until everything is done, but it was made before: sizes and `if` see a new mode one line later.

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
        loadl.v T2, [DSO:T1+T0*o]a
        bts.v/c T3, T2, REG | storel.v [DSO:T1+T0*o]a, T3 ; end
entry BTR r
        btr.v/c RM, RM, REG ; end
entry BTR m
        lea T1, [OP] | bto.v T0, REG
        loadl.v T2, [DSO:T1+T0*o]a
        btr.v/c T3, T2, REG | storel.v [DSO:T1+T0*o]a, T3 ; end
entry BTC r
        btc.v/c RM, RM, REG ; end
entry BTC m
        lea T1, [OP] | bto.v T0, REG
        loadl.v T2, [DSO:T1+T0*o]a
        btc.v/c T3, T2, REG | storel.v [DSO:T1+T0*o]a, T3 ; end
entry BTSI r
        bts.v/c RM, RM, #IMM ; end
entry BTSI m
        loadl.v T2, [OP]
        bts.v/c T3, T2, #IMM | storel.v [OP], T3 ; end
entry BTRI r
        btr.v/c RM, RM, #IMM ; end
entry BTRI m
        loadl.v T2, [OP]
        btr.v/c T3, T2, #IMM | storel.v [OP], T3 ; end
entry BTCI r
        btc.v/c RM, RM, #IMM ; end
entry BTCI m
        loadl.v T2, [OP]
        btc.v/c T3, T2, #IMM | storel.v [OP], T3 ; end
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
        loadl.o T0, [OP]
        storel.o [OP], REG | mov.o REG, T0 ; end
entry XCHGA r
        mov.v T0, OPR | mov.v OPR, AX | mov.v AX, T0 ; end
entry XADD r
        mov.o T0, RM | add.o/ozc T1, RM, REG | mov.o REG, T0
        mov.o RM, T1 ; end
entry XADD m
        loadl.o T0, [OP]
        add.o/ozc T1, T0, REG | storel.o [OP], T1 | mov.o REG, T0 ; end
entry CMPXCHG r
        mov.o T0, RM | cmp.o/ozc AX, RM | cmov.o?4 RM, RM, REG
        cmov.o?5 AX, AX, T0 ; end
entry CMPXCHG m
        loadl.o T0, [OP] | xor.o T2, T0, AX
        sel.o T1, T0, REG, T2 | cmp.o/ozc AX, T0 | storel.o [OP], T1
        cmov.o?5 AX, AX, T0 ; end
entry CMPXCHG8B m
        lea T6, [OP] | loadl.d T0, [OP] | loadl.d T1, [DSO:T6+4]d
        xor.d T2, T0, AX
        xor.d T3, T1, DX | or.d T2, T2, T3 | sel.d T4, T0, BX, T2
        sel.d T5, T1, CX, T2
        store.d [OP], T4 | storel.d [DSO:T6+4]d, T5 | setz.d/z T2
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
        ; if !ifok CLIV
        and.d EF, EF, #K ; end k=0xfffffdff
CLIV:   ; if !vif GP0
        and.d EF, EF, #K ; end k=0xfff7ffff
entry STI r
        ; if !ifok STIV
        or.d EF, EF, #K ; end k=0x200
STIV:   ; if !vif GP0
        tsta.d?5 EF, #K ; test GP0 k=0x100000
        or.d EF, EF, #K ; end k=0x80000
entry PUSHF r
        rdf.d T11, EF ; if v3 PUSHFV
PUSHF1: and.d T0, T11, #K | push.v T0 ; end k=0x00fcffff
PUSHFV: ; if d32 GP0
        ; if !vif GP0
        ; call VIMAGE
        ; goto PUSHF1
// What is changed can change the modes: the next instruction waits
entry POPF r
        ; if v3 POPFV
        load.v T11, [SS:SP]s
        and.d T7, T11, #EFM | and.d T8, EF, #EFM+2 | or.d T7, T7, T8
POPFX:  add.s SP, SP, #PS | wrf.d/ozc T11 | mov.d EF, T7
        dfs DF, T11 ; after
        nop ; end
POPFV:  ; if d32 GP0
        ; if !vif GP0
        load.v T11, [SS:SP]s ; call VFLAGS
        ; goto POPFX
// V86 mode with VME: T11, the flags as the program sees them, with VIF as IF and IOPL 3
VIMAGE: shr.d T7, T11, #10 | and.d T7, T7, #K ; k=0x200
        and.d T11, T11, #K | or.d T11, T11, T7 ; k=0xfffffdff
        or.d T11, T11, #K ; ret k=0x3000
// T11 popped there: T7 the new EF. #GP(0) for TF, or for IF with VIP
VFLAGS: shr.d T3, EF, #11 | or.d T3, T3, #K | and.d T3, T3, T11 ; k=0x100
        tsta.d?5 T3, #K | and.d T7, T11, #EFM ; test GP0 k=0x300
        and.d T8, EF, #EFM+2 | and.d T3, T11, #K ; k=0x200
        and.d T8, T8, #K | shl.d T3, T3, #10 | or.d T7, T7, T8 ; k=0xfff7ffff
        or.d T7, T7, T3 ; ret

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

// ---- Exceptions that a test finds ----
GP0:    nop exc=GP
GPS0:   trps.d?4 T0, T0, #GPS
UD0:    nop exc=UD

// ---- Descriptors (specification 8.10) ----
// Selector T1: the halves T2, T3 of its descriptor, and its address T4. Changes T7
DESC:   and.d ER, T1, #K | tsta.d?5 T1, #4 ; test DESCL k=0xfffc
        rsr T4, #GDTB
        rsr T7, #GDTL ; goto DESC1
DESCL:  rsr T4, #BASE+6
        rsr T7, #LIM+6
DESC1:  or.d T2, T1, #7 | and.d T3, T1, #-8
        trps.d?2 T7, T2, #GPS | add.d T4, T4, T3
        load.d T2, [FLAT:T4]d
        load.d T3, [FLAT:T4+4]d ; ret
// Sets the accessed bit. Changes T7
ACC:    tsta.d?5 T3, #K ; test ACC9 k=0x100
        or.d T3, T3, #K ; k=0x100
        shr.d T7, T3, #8 | store.b [FLAT:T4+5]d, T7
ACC9:   ; ret
HOLD:   wsr T2, #HLO
        wsr T1, #HSEL ; ret
// Selector T1 into the segment register that the instruction names. Behind it nothing may fault. Changes T2, T3, T4, T7
LOADSR: ; if prot LOADP
        wsr T1, #SRX+RSEG ; after ret
LOADP:  ; if ss LOADSS
        tsta.d?4 T1, #K ; test LOADN k=0xfffc
        ; call DESC
        prot.d _, T3, T1, _, #DATA ; call ACC
LOADH:  ; call HOLD
        wsr T3, #SRX+SEG ; after ret
LOADN:  wsr T1, #SRX+UNU ; after ret
LOADSS: tsta.d?4 T1, #K ; test GP0 k=0xfffc
        ; call DESC
        rsr T7, #CPL
        prot.d _, T3, T1, T7, #STACK ; call ACC
        ; goto LOADH
entry MOVFSR r
        rsr T0, #SRX+SEL
        mov.v RM, T0 ; end
entry MOVFSR m
        rsr T0, #SRX+SEL
        store.w [OP], T0 ; end
entry MOVTSR r
        and.d T1, RM, #K ; call LOADSR k=0xffff
        nop ; end
entry MOVTSR m
        load.w T1, [OP] ; call LOADSR
        nop ; end
entry PUSHS r
        rsr T0, #SRX+SEL
        push.v T0 ; end
entry POPS r
        load.v T1, [SS:SP]s | add.s T8, SP, #PS
        and.d T1, T1, #K ; call LOADSR k=0xffff
        mov.d SP, T8 ; end
entry LFP m
        lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; call LOADSR
        mov.v REG, T0 ; end

// ---- Far transfers: T0 offset, T1 selector. The offset is compared with the limit before anything changes ----
entry JMPF r
        mov.d T0, #IMM | mov.d T1, #IMM2
FARJ:   rsr T3, #LIM+1 ; if prot PJMP
        trps.d?2 T3, T0, #GP | wsr T1, #RSEG+1 ; after
        jmpf.v T0 ; end
entry JMPFM m
        lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; goto FARJ
entry CALLF r
        mov.d T0, #IMM | mov.d T1, #IMM2
FARC:   rsr T6, #SEL+1 ; if prot PCALL
        rsr T3, #LIM+1
        trps.d?2 T3, T0, #GP | push.v T6 | push.v #NEXT
        wsr T1, #RSEG+1 ; after
        jmpf.v T0 ; end
entry CALLFM m
        lea T3, [OP] | load.v T0, [OP] | load.w T1, [DSO:T3+PS]d ; goto FARC
// T12: bytes behind the frame
entry RETF r
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+1v]s | mov.d T12, #0
FARR:   rsr T3, #LIM+1 | add.s T6, SP, #2v | add.s T6, T6, T12 ; if prot PRETF
        trps.d?2 T3, T0, #GP | mov.d SP, T6 | wsr T1, #RSEG+1 ; after
        jmpf.v T0 ; end
entry RETFI r
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+1v]s | mov.d T12, #IMZ ; goto FARR
entry IRET r
        ; if prot PIRET
        ; if v3 IRETV
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+1v]s | load.v T11, [SS:SP+2v]s
        and.d T7, T11, #EFM+1 | and.d T8, EF, #EFM+3 | or.d T7, T7, T8
IRETX:  rsr T3, #LIM+1 | add.s T6, SP, #3v
        trps.d?2 T3, T0, #GP | wrf.d/ozc T11 | mov.d EF, T7 ; drain
        mov.d SP, T6 | dfs DF, T11 | wsr T1, #RSEG+1 ; after
        jmpf.v T0 ; end
IRETV:  ; if d32 GP0
        ; if !vif GP0
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+1v]s | load.v T11, [SS:SP+2v]s ; call VFLAGS
        ; goto IRETX

// ---- The same in protected mode ----
PJMP:   tsta.d?4 T1, #K ; test GP0 k=0xfffc
        ; call DESC
        tsta.d?4 T3, #K ; test PJSYS k=0x1000
        prot.d T9, T3, T1, _, #JCODE
PJCOM:  dlim.d T8, T2, T3 | trps.d?2 T8, T0, #GP ; call ACC
// T1, T2, T3: the new code segment, T9: its level, T0: offset
GOCODE: and.d T1, T1, #-4 | wsr T2, #HLO
        or.d T1, T1, T9 | wsr T1, #HSEL
        wsr T3, #SEG+1 ; after
        jmpf.v T0 ; end
PJSYS:  shr.d T7, T3, #8 | and.d T7, T7, #23 | tsts.d?4 T7, #4 ; test JGATE
        tsts.d?4 T7, #1 ; test JTSS
        shr.d T7, T3, #8 | and.d T7, T7, #31 | tsts.d?4 T7, #5 ; test JTASK
        ; goto GPS0
JGATE:  prot.d _, T3, T1, _, #GATE ; call GATE
        ; call DESC
        prot.d T9, T3, T1, _, #JGCODE ; goto PJCOM
// Gate T2, T3: offset T0, selector T1, operand size
GATE:   shr.d T1, T2, #16 | shr.d T7, T3, #11 | tsta.d?4 T7, #1 ; o16 test GATE1
        and.d T0, T3, #K ; o32 k=0xffff0000
        and.d T7, T2, #K | or.d T0, T0, T7 ; goto GATE2 k=0xffff
GATE1:  and.d T0, T2, #K ; k=0xffff
GATE2:  tsta.d?4 T1, #K ; test GP0 k=0xfffc
        ; ret
PCALL:  tsta.d?4 T1, #K ; test GP0 k=0xfffc
        ; call DESC
        tsta.d?4 T3, #K ; test PCSYS k=0x1000
        prot.d T9, T3, T1, _, #JCODE | dlim.d T8, T2, T3
PCSAME: store.v [SS:SP-1v]s, T6 | store.v [SS:SP-2v]s, #NEXT | trps.d?2 T8, T0, #GP ; call ACC
        add.s SP, SP, #-2v ; goto GOCODE
PCSYS:  shr.d T7, T3, #8 | and.d T7, T7, #23 | tsts.d?4 T7, #4 ; test CGATE
        tsts.d?4 T7, #1 ; test CTSS
        shr.d T7, T3, #8 | and.d T7, T7, #31 | tsts.d?4 T7, #5 ; test CTASK
        ; goto GPS0
CGATE:  prot.d _, T3, T1, _, #GATE | and.d T11, T3, #31 ; call GATE
        ; call DESC
        prot.d T9, T3, T1, _, #GCODE | dlim.d T8, T2, T3
        rsr T7, #CPL
        tsts.d?4 T7, T9 ; test PCSAME
        ; call ACC
        mov.d T5, T2 | mov.d T12, T3 | and.d T1, T1, #-4
        or.d T9, T9, T1 ; call INNER
        // Old SS:SP, T11 parameters, CS:EIP. T4: the new stack pointer
        rsr T2, #SEL+2 | neg.d T3, T11 | dlim.d T7, T5, T12
        add.k T8, T10, #-2v | step.k T4, T8, T3, #LOG | add.k T4, T4, #-2v
        store.v [STK:T10-1v]k, T2 | store.v [STK:T10-2v]k, SP | trps.d?2 T7, T0, #GP
        step.d T7, SP, T11, #LOG | ctr.d T11 ; count CGATE9
CGATEL: load.v T2, [SS:T7-1v]s | add.s T7, T7, #MS | store.v [STK:T8-1v]k, T2     // the last one first, as they were pushed
        add.k T8, T8, #MS ; loop CGATEL else CGATE9
CGATE9: store.v [STK:T4+1v]k, T6 | store.v [STK:T4]k, #NEXT
        wsr _, #SSTK ; after
        mov.k SP, T4 | mov.d T1, T9 | mov.d T2, T5
        mov.d T3, T12 ; goto GOCODE
// The stack of level T9 (bits 1 and 0) from the task state segment, as segment 7; T10: its pointer (ASSUMPTION A82).
// Changes T1 to T4, T7, T8
INNER:  rsr T7, #ATTR+7
        rsr T4, #SEL+7 | and.d T8, T9, #3 | tsta.d?5 T7, #8 ; test INNER2
        rsr T2, #LIM+7 | shl.d T8, T8, #2 | add.d T7, T8, #5
        and.d ER, T4, #-4
        trps.d?2 T2, T7, #TS
        rsr T4, #BASE+7
        load.w T10, [FLAT:T4+T8*1+2]d
        load.w T1, [FLAT:T4+T8*1+4]d ; goto INNER3
INNER2: rsr T2, #LIM+7 | shl.d T8, T8, #3 | add.d T7, T8, #11
        and.d ER, T4, #-4
        trps.d?2 T2, T7, #TS
        rsr T4, #BASE+7
        load.d T10, [FLAT:T4+T8*1+4]d
        load.w T1, [FLAT:T4+T8*1+8]d
INNER3: and.d ER, T1, #K | tsta.d?4 T1, #K ; tss test GPS0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, T9, #STACK ; call ACC
        ; call HOLD
        wsr T3, #STK ; after ret
// RETF is an IRET that finds the flags of now. T6: the stack behind the frame
PRETF:  and.d T1, T1, #K | rdf.d T11, EF ; goto RETCOM k=0xffff
PIRET:  tsta.d?5 EF, #K ; test TIRET k=0x4000
        load.v T0, [SS:SP]s | load.v T1, [SS:SP+1v]s | load.v T11, [SS:SP+2v]s ; if !cpl0 PIRET1
        ; if !d32 PIRET1
        tsta.d?5 T11, #K ; test RETVM k=0x20000
PIRET1: and.d T1, T1, #K | add.s T6, SP, #3v | mov.d T12, #0 ; k=0xffff
RETCOM: tsta.d?4 T1, #K ; test GP0 k=0xfffc
        ; call DESC
        prot.d T9, T3, T1, _, #RCODE | dlim.d T8, T2, T3
        rsr T7, #CPL
        tsts.d?5 T7, T9 ; test RETOUT
        trps.d?2 T8, T0, #GP ; call ACC
        and.d T7, T11, #EFM+1 | and.d T8, EF, #EFM+3 | mov.d SP, T6
        or.d EF, T7, T8 | wrf.d/ozc T11 | dfs DF, T11 ; goto GOCODE
RETOUT: ; call ACC
        load.v T10, [SS:T6]s | load.v T6, [SS:T6+1v]s | mov.d T5, T2
        mov.d T9, T1 | and.d T1, T6, #K | mov.d T6, T8 ; k=0xffff
        add.d T10, T10, T12 | mov.d T12, T3 | tsta.d?4 T1, #K ; test GP0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, T9, #STACK | trps.d?2 T6, T0, #GP ; call ACC
        and.d T7, T11, #EFM+1 | and.d T8, EF, #EFM+3 | wrf.d/ozc T11
        or.d EF, T7, T8 | dfs DF, T11 ; call HOLD
        wsr T3, #SEG+2
        wsr T5, #HLO
        wsr T9, #HSEL
        wsr T12, #SEG+1 ; after
        wsr _, #DROP
        mov.s SP, T10 ; after
        jmpf.v T0 ; end
RETVM:  mov.d T2, #K | trps.d?2 T2, T0, #GP ; k=0xffff
        load.d T10, [SS:SP+12]s | load.d T2, [SS:SP+16]s | load.d T3, [SS:SP+20]s
        load.d T4, [SS:SP+24]s | load.d T5, [SS:SP+28]s | load.d T6, [SS:SP+32]s
        and.d T7, T11, #K | wrf.d/ozc T11 | dfs DF, T11 ; k=0x3f7700
        or.d EF, T7, #2 | mov.d SP, T10 ; after
        wsr T3, #RSEG+0
        wsr T1, #RSEG+1
        wsr T2, #RSEG+2
        wsr T4, #RSEG+3
        wsr T5, #RSEG+4
        wsr T6, #RSEG+5 ; after
        jmpf.d T0 ; end

// ---- Interrupts and exceptions: T5 vector, T6 where to come back to, T11 flags to save ----
entry INT3 r
        mov.d T5, #3 ; goto SOFT
entry INT r
        mov.d T5, #IMB ; if vm INTVM
SOFT:   rsr T12, #CPL | mov.d T6, #NEXT | rdf.d T11, EF ; if !pe DELIVER
        and.d T11, T11, #K ; goto PINT k=0xfffeffff
DELIVER: rsr T2, #IDTB | shl.d T0, T5, #2 | add.d T4, T0, #3
        rsr T3, #IDTL | add.d T2, T2, T0
        trps.d?2 T3, T4, #GP | load.d T1, [FLAT:T2]d
        rsr T3, #LIM+1 | shr.d T4, T1, #16 | and.d T1, T1, #K ; k=0xffff
        rsr T7, #SEL+1 | trps.d?2 T3, T1, #GP
        store.w [SS:SP-2]s, T11 | store.w [SS:SP-4]s, T7 | store.w [SS:SP-6]s, T6
        add.s SP, SP, #-6 | wsr T4, #RSEG+1 ; after
        and.d EF, EF, #K | jmpf.w T1 ; end k=0xfffafcff
// The acknowledge cycle gives the vector
interrupt: load.b T5, [IO:_+K]d ; k=0x80000000
        mov.d T9, #0 | mov.d T6, #NEXT | rdf.d T11, EF ; if !pe DELIVER
        mov.d T12, #0 | and.d T11, T11, #K ; goto EXC1 k=0xfffeffff
entry INT1 r                                // ASSUMPTION A84
        mov.d T5, #1 ; goto SOFT
entry INTO r
        tstf?0 ; test INTO4
        nop ; end
INTO4:  mov.d T5, #4 ; goto SOFT
// T9: error code in the upper half. RFM: RF is 1 in the flags that are saved (ASSUMPTION A81), or as it was before an event.
// An event cannot start again: no line from here on has two loads, which could ask for that (specification 9.10)
exception: mov.d T5, #VEC | mov.d T6, #NEXT | rdf.d T11, EF ; if !pe DELIVER
        or.d T9, ER, #ERR | mov.d T12, #0 | and.d T11, T11, #K ; if sel EXC1 k=0xfffeffff
        mov.d T9, #ERR
EXC1:   shl.d T9, T9, #16 | or.d T11, T11, #RFM
// In protected mode. T12: the level that the gate must allow
PINT:   shl.d T4, T5, #3 | or.d ER, T4, #2 | or.d T2, T4, #7
        rsr T3, #IDTL
        trps.d?2 T3, T2, #GPS
        rsr T3, #IDTB | add.d T4, T4, T3
        load.d T2, [FLAT:T4]d
        load.d T3, [FLAT:T4+4]d
        prot.d _, T3, _, T12, #IGATE | shr.d T7, T3, #8
        and.d T7, T7, #31 | tsts.d?4 T7, #5 ; test TINT
        // Bit 31 of T11: IF is cleared
        not.d T7, T3 | shl.d T7, T7, #23 | and.d T7, T7, #K ; k=0x80000000
        or.d T11, T11, T7 ; call GATE
        ; call DESC
        ; if vm PINTV
        prot.d T8, T3, T1, _, #GCODE ; goto PINT1
PINTV:  prot.d T8, T3, T1, _, #VCODE
PINT1:  and.d T9, T9, #K | and.d T1, T1, #-4 | or.d T1, T1, T8 ; k=0xffff0000 call ACC
        rsr T7, #CPL | or.d T9, T9, T1
        mov.d T5, T2 | mov.d T12, T3 | tsts.d?4 T7, T8 ; test PINTS
        // To an inner level. T9: the new CS below the error code, T5, T12: its descriptor
        ; call INNER
        ; if !vm PINT2
        rsr T2, #SEL+5
        rsr T3, #SEL+4 | store.v [STK:T10-1v]k, T2
        rsr T2, #SEL+3 | store.v [STK:T10-2v]k, T3
        rsr T3, #SEL+0 | store.v [STK:T10-3v]k, T2
        store.v [STK:T10-4v]k, T3 | add.k T10, T10, #-4v
PINT2:  rsr T2, #SEL+2 | store.v [STK:T10-1v]k, T2 | store.v [STK:T10-2v]k, SP
        rsr T3, #SEL+1 | and.d T7, T11, #K | store.v [STK:T10-3v]k, T7 ; k=0x7fffffff
        store.v [STK:T10-4v]k, T3 | store.v [STK:T10-5v]k, T6 | add.k T10, T10, #-5v ; if !err PINT3
        shr.d T7, T9, #16 | store.v [STK:T10-1v]k, T7 | add.k T10, T10, #-1v
PINT3:  dlim.d T7, T5, T12 | trps.d?2 T7, T0, #GP | mov.d T2, #0 ; if !vm PINT4
        wsr T2, #UNU+0
        wsr T2, #UNU+3
        wsr T2, #UNU+4
        wsr T2, #UNU+5
PINT4:  shr.d T7, T11, #31 | shl.d T7, T7, #9 | not.d T7, T7
        and.d T7, T7, EF | wsr _, #SSTK ; after
        mov.k SP, T10 | wsr T5, #HLO
PINT5:  and.d EF, T7, #K | wsr T9, #HSEL ; k=0xfffcbeff
        wsr T12, #SEG+1 ; after
        jmpf.v T0 ; end
// What is pushed first is written first, so that CR2 has the highest address of two pages that are not there
PINTS:  rsr T3, #SEL+1 | and.d T7, T11, #K | store.v [SS:SP-1v]s, T7 ; k=0x7fffffff
        store.v [SS:SP-2v]s, T3 | store.v [SS:SP-3v]s, T6 | add.s T10, SP, #-3v ; if !err PINTS1
        shr.d T2, T9, #16 | store.v [SS:SP-4v]s, T2 | add.s T10, SP, #-4v
PINTS1: dlim.d T7, T5, T12 | trps.d?2 T7, T0, #GP
        shr.d T7, T11, #31 | shl.d T7, T7, #9 | not.d T7, T7
        and.d T7, T7, EF | mov.d SP, T10 | wsr T5, #HLO ; goto PINT5
// INT n in V86 mode. With VME a bit of the redirection map decides (ASSUMPTION A93)
INTVM:  rsr T3, #CR4 | tsta.d?5 T3, #1 ; test INTVM1
        ; if v3 GP0
        ; goto SOFT
INTVM1: ; call TSSMAP
        shr.d T2, T5, #3 | add.d T7, T7, T2 | add.d T7, T7, #-32
        trps.d?2 T8, T7, #GP | load.b T2, [FLAT:T4+T7*1]d
        and.d T3, T5, #7 | shr.d T2, T2, T3 | tsta.d?4 T2, #1 ; test INT86
        ; if v3 GP0
        ; goto SOFT
// The 8086 way (ASSUMPTION A94)
INT86:  shl.d T2, T5, #2 | load.d T1, [FLAT:T2]d | rdf.d T11, EF
        mov.d T6, #NEXT | shr.d T4, T1, #16 | mov.d T12, #K ; if !v3 INT86A k=0xfffefcff
        mov.d T12, #K ; call VIMAGE k=0xfff6feff
INT86A: rsr T7, #SEL+1 | and.d T1, T1, #K ; k=0xffff
        store.w [SS:SP-2]s, T11 | store.w [SS:SP-4]s, T7 | store.w [SS:SP-6]s, T6
        add.s SP, SP, #-6 | and.d EF, EF, T12 | wsr T4, #RSEG+1 ; after
        jmpf.w T1 ; end
// The 32-bit task state segment: base T4, limit T8, offset T7 of its permission map. Changes T3
TSSMAP: rsr T3, #ATTR+7
        rsr T8, #LIM+7 | mov.d T7, #103 | tsta.d?4 T3, #8 ; test GP0
        trps.d?2 T8, T7, #GP
        rsr T4, #BASE+7
        load.w T7, [FLAT:T4+102]d ; ret

// ---- Tasks (specification 8.11) ----
// T1 to T4: selector and descriptor of the new one. T12: 0 JMP, 1 CALL or event, 2 IRET. T6, T11: EIP and flags to save
JTSS:   prot.d _, T3, T1, _, #TSS | mov.d T12, #0 | tsta.d?5 T1, #4 ; test GPS0
        ; goto TSW
JTASK:  prot.d _, T3, T1, _, #GATE | mov.d T12, #0 ; call TGATE
        ; goto TSW
CTSS:   prot.d _, T3, T1, _, #TSS | mov.d T12, #1 | tsta.d?5 T1, #4 ; test GPS0
        ; goto TSW
CTASK:  prot.d _, T3, T1, _, #GATE | mov.d T12, #1 ; call TGATE
TSW:    mov.d T6, #NEXT | rdf.d T11, EF | and.d T11, T11, #K ; goto TSWE k=0xfffeffff
TINT:   mov.d T12, #1 ; call TGATE
        ; goto TSWE
TIRET:  rsr T7, #BASE+7
        load.w T1, [FLAT:T7]d | mov.d T12, #2 | mov.d T6, #NEXT
        rdf.d T11, EF | and.d T11, T11, #K | mov.d ER, #0 ; tss k=0xfffebfff
        tsta.d?4 T1, #K ; test GPS0 k=0xfffc
        and.d ER, T1, #K | tsta.d?5 T1, #4 ; test GPS0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, _, #TSSB ; goto TSWE
// ASSUMPTION A89
TGATE:  shr.d T1, T2, #16 | mov.d ER, #0 | tsta.d?4 T1, #K ; test GP0 k=0xfffc
        and.d ER, T1, #K | tsta.d?5 T1, #4 ; test GPS0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, _, #TSSG ; ret
// Sizes. T0: address of the new descriptor, T8, T10: the new and the old segment. ASSUMPTION A90
TSWE:   dlim.d T7, T2, T3 | mov.d T0, T4 | mov.d T5, #43
        dbase.d T8, T2, T3 | tsta.d?4 T3, #K ; test TSW1 k=0x800
        mov.d T5, #103
TSW1:   trps.d?2 T7, T5, #TS
        rsr T4, #SEL+7
        rsr T7, #ATTR+7 | and.d ER, T4, #-4 | mov.d T5, #41
        rsr T10, #LIM+7 | tsta.d?4 T7, #8 ; test TSW2
        mov.d T5, #93
TSW2:   trps.d?2 T10, T5, #TS
        // What will be read and written
        rsr T10, #BASE+7 | loadw.b T5, [FLAT:T10+T5*1]d | tsta.d?4 T7, #8 ; test TSW3
        loadw.b T5, [FLAT:T10+32]d ; goto TSW4
TSW3:   loadw.b T5, [FLAT:T10+14]d
TSW4:   load.b T5, [FLAT:T8]d | tsta.d?4 T3, #K ; test TSW5 k=0x800
        load.b T5, [FLAT:T8+103]d ; goto TSW6
TSW5:   load.b T5, [FLAT:T8+43]d
TSW6:   rsr T4, #GDTB | and.d T5, ER, #-8 | tsts.d?4 T12, #1 ; test TSW7
        add.d T4, T4, T5 | loadw.b T5, [FLAT:T4+5]d | tsts.d?4 T12, #2 ; test TSW8
        loadw.b T5, [FLAT:T0+5]d ; goto TSW8
TSW7:   loadw.w T5, [FLAT:T8]d
        loadw.b T5, [FLAT:T0+5]d
        // Save. No fault from here to `move`; a line has one load at most
TSW8:   tsta.d?4 T7, #8 ; test TSV16
        store.d [FLAT:T10+32]d, T6 | store.d [FLAT:T10+36]d, T11 | store.d [FLAT:T10+40]d, AX
        store.d [FLAT:T10+44]d, CX | store.d [FLAT:T10+48]d, DX | store.d [FLAT:T10+52]d, BX
        store.d [FLAT:T10+56]d, SP | store.d [FLAT:T10+60]d, BP | store.d [FLAT:T10+64]d, SI
        rsr T5, #SEL+0 | store.d [FLAT:T10+68]d, DI | store.w [FLAT:T10+72]d, T5
        rsr T5, #SEL+1 | store.w [FLAT:T10+76]d, T5
        rsr T5, #SEL+2 | store.w [FLAT:T10+80]d, T5
        rsr T5, #SEL+3 | store.w [FLAT:T10+84]d, T5
        rsr T5, #SEL+4 | store.w [FLAT:T10+88]d, T5
        rsr T5, #SEL+5 | store.w [FLAT:T10+92]d, T5 ; goto TBUSY
TSV16:  store.w [FLAT:T10+14]d, T6 | store.w [FLAT:T10+16]d, T11 | store.w [FLAT:T10+18]d, AX
        store.w [FLAT:T10+20]d, CX | store.w [FLAT:T10+22]d, DX | store.w [FLAT:T10+24]d, BX
        store.w [FLAT:T10+26]d, SP | store.w [FLAT:T10+28]d, BP | store.w [FLAT:T10+30]d, SI
        rsr T5, #SEL+0 | store.w [FLAT:T10+32]d, DI | store.w [FLAT:T10+34]d, T5
        rsr T5, #SEL+1 | store.w [FLAT:T10+36]d, T5
        rsr T5, #SEL+2 | store.w [FLAT:T10+38]d, T5
        rsr T5, #SEL+3 | store.w [FLAT:T10+40]d, T5
        // Busy bits and link
TBUSY:  rsr T5, #SEL+7 | tsts.d?4 T12, #1 ; test TLINK
        load.b T5, [FLAT:T4+5]d ; ser
        and.d T5, T5, #-3 | store.b [FLAT:T4+5]d, T5 | tsts.d?4 T12, #2 ; test TNEW
        ; goto TSET
TLINK:  store.w [FLAT:T8]d, T5
TSET:   shr.d T5, T3, #8 | or.d T5, T5, #2 | store.b [FLAT:T0+5]d, T5
        // The new task
TNEW:   or.d T3, T3, #K | shr.d T5, T3, #11 | tsta.d?4 T5, #1 ; test TNEW16 k=0x200
        load.d T5, [FLAT:T8+32]d ; ser goto TMOVE
TNEW16: load.w T5, [FLAT:T8+14]d ; ser
TMOVE:  ctr.d T5 ; drain move
        ; call HOLD
        wsr T3, #SEG+7 | tsta.d?4 T3, #K ; tss test TLD16 k=0x800
        load.b T5, [FLAT:T8+100]d | wsr T5, #TASK
        load.d T10, [FLAT:T8+28]d
        load.d T11, [FLAT:T8+36]d
        load.d AX, [FLAT:T8+40]d
        load.d CX, [FLAT:T8+44]d
        load.d DX, [FLAT:T8+48]d
        load.d BX, [FLAT:T8+52]d
        load.d SP, [FLAT:T8+56]d
        load.d BP, [FLAT:T8+60]d
        load.d SI, [FLAT:T8+64]d
        load.d DI, [FLAT:T8+68]d
        load.w T5, [FLAT:T8+72]d | wsr T5, #UNU+0
        load.w T5, [FLAT:T8+76]d | wsr T5, #UNU+1
        load.w T5, [FLAT:T8+80]d | wsr T5, #UNU+2
        load.w T5, [FLAT:T8+84]d | wsr T5, #UNU+3
        load.w T5, [FLAT:T8+88]d | wsr T5, #UNU+4
        load.w T5, [FLAT:T8+92]d | wsr T5, #UNU+5
        load.w T5, [FLAT:T8+96]d | wsr T5, #UNU+6
        // CR3 (ASSUMPTION A91)
        rsr T5, #CR0 | shr.d T5, T5, #26 | tsta.d?4 T5, #32 ; test TFLAGS
        rsr T7, #CR4 | tsta.d?4 T7, #32 ; test TCR3
        mov.d T5, T10 ; call PDPT
TCR3:   wsr T10, #CR3 ; drain after goto TFLAGS
// ASSUMPTION A87: 16 bits
TLD16:  load.w T11, [FLAT:T8+16]d | mov.d T5, #0 | wsr T5, #TASK
        load.w T5, [FLAT:T8+18]d | or.d AX, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+20]d | or.d CX, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+22]d | or.d DX, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+24]d | or.d BX, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+26]d | or.d SP, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+28]d | or.d BP, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+30]d | or.d SI, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+32]d | or.d DI, T5, #K ; k=0xffff0000
        load.w T5, [FLAT:T8+34]d | wsr T5, #UNU+0
        load.w T5, [FLAT:T8+36]d | wsr T5, #UNU+1
        load.w T5, [FLAT:T8+38]d | wsr T5, #UNU+2
        load.w T5, [FLAT:T8+40]d | wsr T5, #UNU+3
        load.w T5, [FLAT:T8+42]d | wsr T5, #UNU+6
        mov.d T5, #0 | wsr T5, #UNU+4
        wsr T5, #UNU+5
// Flags. NT as in the image after IRET, 0 after JMP (ASSUMPTION A88), else 1
TFLAGS: rsr T5, #CR0 | or.d T5, T5, #8 | wsr T5, #CR0
        and.d T7, T11, #K | wrf.d/ozc T11 | dfs DF, T11 ; k=0x3f7700
        tsts.d?4 T12, #2 ; test TFLAG2
        and.d T7, T7, #K | shl.d T5, T12, #14 | or.d T7, T7, T5 ; k=0xffffbfff
TFLAG2: or.d EF, T7, #2 ; after
        // The level comes first: exceptions go by it
        nop
        rsr T5, #SEL+1 ; if !vm TCPL
        mov.d T5, #3
TCPL:   wsr T5, #CPL ; after
        // LDTR
        rsr T1, #SEL+6 | tsta.d?4 T1, #K ; test TCS k=0xfffc
        and.d ER, T1, #K | tsta.d?5 T1, #4 ; test GPS0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, _, #LDT ; call HOLD
        wsr T3, #SEG+6
TCS:    rsr T1, #SEL+1 | and.d ER, T1, #K ; if vm TVM k=0xfffc
        tsta.d?4 T1, #K ; test GPS0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, _, #TCODE ; call ACC
        ; call HOLD
        wsr T3, #SEG+1
        rsr T1, #SEL+2 | and.d ER, T1, #K ; k=0xfffc
        rsr T7, #CPL | mov.d T8, T7 | tsta.d?4 T1, #K ; test GPS0 k=0xfffc
        ; call DESC
        prot.d _, T3, T1, T8, #STACK ; call ACC
        ; call HOLD
        wsr T3, #SEG+2
        rsr T1, #SEL+0 | tsta.d?4 T1, #K ; test TDS k=0xfffc
        ; call TDATA
        wsr T3, #SEG+0
TDS:    rsr T1, #SEL+3 | tsta.d?4 T1, #K ; test TFS k=0xfffc
        ; call TDATA
        wsr T3, #SEG+3
TFS:    rsr T1, #SEL+4 | tsta.d?4 T1, #K ; test TGS k=0xfffc
        ; call TDATA
        wsr T3, #SEG+4
TGS:    rsr T1, #SEL+5 | tsta.d?4 T1, #K ; test TEND k=0xfffc
        ; call TDATA
        wsr T3, #SEG+5 ; goto TEND
TDATA:  ; call DESC
        prot.d _, T3, T1, _, #DATA ; call ACC
        ; goto HOLD
TVM:    wsr T1, #RSEG+1
        rsr T1, #SEL+2 | wsr T1, #RSEG+2
        rsr T1, #SEL+0 | wsr T1, #RSEG+0
        rsr T1, #SEL+3 | wsr T1, #RSEG+3
        rsr T1, #SEL+4 | wsr T1, #RSEG+4
        rsr T1, #SEL+5 | wsr T1, #RSEG+5
TEND:   rsr T7, #LIM+1 | mov.d T0, #NEXT | trps.d?2 T7, T0, #GP ; if !err TGO
        rsr T7, #ATTR+7 | shr.d T5, T9, #16 | tsta.d?4 T7, #8 ; o32 test TERR16
        // With the rights of the new level (ASSUMPTION A99)
        push.v T5 ; goto TGO
TERR16: ; o16
        push.v T5
TGO:    resume.d #NEXT ; end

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
        rsr T1, #SRM+BASE | lea T3, [FLAT:SI]a | inc.d T4, DF ; if !three MOVSL
        add.d T2, T2, T0 | add.d T3, T3, T1 ; if slow MOVSL
        sub.d T2, T2, T3 | dec.d T2, T2 | sel.d T2, T2, #0, T4
        tsts.a?2 T2, #11 | mov.d T5, #2 | mov.d T6, #3 ; test MOVSL
MOVSG:  load.o T0, [DSO:SI]a | load.o T1, [DSO:SI+DF*o]a | load.o T3, [DSO:SI+T5*o]a ; multi
        store.o [ES:DI]a, T0 | store.o [ES:DI+DF*o]a, T1 | store.o [ES:DI+T5*o]a, T3 ; multi
        step.a SI, SI, T6, #LOG | step.a DI, DI, T6, #LOG | sub.a CX, CX, #3 ; loop MOVSN dec=3 done
MOVSN:  ; if three MOVSG
MOVSL:  load.o T0, [DSO:SI]a | store.o [ES:DI]a, T0 | step.a SI, SI, DF, #LOG
        step.a DI, DI, DF, #LOG | dec.a CX, CX ; loop MOVSL done

// ---- Ports, after the permission map if IOPL does not allow them. INS tries its destination first ----
// Each ends when the port has answered, so that an SMI# in between finds it in #IOT (specification 8.16)
// T1: port. Changes T2, T3, T4, T7, T8
PORT:   ; call TSSMAP
        shr.d T2, T1, #3 | add.d T7, T7, T2 | add.d T2, T7, #1
        trps.d?2 T8, T2, #GP | load.w T3, [FLAT:T4+T7*1]d
        and.d T2, T1, #7 | shr.d T3, T3, T2 | tsta.d?5 T3, #IOM ; test GP0
        ; ret
entry IN r
        mov.d T1, #IMB ; if iok IN1
        ; call PORT
IN1:    load.o T0, [IO:T1]d | wsr T1, #IOT+1
        mov.o AX, T0 ; ser end
entry INDX r
        and.d T1, DX, #K ; if iok IN1 k=0xffff
        ; call PORT
        ; goto IN1
entry OUT r
        mov.d T1, #IMB ; if iok OUT1
        ; call PORT
OUT1:   store.o [IO:T1]d, AX | wsr T1, #IOT+0
        nop ; drain end
entry OUTDX r
        and.d T1, DX, #K ; if iok OUT1 k=0xffff
        ; call PORT
        ; goto OUT1
entry INS r
        and.d T1, DX, #K ; if iok INS1 k=0xffff
        ; call PORT
INS1:   loadw.o T2, [ES:DI]a | wsr T1, #IOT+3
        load.o T0, [IO:T1]d
        store.o [ES:DI]a, T0 | step.a DI, DI, DF, #LOG ; ser end
entry INS m
        and.d T1, DX, #K ; if iok INSR k=0xffff
        ; call PORT
INSR:   ctr.a CX ; count NONE
INSL:   loadw.o T2, [ES:DI]a | wsr T1, #IOT+7
        load.o T0, [IO:T1]d
        store.o [ES:DI]a, T0 | step.a DI, DI, DF, #LOG | dec.a CX, CX ; ser loop INSL done
entry OUTS r
        and.d T1, DX, #K ; if iok OUTS1 k=0xffff
        ; call PORT
OUTS1:  load.o T0, [DSO:SI]a | wsr T1, #IOT+2
        store.o [IO:T1]d, T0
        step.a SI, SI, DF, #LOG ; drain end
entry OUTS m
        and.d T1, DX, #K ; if iok OUTSR k=0xffff
        ; call PORT
OUTSR:  ctr.a CX ; count NONE
OUTSL:  load.o T0, [DSO:SI]a | wsr T1, #IOT+6
        store.o [IO:T1]d, T0
        step.a SI, SI, DF, #LOG | dec.a CX, CX ; drain loop OUTSL done

// ---- Special registers. Serializing instructions wait until all stores have left (`drain`). What the decoders depend on needs a new fetch behind it ----
entry MOVFCR r
        rsr RM, #CRN ; end
entry MOVTCR r
        mov.d T0, RM | mov.d T2, #CRN | tsts.d?4 T2, #CR0 ; test TCRA
        tsts.d?4 T2, #CR3 ; test TCRB
        tsts.d?4 T2, #CR4 ; test TCRC
        wsr T0, #CR2 ; drain after
RESUME: resume.d #NEXT ; end
// CR0: not PG without PE, not NW without CD
TCRA:   not.d T4, T0 | shr.d T3, T0, #31 | and.d T3, T3, T4
        shr.d T5, T0, #29 | shr.d T4, T4, #30 | and.d T5, T5, T4
        or.d T3, T3, T5 | tsta.d?5 T3, #1 ; test GP0
        rsr T3, #CR4 | shr.d T4, T0, #26 | and.d T3, T3, T4
        tsta.d?4 T3, #32 ; test TCRA1
        rsr T5, #CR3 ; call PDPT
TCRA1:  wsr T0, #CR0 ; drain after goto RESUME
TCRB:   rsr T3, #CR0 | shr.d T3, T3, #26
        rsr T4, #CR4 | and.d T3, T3, T4 | tsta.d?4 T3, #32 ; test TCRB1
        mov.d T5, T0 ; call PDPT
TCRB1:  wsr T0, #CR3 ; drain after goto RESUME
// CR4: ASSUMPTION A74
TCRC:   tsta.d?5 T0, #K ; test GP0 k=0xfffffe00
        rsr T3, #CR0 | shr.d T3, T3, #26 | and.d T3, T3, T0
        tsta.d?4 T3, #32 ; test TCRC1
        rsr T5, #CR3 ; call PDPT
TCRC1:  wsr T0, #CR4 ; drain after goto RESUME
// The page walker reads the PDPTEs at T5 (ASSUMPTION A95). Changes T7
PDPT:   wsr T5, #PDPT ; drain after
PDPTL:  rsr T7, #PDPT | tsta.d?5 T7, #1 ; ser test PDPTL
        tsta.d?5 T7, #2 ; test GP0
        ; ret
entry MOVFDR r
        ; if dr45 UD0
        ; if gd GD0
        rsr RM, #DRN ; end
entry MOVTDR r
        ; if dr45 UD0
        ; if gd GD0
        wsr RM, #DRN ; drain after end
GD0:    nop exc=GD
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
        rsr T1, #SRM+BASE | lea T0, [OP]
        add.d T0, T0, T1 | wsr T0, #INVLPG ; drain after
        resume.d #NEXT ; end

// ---- Descriptor tables and selectors (specification 8.10) ----
entry SLDT r
        rsr T0, #SEL+6
        mov.v RM, T0 ; end
entry SLDT m
        rsr T0, #SEL+6
        store.w [OP], T0 ; end
entry STR r
        rsr T0, #SEL+7
        mov.v RM, T0 ; end
entry STR m
        rsr T0, #SEL+7
        store.w [OP], T0 ; end
entry LLDT r
        and.d T1, RM, #K ; goto LLDT1 k=0xffff
entry LLDT m
        load.w T1, [OP]
LLDT1:  and.d ER, T1, #K | tsta.d?4 T1, #K ; test LLDTN k=0xfffc
        tsta.d?5 T1, #4 ; test GPS0
        ; call DESC
        prot.d _, T3, T1, _, #LDT ; call HOLD
        wsr T3, #SEG+6 ; after end
LLDTN:  wsr T1, #UNU+6 ; after end
entry LTR r
        and.d T1, RM, #K ; goto LTR1 k=0xffff
entry LTR m
        load.w T1, [OP]
LTR1:   and.d ER, T1, #K | tsta.d?4 T1, #K ; test GP0 k=0xfffc
        tsta.d?5 T1, #4 ; test GPS0
        ; call DESC
        prot.d _, T3, T1, _, #TSSG
        or.d T3, T3, #K ; k=0x200
        shr.d T7, T3, #8 | store.b [FLAT:T4+5]d, T7 ; call HOLD
        wsr T3, #SEG+7 ; after end
// As DESC, but what is not there ends the instruction with ZF = 0
LOOK:   tsta.d?4 T1, #K ; test NOTSEEN k=0xfffc
        tsta.d?5 T1, #4 ; test LOOKL
        rsr T4, #GDTB
        rsr T7, #GDTL ; goto LOOK1
LOOKL:  rsr T4, #BASE+6
        rsr T7, #LIM+6
LOOK1:  or.d T2, T1, #7 | and.d T3, T1, #-8 | tsts.d?2 T7, T2 ; test NOTSEEN
        add.d T4, T4, T3 | load.d T2, [FLAT:T4]d
        load.d T3, [FLAT:T4+4]d ; ret
NOTSEEN: setz.d/z #1 ; end
entry VERR r
        and.d T1, RM, #K ; call LOOK k=0xffff
        ; goto VERR1
entry VERR m
        load.w T1, [OP] ; call LOOK
VERR1:  prot.d/z _, T3, T1, _, #VERR ; end
entry VERW r
        and.d T1, RM, #K ; call LOOK k=0xffff
        ; goto VERW1
entry VERW m
        load.w T1, [OP] ; call LOOK
VERW1:  prot.d/z _, T3, T1, _, #VERW ; end
entry LAR r                                 // ASSUMPTION A97
        and.d T1, RM, #K ; call LOOK k=0xffff
        ; goto LAR1
entry LAR m
        load.w T1, [OP] ; call LOOK
LAR1:   prot.d/z _, T3, T1, _, #LAR | and.d T0, T3, #K | cmov.v?4 REG, REG, T0 ; end k=0x00f0ff00
entry LSL r
        and.d T1, RM, #K ; call LOOK k=0xffff
        ; goto LSL1
entry LSL m
        load.w T1, [OP] ; call LOOK
LSL1:   prot.d/z _, T3, T1, _, #LSL | dlim.d T0, T2, T3 | cmov.v?4 REG, REG, T0 ; end
entry ARPL r
        and.d T1, RM, #3 | and.d T2, REG, #3 | tsts.d?3 T1, T2 ; test NOTSEEN
        and.d T3, RM, #-4 | or.d T3, T3, T2 | mov.w RM, T3
        setz.d/z #0 ; end
entry ARPL m
        load.w T0, [OP] | and.d T2, REG, #3
        and.d T1, T0, #3 | tsts.d?3 T1, T2 ; test NOTSEEN
        and.d T3, T0, #-4 | or.d T3, T3, T2
        store.w [OP], T3 | setz.d/z #0 ; end
entry HLT r
        mov.d T0, #1 ; goto SPEC
halt:   mov.d T0, #1 ; goto SPEC
shutdown: mov.d T0, #0 ; goto SPEC
stop:   mov.d T0, #K ; k=0x00120002
// Special cycle T0, then wait for an event (specification 8.14)
SPEC:   store.d [IO:_+K]d, T0 ; k=0x80000000
        nop ; drain halt end
init:   mov.d AX, #0 | mov.d CX, #0 | mov.d DX, #K ; k=0x612
        mov.d BX, #0 | mov.d SP, #0 | mov.d BP, #0
        mov.d SI, #0 | mov.d DI, #0 | mov.d T0, #K ; k=0xfff0
        mov.d EF, #2 | mov.d DF, #1 | wsr _, #INIT ; drain after
        nop
        jmpf.d T0 ; end
// ---- System management mode (specification 8.16). T4: 80h bytes behind the map's word at FF00h ----
smi:    rsr T0, #CR0
        rsr T4, #SMBASE | and.d T1, T0, #K | wsr T1, #CR0 ; drain after k=0x7ffffffe
        add.d T4, T4, #K | rdf.d T5, EF | mov.d T6, #NEXT ; k=0xff80
        and.d T5, T5, #K | or.d T5, T5, #RFM ; k=0xfffeffff
        rsr T1, #CR3 | store.d [FLAT:T4+120]d, T1 | store.d [FLAT:T4+108]d, DI
        rsr T1, #DR0+6 | store.d [FLAT:T4+76]d, T1 | store.d [FLAT:T4+104]d, SI
        rsr T1, #DR0+7 | store.d [FLAT:T4+72]d, T1 | store.d [FLAT:T4+100]d, BP
        rsr T1, #SEL+7 | store.d [FLAT:T4+68]d, T1 | store.d [FLAT:T4+96]d, SP
        rsr T1, #SEL+6 | store.d [FLAT:T4+64]d, T1 | store.d [FLAT:T4+92]d, BX
        rsr T1, #SEL+5 | store.d [FLAT:T4+60]d, T1 | store.d [FLAT:T4+88]d, DX
        rsr T1, #SEL+4 | store.d [FLAT:T4+56]d, T1 | store.d [FLAT:T4+84]d, CX
        rsr T1, #SEL+3 | store.d [FLAT:T4+52]d, T1 | store.d [FLAT:T4+80]d, AX
        rsr T1, #SEL+2 | store.d [FLAT:T4+48]d, T1 | store.d [FLAT:T4+124]d, T0
        rsr T1, #SEL+1 | store.d [FLAT:T4+44]d, T1 | store.d [FLAT:T4+116]d, T5
        rsr T1, #SEL+0 | store.d [FLAT:T4+40]d, T1 | store.d [FLAT:T4+112]d, T6
        rsr T1, #IOD | store.d [FLAT:T4+36]d, T1
        rsr T1, #IOEIP | store.d [FLAT:T4+28]d, T1
        rsr T1, #IDTB | store.d [FLAT:T4+16]d, T1
        rsr T1, #IDTL | store.d [FLAT:T4+12]d, T1
        rsr T1, #GDTB | store.d [FLAT:T4+8]d, T1
        rsr T1, #GDTL | store.d [FLAT:T4+4]d, T1
        rsr T1, #MATTR+7 | store.d [FLAT:T4+0]d, T1
        rsr T1, #BASE+7 | store.d [FLAT:T4-4]d, T1
        rsr T1, #MLIM+7 | store.d [FLAT:T4-8]d, T1
        rsr T1, #LDHI | store.d [FLAT:T4-16]d, T1
        rsr T1, #LDLO | store.d [FLAT:T4-20]d, T1
        rsr T1, #MATTR+5 | store.d [FLAT:T4-24]d, T1
        rsr T1, #BASE+5 | store.d [FLAT:T4-28]d, T1
        rsr T1, #MLIM+5 | store.d [FLAT:T4-32]d, T1
        rsr T1, #MATTR+4 | store.d [FLAT:T4-36]d, T1
        rsr T1, #BASE+4 | store.d [FLAT:T4-40]d, T1
        rsr T1, #MLIM+4 | store.d [FLAT:T4-44]d, T1
        rsr T1, #MATTR+3 | store.d [FLAT:T4-48]d, T1
        rsr T1, #BASE+3 | store.d [FLAT:T4-52]d, T1
        rsr T1, #MLIM+3 | store.d [FLAT:T4-56]d, T1
        rsr T1, #MATTR+2 | store.d [FLAT:T4-60]d, T1
        rsr T1, #BASE+2 | store.d [FLAT:T4-64]d, T1
        rsr T1, #MLIM+2 | store.d [FLAT:T4-68]d, T1
        rsr T1, #MATTR+1 | store.d [FLAT:T4-72]d, T1
        rsr T1, #BASE+1 | store.d [FLAT:T4-76]d, T1
        rsr T1, #MLIM+1 | store.d [FLAT:T4-80]d, T1
        rsr T1, #MATTR+0 | store.d [FLAT:T4-84]d, T1
        rsr T1, #BASE+0 | store.d [FLAT:T4-88]d, T1
        rsr T1, #MLIM+0 | store.d [FLAT:T4-92]d, T1
        rsr T1, #CR2 | store.d [FLAT:T4-108]d, T1
        rsr T1, #CR4 | store.d [FLAT:T4-112]d, T1
        rsr T1, #IOSI | store.d [FLAT:T4-116]d, T1
        rsr T1, #IOCX | store.d [FLAT:T4-120]d, T1
        rsr T1, #IODI | store.d [FLAT:T4-124]d, T1
        rsr T1, #SMST | store.d [FLAT:T4-128]d, T1
        rsr T2, #SMBASE | store.d [FLAT:T4+K]d, T2 ; k=0xffffff78
        mov.d T1, #K ; k=0x00030002
        store.d [FLAT:T4+K]d, T1 ; k=0xffffff7c
        mov.d EF, #2 | mov.d DF, #1 | wrf.d/ozc EF
        mov.d T1, #1 | wsr T1, #SMM ; drain after
        shr.d T3, T2, #4 | wsr T3, #SEL+1
        mov.d T1, #K | wsr T2, #BASE+1 ; after k=0x8000
        jmpf.w T1 ; end
entry RSM r
        rsr T0, #SMM | tsta.d?4 T0, #1 ; test UD0
        rsr T4, #SMBASE | add.d T4, T4, #K ; k=0xff80
        load.d T0, [FLAT:T4+124]d
        load.d T1, [FLAT:T4-112]d
        load.d T2, [FLAT:T4+K]d ; k=0xffffff78
        tsta.d?5 T1, #K ; test RSMBAD k=0xfffffe00
        tsta.d?5 T2, #K ; test RSMBAD k=0x7fff
        not.d T5, T0 | shr.d T3, T0, #31 | and.d T3, T3, T5
        shr.d T7, T0, #29 | shr.d T5, T5, #30 | and.d T7, T7, T5
        or.d T3, T3, T7 | tsta.d?5 T3, #1 ; test RSMBAD
        load.d T5, [FLAT:T4+120]d | wsr T5, #CR3
        wsr T1, #CR4 ; drain after
        shr.d T3, T0, #26 | and.d T3, T3, T1 | tsta.d?4 T3, #32 ; test RSM1
        wsr T5, #PDPT ; drain after
RSMP:   rsr T7, #PDPT | tsta.d?5 T7, #1 ; ser test RSMP
        tsta.d?5 T7, #2 ; test RSMBAD
RSM1:   wsr T2, #SMBASE
        load.d T3, [FLAT:T4+0]d | wsr T3, #MATTR+7
        load.d T3, [FLAT:T4-4]d | wsr T3, #BASE+7
        load.d T3, [FLAT:T4-8]d | wsr T3, #MLIM+7
        load.d T3, [FLAT:T4-24]d | wsr T3, #MATTR+5
        load.d T3, [FLAT:T4-28]d | wsr T3, #BASE+5
        load.d T3, [FLAT:T4-32]d | wsr T3, #MLIM+5
        load.d T3, [FLAT:T4-36]d | wsr T3, #MATTR+4
        load.d T3, [FLAT:T4-40]d | wsr T3, #BASE+4
        load.d T3, [FLAT:T4-44]d | wsr T3, #MLIM+4
        load.d T3, [FLAT:T4-48]d | wsr T3, #MATTR+3
        load.d T3, [FLAT:T4-52]d | wsr T3, #BASE+3
        load.d T3, [FLAT:T4-56]d | wsr T3, #MLIM+3
        load.d T3, [FLAT:T4-60]d | wsr T3, #MATTR+2
        shr.d T3, T3, #5 | wsr T3, #CPL                // ASSUMPTION A114
        load.d T3, [FLAT:T4-64]d | wsr T3, #BASE+2
        load.d T3, [FLAT:T4-68]d | wsr T3, #MLIM+2
        load.d T3, [FLAT:T4-72]d | wsr T3, #MATTR+1
        load.d T3, [FLAT:T4-76]d | wsr T3, #BASE+1
        load.d T3, [FLAT:T4-80]d | wsr T3, #MLIM+1
        load.d T3, [FLAT:T4-84]d | wsr T3, #MATTR+0
        load.d T3, [FLAT:T4-88]d | wsr T3, #BASE+0
        load.d T3, [FLAT:T4-92]d | wsr T3, #MLIM+0
        load.w T3, [FLAT:T4+68]d | wsr T3, #SEL+7
        load.w T3, [FLAT:T4+60]d | wsr T3, #SEL+5
        load.w T3, [FLAT:T4+56]d | wsr T3, #SEL+4
        load.w T3, [FLAT:T4+52]d | wsr T3, #SEL+3
        load.w T3, [FLAT:T4+48]d | wsr T3, #SEL+2
        load.w T3, [FLAT:T4+44]d | wsr T3, #SEL+1
        load.w T3, [FLAT:T4+40]d | wsr T3, #SEL+0
        load.d T3, [FLAT:T4-20]d | wsr T3, #HLO
        load.w T3, [FLAT:T4+64]d | wsr T3, #HSEL
        load.d T3, [FLAT:T4-16]d | wsr T3, #SEG+6
        load.d T3, [FLAT:T4+8]d | wsr T3, #GDTB
        load.d T3, [FLAT:T4+4]d | wsr T3, #GDTL
        load.d T3, [FLAT:T4+16]d | wsr T3, #IDTB
        load.d T3, [FLAT:T4+12]d | wsr T3, #IDTL
        load.d T3, [FLAT:T4-108]d | wsr T3, #CR2
        load.d T3, [FLAT:T4+76]d | wsr T3, #DR0+6
        load.d T3, [FLAT:T4+72]d | wsr T3, #DR0+7
        load.d DI, [FLAT:T4+108]d
        load.d SI, [FLAT:T4+104]d
        load.d BP, [FLAT:T4+100]d
        load.d SP, [FLAT:T4+96]d
        load.d BX, [FLAT:T4+92]d
        load.d DX, [FLAT:T4+88]d
        load.d CX, [FLAT:T4+84]d
        load.d AX, [FLAT:T4+80]d
        load.d T11, [FLAT:T4+116]d
        load.d T6, [FLAT:T4+112]d
        load.d T9, [FLAT:T4+36]d
        load.d T8, [FLAT:T4-128]d
        // Repeat the port instruction (T9) if its slot has FFh; otherwise to Halt again if that slot has bit 0
        not.d T7, T8 | shr.d T8, T8, #15 | and.d T8, T8, #2
        tsta.d?5 T7, #K ; test RSM2 k=0xff
        tsta.d?4 T9, #2 ; test RSM2
        load.d T6, [FLAT:T4+28]d
        load.d SI, [FLAT:T4-116]d
        load.d CX, [FLAT:T4-120]d
        load.d DI, [FLAT:T4-124]d | mov.d T8, #4
RSM2:   wrf.d/ozc T11 | and.d T7, T11, #K | or.d T7, T7, #2 ; k=0x3f7700
        dfs DF, T11 | wsr T0, #CR0 | mov.d EF, T7
        wsr T8, #SMM ; drain after
        resume.d T6 ; end
RSMBAD: nop exc=SHUT

// ---- System calls (specification 8.13) ----
entry SYSCALL r
        rsr T0, #EFER | tsta.d?4 T0, #1 ; test UD0
        rsr T0, #STARL | mov.d CX, #NEXT | and.d EF, EF, #K ; k=0xfffdfdff
        rsr T1, #STARH
// To level 0: selector T1, EIP T0
FLAT0:  mov.d T2, #K | wsr T2, #HLO ; k=0xffff
        mov.d T3, #K | wsr T1, #HSEL ; k=0x00cf9b00
        wsr T3, #SEG+1 | add.d T1, T1, #8
        mov.d T3, #K | wsr T1, #HSEL ; k=0x00cf9300
        wsr T3, #SEG+2 | mov.d T4, #0
        wsr T4, #CPL ; after
        jmpf.d T0 ; end
entry SYSRET r
        rsr T0, #EFER | tsta.d?4 T0, #1 ; test UD0
        rsr T1, #STARH | mov.d T0, CX ; if !cpl0 GP0
        shr.d T1, T1, #16 | or.d T1, T1, #3 | or.d EF, EF, #K ; k=0x200
        mov.d T2, #K | wsr T2, #HLO ; k=0xffff
        mov.d T3, #K | wsr T1, #HSEL ; k=0x00cffb00
        wsr T3, #SEG+1 | add.d T1, T1, #8
        wsr T1, #SEL+2 ; after
        jmpf.d T0 ; end
entry SYSENTER r
        rsr T1, #SYSCS ; if !pe GP0
        and.d T1, T1, #K | tsta.d?4 T1, #K ; test GP0 k=0xfffc
        rsr T0, #SYSESP | mov.d SP, T0 | and.d EF, EF, #K ; k=0xfffdfdff
        rsr T0, #SYSEIP ; goto FLAT0
entry SYSEXIT r
        rsr T1, #SYSCS ; if !pe GP0
        tsta.d?4 T1, #K ; test GP0 k=0xfffc
        add.d T1, T1, #16 | or.d T1, T1, #3 | mov.d SP, CX
        mov.d T2, #K | wsr T2, #HLO ; k=0xffff
        mov.d T3, #K | wsr T1, #HSEL ; k=0x00cffb00
        wsr T3, #SEG+1 | add.d T1, T1, #8
        mov.d T3, #K | wsr T1, #HSEL ; k=0x00cff300
        wsr T3, #SEG+2 ; after
        jmpf.d DX ; end

// ---- Model-specific registers (specification 8.17): those of the system calls, and the rest in k7_msr.sv ----
entry RDMSR r
        tsts.d?4 CX, #K ; test RDM1 k=0xc0000080
        tsts.d?4 CX, #K ; test RDM2 k=0xc0000081
        tsts.d?4 CX, #K ; test RDM3 k=0x174
        tsts.d?4 CX, #K ; test RDM4 k=0x175
        tsts.d?5 CX, #K ; test RDMX k=0x176
        rsr T0, #SYSEIP ; goto RDM9
RDMX:   wsr CX, #MSRA ; after
        rsr T0, #MSRA | tsta.d?5 T0, #1 ; test GP0
RDMY:   rsr T0, #MSRL | mov.d AX, T0
        rsr T0, #MSRH | mov.d DX, T0 ; end
RDM1:   rsr T0, #EFER ; goto RDM9
RDM2:   rsr T0, #STARH | mov.d DX, T0
        rsr T0, #STARL | mov.d AX, T0 ; end
RDM3:   rsr T0, #SYSCS ; goto RDM9
RDM4:   rsr T0, #SYSESP
RDM9:   mov.d AX, T0 | mov.d DX, #0 ; end
entry WRMSR r
        tsts.d?4 CX, #K ; test WRM1 k=0xc0000080
        tsts.d?4 CX, #K ; test WRM2 k=0xc0000081
        tsts.d?4 CX, #K ; test WRM3 k=0x174
        tsts.d?4 CX, #K ; test WRM4 k=0x175
        tsts.d?5 CX, #K ; test WRMX k=0x176
        wsr AX, #SYSEIP ; drain after end
WRMX:   wsr CX, #MSRA
        wsr DX, #MSRH
        wsr AX, #MSRL ; after
        rsr T0, #MSRA | tsta.d?5 T0, #2 ; test GP0
        mov.d T0, #2 | wsr T0, #MSRW ; drain after end
WRM1:   and.d T0, AX, #-2 | or.d T0, T0, DX | tsts.d?5 T0, #0 ; test GP0
        wsr AX, #EFER ; drain after end
WRM2:   wsr DX, #STARH ; drain
        wsr AX, #STARL ; after end
WRM3:   wsr AX, #SYSCS ; drain after end
WRM4:   wsr AX, #SYSESP ; drain after end

entry RDTSC r
        ; if cpl0 RDTSC1
        rsr T0, #CR4 | tsta.d?5 T0, #4 ; test GP0
RDTSC1: rsr T0, #TSCL | mov.d AX, T0
        rsr T0, #TSCH | mov.d DX, T0 ; end
entry RDPMC r
        tsta.d?5 CX, #-4 ; test GP0
        ; if cpl0 RDPMC1
        rsr T0, #CR4 | tsta.d?4 T0, #K ; test GP0 k=0x100
RDPMC1: add.d T0, CX, #K | wsr T0, #MSRA ; after k=0xc0010004
        ; goto RDMY

// ---- Every line leaves the caches (specification 8.18) ----
entry WBINVD r
        mov.d T0, #4 | wsr T0, #MSRW ; drain after
WBLOOP: rsr T0, #MSRA | tsta.d?5 T0, #4 ; ser test WBLOOP
        mov.d T0, #K ; k=0x00010002
CACHE9: store.d [IO:_+K]d, T0 ; k=0x80000000
        nop ; drain after
        resume.d #NEXT ; end
entry INVD r
        mov.d T0, #8 | wsr T0, #MSRW ; drain after
INLOOP: rsr T0, #MSRA | tsta.d?5 T0, #4 ; ser test INLOOP
        mov.d T0, #K ; goto CACHE9 k=0x00020002

// ---- CPUID: ID table 19. ASSUMPTION A109: zeros for other functions ----
entry CPUID r
        tsts.d?4 AX, #0 ; ser test CPU0
        tsts.d?4 AX, #1 ; test CPU1
        tsts.d?4 AX, #K ; test CPU2 k=0x80000000
        tsts.d?4 AX, #K ; test CPU3 k=0x80000001
        tsts.d?4 AX, #K ; test CPU4 k=0x80000002
        tsts.d?4 AX, #K ; test CPU5 k=0x80000003
        tsts.d?4 AX, #K ; test CPU6 k=0x80000005
        tsts.d?4 AX, #K ; test CPU7 k=0x80000006
        mov.d AX, #0 | mov.d BX, #0
        mov.d CX, #0 | mov.d DX, #0 ; end
CPU0:   mov.d BX, #K | mov.d AX, #1 ; k=0x68747541
        mov.d CX, #K ; k=0x444d4163
        mov.d DX, #K ; end k=0x69746e65
CPU1:   mov.d AX, #K | mov.d BX, #0 | mov.d CX, #0 ; k=0x612
        mov.d DX, #K ; end k=0x81f9ff
CPU2:   mov.d AX, #K | mov.d BX, #0 | mov.d CX, #0 ; k=0x80000006
        mov.d DX, #0 ; end
CPU3:   mov.d AX, #K | mov.d BX, #0 | mov.d CX, #0 ; k=0x712
        mov.d DX, #K ; end k=0xc0c1f9ff
CPU4:   mov.d AX, #K ; k=0x2d444d41
        mov.d BX, #K ; k=0x7428374b
        mov.d CX, #K ; k=0x5020296d
        mov.d DX, #K ; end k=0x65636f72
CPU5:   mov.d AX, #K | mov.d BX, #0 | mov.d CX, #0 ; k=0x726f7373
        mov.d DX, #0 ; end
CPU6:   mov.d AX, #K ; k=0x408ff08
        mov.d BX, #K ; k=0xff18ff10
        mov.d CX, #K ; k=0x40020140
        mov.d DX, #K ; end k=0x40020140
CPU7:   mov.d BX, #K | mov.d AX, #0 | mov.d DX, #0 ; k=0x41004100
        mov.d CX, #K ; end k=0x2002140
