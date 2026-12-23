; Integer, stack and string instructions

ud:     fault UD
; ---- PUSHA, POPA, PUSH mem, POP mem, ENTER
.entry 60
        mov.v T0, ESP
        sub.s T13, ESP, #OSB
        st.v SS:[T13]{s}, EAX
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, ECX
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, EDX
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, EBX
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T0
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, EBP
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, ESI
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, EDI
        mov.s ESP, T13 %end
.entry 61
popa:   mov.s T13, ESP
        ld.v T0, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T1, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T2, SS:[T13]{s}
        add.s T13, T13, #OSB
        add.s T13, T13, #OSB
        ld.v T3, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T4, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T5, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T6, SS:[T13]{s}
        add.s T13, T13, #OSB
        mov.v EDI, T0
        mov.v ESI, T1
        mov.v EBP, T2
        mov.v EBX, T3
        mov.v EDX, T4
        mov.v ECX, T5
        mov.v EAX, T6
        mov.s ESP, T13 %end
.entry ff /6 mem
pushm:  ld.v T0, M %atom
        st.v SS:[ESP+NOSB]{s}, T0 %atom
        sub.s ESP, ESP, #OSB %atom %end
.entry 8f /0 mem
popm:   ld.v T0, SS:[ESP]{s}
        add.s T1, ESP, #OSB
        sj BESP popm2                   ; an ESP base sees the incremented pointer
        lea T2, M
        st.v SEG:[T2]{a}, T0
        mov.s ESP, T1 %end
popm2:  lea T2, M
        add.a T2, T2, #OSB
        st.v SEG:[T2]{a}, T0
        mov.s ESP, T1 %end
.entry c8
        mov T0, #IMM2                   ; nesting level, frame size: imm
        and! T0, T0, #0x1f
        sub.s T13, ESP, #OSB
        st.v SS:[T13]{s}, EBP
        mov.s T12, T13                  ; frame pointer
        jz ent_3
        mov.s T11, EBP
ent_1:  sub! T0, T0, #1
        jz ent_2
        sub.s T11, T11, #OSB
        ld.v T1, SS:[T11]{s}
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T1
        goto ent_1
ent_2:  sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T12
ent_3:  mov T1, #IMM
        sub.s T13, T13, T1
        probe SS:[T13]{s}
        mov.v EBP, T12
        mov.s ESP, T13 %end

; ---- Flags
.entry 9c
pushf:  sj !VM pushf1
        sj IOPL3 pushf1
        sj !VME gp0
        sj OSZ gp0
        rdsr T0, EFL                    ; V86 extensions: IF shows VIF, IOPL shows 3
        rdfl T0, T0
        and T1, T0, #0x80000
        shr T1, T1, #10
        and T0, T0, #0xfdff
        or T0, T0, T1
        or T0, T0, #0x3000
        goto pushf2
pushf1: rdsr T0, EFL
        rdfl T0, T0
        and T0, T0, #0xfcffff
pushf2: st.v SS:[ESP+NOSB]{s}, T0 %atom
        sub.s ESP, ESP, #OSB %atom %end
.entry 9d
popf:   sj !VM popf1
        sj IOPL3 popf1
        sj !VME gp0
        sj OSZ gp0
        ld.w T0, SS:[ESP]{s}
        call vmefl
        wrfl^ -, T0
        add.s ESP, ESP, #2 %end %flush
popf1:  ld.v T0, SS:[ESP]{s}
        call flmask
        sj !OSZ popf2
        sj !CPL0 popf2
        or T3, T3, #0x180000            ; VIP and VIF are cleared
        and T0, T0, #0xffe7ffff
popf2:  call wrefl
        add.s ESP, ESP, #OSB %end %flush
; EFLAGS bits the current privilege may change -> T3
flmask: mov T3, #0x244dd5
        sj !IFOK flm1
        or T3, T3, #0x200
flm1:   sj !CPL0 flm2
        or T3, T3, #0x3000
flm2:   sj OSZ flm3
        and T3, T3, #0xffff
flm3:   ret
; EFLAGS = T0 under mask T3
wrefl:  rdsr T1, EFL
        and T2, T0, T3
        not T3, T3
        and T1, T1, T3
        or T1, T1, T2
        wrsr EFL, T1
        wrfl^ -, T0
        ret
; 16-bit flags image T0 in V86 mode with IOPL < 3 and CR4.VME
vmefl:  and! -, T0, #0x100
        jnz gp0
        rdsr T1, EFL
        and! -, T0, #0x200
        jz vmefl1
        and! -, T1, #0x100000           ; VIP with IF being set
        jnz gp0
        wrsr EFLS, #0x80000
        goto vmefl2
vmefl1: wrsr EFLC, #0x80000
vmefl2: and T2, T0, #0x4c00             ; NT, DF (OF through wrfl)
        rdsr T1, EFL
        and T1, T1, #0xffffbbff
        or T1, T1, T2
        wrsr EFL, T1
        ret
gp0:    mov T0, #0
        fault GP, T0
.entry fa
cli:    sj IFOK cli1
        sj PVI cli2
        sj VME cli2
        goto gp0
cli1:   wrsr EFLC, #0x200 %end %flush
cli2:   wrsr EFLC, #0x80000 %end %flush
.entry fb
sti:    sj IFOK sti1
        sj PVI sti2
        sj VME sti2
        goto gp0
sti1:   rdsr T0, EFL
        and! -, T0, #0x200
        jnz sti3
        wrsr INHIB, #0
sti3:   wrsr EFLS, #0x200 %end %flush
sti2:   rdsr T0, EFL
        and! -, T0, #0x100000
        jnz gp0
        wrsr EFLS, #0x80000 %end %flush
.entry fc
        wrsr EFLC, #0x400 %end
.entry fd
        wrsr EFLS, #0x400 %end

; ---- Near calls and returns, loops
.entry e8
        mov.v T0, #NEIP %atom
        st.v SS:[ESP+NOSB]{s}, T0 %atom
        sub.s ESP, ESP, #OSB %atom
        jmp %atom %end
.entry ff /2 reg
        mov.v T0, #NEIP %atom
        mov.v T1, RM %atom
        goto calli
.entry ff /2 mem
        ld.v T1, M %atom
        mov.v T0, #NEIP %atom
calli:  st.v SS:[ESP+NOSB]{s}, T0
        chk.CSLIM T1
        sub.s ESP, ESP, #OSB
        jmpr.v T1 %end
.entry c2
        ld.v T0, SS:[ESP]{s}
        add.s T1, ESP, #OSB
        chk.CSLIM T0
        add.s ESP, T1, #IMM
        jmpr.v T0 %end
.entry e0
        dec.a T0, ECX
        mov.a ECX, T0
        loopne.a T0 %end
.entry e1
        dec.a T0, ECX
        mov.a ECX, T0
        loope.a T0 %end

; ---- Bit operations with a register offset in memory, double shifts
; Byte offset of the word or doubleword that holds bit REG
bitof:  sj !OSZ bitof1
        bitoff.d T0, REG
        ret
bitof1: movsx.d T0, REG.w
        sar.d T0, T0, #3
        and.d T0, T0, #0xfffffffe
        ret
.entry 0f a3 mem
        lea T1, M
        call bitof
        add.a T1, T1, T0
        ld.v T2, SEG:[T1]{a}
        bt.v^ -, T2, REG %end
.entry 0f ab mem
        lea T1, M
        call bitof
        add.a T1, T1, T0
        ldm.v T2, SEG:[T1]{a} %lock
        bts.v^ T3, T2, REG
        std.v T3 %lock %end
.entry 0f b3 mem
        lea T1, M
        call bitof
        add.a T1, T1, T0
        ldm.v T2, SEG:[T1]{a} %lock
        btr.v^ T3, T2, REG
        std.v T3 %lock %end
.entry 0f bb mem
        lea T1, M
        call bitof
        add.a T1, T1, T0
        ldm.v T2, SEG:[T1]{a} %lock
        btc.v^ T3, T2, REG
        std.v T3 %lock %end
.entry 0f a4 mem
        shxc.v T0, REG, #IMM
        ldm.v T1, M
        shld.v^ T2, T1, T0
        std.v T2 %end
.entry 0f a5 mem
        shxc.v T0, REG, ECX
        ldm.v T1, M
        shld.v^ T2, T1, T0
        std.v T2 %end
.entry 0f ac mem
        shxc.v T0, REG, #IMM
        ldm.v T1, M
        shrd.v^ T2, T1, T0
        std.v T2 %end
.entry 0f ad mem
        shxc.v T0, REG, ECX
        ldm.v T1, M
        shrd.v^ T2, T1, T0
        std.v T2 %end

; ---- Exchanges
.entry 0f 1011000x mem
        ldm.o T0, M %lock
        sub.o^ T2, EAX, T0
        jz^ cxm1
        std.o T0 %lock
        mov.o EAX, T0 %end
cxm1:   std.o REG %lock %end
.entry 0f 1011000x reg
        mov.o T0, RM
        sub.o^ T2, EAX, T0
        jz^ cxr1
        mov.o EAX, T0 %end
cxr1:   mov.o RM, REG %end
.entry 0f 1100000x mem
        ldm.o T0, M %lock
        add.o^ T1, T0, REG
        std.o T1 %lock
        mov.o REG, T0 %end
.entry 0f 1100000x reg
        mov.o T0, RM
        add.o^ T1, T0, REG
        mov.o REG, T0
        mov.o RM, T1 %end
.entry 0f c7 /1 mem
        lea T4, M
        ldm.d T0, SEG:[T4]{a} %lock %al8
        ldm.d T1, SEG:[T4+4]{a} %lock
        sub! T2, T0, EAX
        sub T3, T1, EDX
        or! T2, T2, T3
        jz c8_1
        st.d SEG:[T4]{a}, T0 %lock %hold
        st.d SEG:[T4+4]{a}, T1 %lock
        mov EAX, T0
        mov EDX, T1
        lahf T5
        and T5, T5, #0xbf
        sahf^ -, T5 %end
c8_1:   st.d SEG:[T4]{a}, EBX %lock %hold
        st.d SEG:[T4+4]{a}, ECX %lock
        lahf T5
        or T5, T5, #0x40
        sahf^ -, T5 %end

; ---- Divide
.entry f6 /6 mem
        ld.b T0, M
        goto div8
.entry f6 /6 reg
        mov.b T0, RM
div8:   divh.b -, AH, T0
        divu.b T1, EAX
        divr.b T2, T1
        mov.b EAX, T1
        mov.b AH, T2 %end
.entry f6 /7 mem
        ld.b T0, M
        goto idiv8
.entry f6 /7 reg
        mov.b T0, RM
idiv8:  divh.b -, AH, T0
        divs.b T1, EAX
        divr.b T2, T1
        mov.b EAX, T1
        mov.b AH, T2 %end
.entry f7 /6 mem
        ld.v T0, M
        goto div32
.entry f7 /6 reg
        mov.v T0, RM
div32:  divh.v -, EDX, T0
        divu.v T1, EAX
        divr.v T2, T1
        mov.v EAX, T1
        mov.v EDX, T2 %end
.entry f7 /7 mem
        ld.v T0, M
        goto idiv32
.entry f7 /7 reg
        mov.v T0, RM
idiv32: divh.v -, EDX, T0
        divs.v T1, EAX
        divr.v T2, T1
        mov.v EAX, T1
        mov.v EDX, T2 %end

; ---- Decimal adjust
.entry 27
        daa.b^ EAX, EAX %end
.entry 2f
        das.b^ EAX, EAX %end
.entry 37
        aaa.w^ EAX, EAX %end
.entry 3f
        aas.w^ EAX, EAX %end
.entry d4
        mov T0, #0
        mov T1, #IMM
        divh.b -, T0, T1
        divu.b T2, EAX
        divr.b T3, T2
        mov.b AH, T2
        szp.b^ EAX, T3 %end
.entry d5
        mov.b T0, AH
        mov T1, #IMM
        fp umul.b T2, T0, T1
        add.b T3, T2, EAX
        szp.b^ T3, T3
        mov.w EAX, T3 %end
.entry d6                               ; SALC (undocumented)
        carry.b EAX, EAX %end
.entry d7
        movzx.d T0, EAX.b
        add.a T0, EBX, T0
        ld.b EAX, SEG:[T0]{a} %end

; ---- BOUND, INTO, INT
.entry 62 mem
        lea T0, M
        ld.v T1, SEG:[T0]{a}
        ld.v T2, SEG:[T0+OSB]{a}
        sub.v! -, REG, T1
        jl bound1
        sub.v! -, REG, T2
        jg bound1
        nop %end
bound1: fault BR
.entry f1
        mov T0, #1
        goto intsw
.entry cc
        mov T0, #3
intsw:  mov T1, #NEIP                   ; INT3 and INTO are not subject to IOPL in V86 mode
        mov T2, #2
        goto intr
.entry ce
        jo^ into1
        nop %end
into1:  mov T0, #4
        goto intsw
.entry cd
int:    mov T0, #IMM
        mov T1, #NEIP
        mov T2, #2
        sj !VM intr
        sj VME intv
        sj !IOPL3 gp0
        goto intr
; CR4.VME: the redirection bit map below the I/O map selects the IDT (1) or
; the V86 program's own vector table (0)
intv:   ld.w T3, TR:[0x66] %sys
        shr T4, T0, #3
        add T3, T3, T4
        ld.b T3, TR:[T3-0x20] %sys
        and T4, T0, #7
        shr T3, T3, T4
        and! -, T3, #1
        jz intv1
        sj !IOPL3 gp0
        goto intr
intv1:  shl T3, T0, #2
        ld.w T5, FLAT:[T3]
        ld.w T4, FLAT:[T3+2]
        sj IOPL3 intv3
        rdsr T6, EFL
        rdfl T6, T6
        and T7, T6, #0x80000            ; pushed IF is VIF, IOPL reads as 3
        shr T7, T7, #10
        and T6, T6, #0xfdff
        or T6, T6, T7
        or T6, T6, #0x3000
        call intv2
        wrsr EFLC, #0x90100             ; VIF, RF, TF
        goto intv4
intv3:  rdsr T6, EFL
        rdfl T6, T6
        call intv2
        wrsr EFLC, #0x10300
intv4:  wrsr RSEG+CS, T4
        wrsr EIP, T5
        mov.w ESP, T13 %end %flush
intv2:  rdsr T7, SEL+CS
        sub.w T13, ESP, #2
        st.w SS:[T13]{s}, T6
        sub.w T13, T13, #2
        st.w SS:[T13]{s}, T7
        sub.w T13, T13, #2
        st.w SS:[T13]{s}, T1
        ret

; ---- String instructions
.entry 1010010x
        sj REP movs1
        ld.o T0, SEG:[ESI]{a}
        st.o ES:[EDI]{a}, T0
        add.a ESI, ESI, #DELTA
        add.a EDI, EDI, #DELTA %end
movs1:  or.a! -, ECX, ECX
        jz movs3
movs2:  ld.o T0, SEG:[ESI]{a}
        st.o ES:[EDI]{a}, T0
        add.a ESI, ESI, #DELTA
        add.a EDI, EDI, #DELTA
        sub.a! ECX, ECX, #1 %ib
        jnz movs2 %hint
movs3:  nop %end
.entry 1010101x
        sj REP stos1
        st.o ES:[EDI]{a}, EAX
        add.a EDI, EDI, #DELTA %end
stos1:  or.a! -, ECX, ECX
        jz stos3
stos2:  st.o ES:[EDI]{a}, EAX
        add.a EDI, EDI, #DELTA
        sub.a! ECX, ECX, #1 %ib
        jnz stos2 %hint
stos3:  nop %end
.entry 1010110x
        sj REP lods1
        ld.o EAX, SEG:[ESI]{a}
        add.a ESI, ESI, #DELTA %end
lods1:  or.a! -, ECX, ECX
        jz lods3
lods2:  ld.o EAX, SEG:[ESI]{a}
        add.a ESI, ESI, #DELTA
        sub.a! ECX, ECX, #1 %ib
        jnz lods2 %hint
lods3:  nop %end
.entry 1010011x
        sj REP cmps1
        ld.o T0, SEG:[ESI]{a}
        ld.o T1, ES:[EDI]{a}
        sub.o^ -, T0, T1
        add.a ESI, ESI, #DELTA
        add.a EDI, EDI, #DELTA %end
cmps1:  or.a! -, ECX, ECX
        jz cmps3
cmps2:  ld.o T0, SEG:[ESI]{a}
        ld.o T1, ES:[EDI]{a}
        sub.o^ -, T0, T1
        add.a ESI, ESI, #DELTA
        add.a EDI, EDI, #DELTA
        sub.a! ECX, ECX, #1
        sj REPE cmps4
        jz^ cmps3
        jz cmps3
        nop %ib
        goto cmps2
cmps4:  jnz^ cmps3
        jz cmps3
        nop %ib
        goto cmps2
cmps3:  nop %end
.entry 1010111x
        sj REP scas1
        ld.o T1, ES:[EDI]{a}
        sub.o^ -, EAX, T1
        add.a EDI, EDI, #DELTA %end
scas1:  or.a! -, ECX, ECX
        jz scas3
scas2:  ld.o T1, ES:[EDI]{a}
        sub.o^ -, EAX, T1
        add.a EDI, EDI, #DELTA
        sub.a! ECX, ECX, #1
        sj REPE scas4
        jz^ scas3
        jz scas3
        nop %ib
        goto scas2
scas4:  jnz^ scas3
        jz scas3
        nop %ib
        goto scas2
scas3:  nop %end

; ---- Input and output. T0 port; the I/O map is checked for CPL > IOPL
.entry 1110010x
        mov T0, #IMM
        goto in1
.entry 1110110x
        movzx T0, EDX.w
in1:    sj !IOCHK in2
        call iomap
in2:    in.o EAX, T0 %ser %end
.entry 1110011x
        mov T0, #IMM
        goto out1
.entry 1110111x
        movzx T0, EDX.w
out1:   sj !IOCHK out2
        call iomap
out2:   out.o T0, EAX %ser %end %flush
.entry 0110110x
ins:    movzx T0, EDX.w
        sj !IOCHK ins1
        call iomap
ins1:   sj !REP ins3
        or.a! -, ECX, ECX
        jz ins4
ins2:   probe.o ES:[EDI]{a}
        in.o T1, T0 %ser
        st.o ES:[EDI]{a}, T1
        add.a EDI, EDI, #DELTA
        sub.a! ECX, ECX, #1 %ib
        jnz ins2 %hint
ins4:   nop %end
ins3:   probe.o ES:[EDI]{a}
        in.o T1, T0 %ser
        st.o ES:[EDI]{a}, T1
        add.a EDI, EDI, #DELTA %end
.entry 0110111x
outs:   movzx T0, EDX.w
        sj !IOCHK outs1
        call iomap
outs1:  sj !REP outs3
        or.a! -, ECX, ECX
        jz outs4
outs2:  ld.o T1, SEG:[ESI]{a}
        out.o T0, T1 %ser
        add.a ESI, ESI, #DELTA
        sub.a! ECX, ECX, #1 %ib
        jnz outs2 %hint
outs4:  nop %end
outs3:  ld.o T1, SEG:[ESI]{a}
        out.o T0, T1 %ser
        add.a ESI, ESI, #DELTA %end %flush
; I/O permission bit map of a 386 TSS
iomap:  sj !TSS32 gp0
        ld.w T11, TR:[0x66] %sys
        shr T12, T0, #3
        add T11, T11, T12
        ld.w T12, TR:[T11] %sys
        and T11, T0, #7
        shr T12, T12, T11
        and! -, T12, #1
        jnz gp0
        sj !OP0 iom1
        and! -, T12, #2
        jnz gp0
        sj !OSZ iom1
        and! -, T12, #0xc
        jnz gp0
iom1:   ret
