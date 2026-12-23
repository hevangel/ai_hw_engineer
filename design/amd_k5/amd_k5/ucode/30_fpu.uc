; x87 instructions that need more than three ROPs, control and state

; A pending stack fault of FXCH: empty registers become the default NaN
assist: fp mov FT0, -, ST0 %fpi         ; ends here when the exception is unmasked
        fp mov FT1, -, STI %fpi
        fp mov STI, -, FT0
        fp mov ST0, -, FT1 %ffree %end %flush  ; in an assist: both registers valid

.entry dc /0 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp add.f64 ST0, ST0, T0:T1 %fpi %end
.entry dc /1 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp mul.f64 ST0, ST0, T0:T1 %fpi %end
.entry dc /2 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp com.f64 -, ST0, T0:T1 %fpi %end
.entry dc /3 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp com.f64 -, ST0, T0:T1 %fpi %pop %end
.entry dc /4 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp sub.f64 ST0, ST0, T0:T1 %fpi %end
.entry dc /5 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp subr.f64 ST0, ST0, T0:T1 %fpi %end
.entry dc /6 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp div.f64 ST0, ST0, T0:T1 %fpi %end
.entry dc /7 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp divr.f64 ST0, ST0, T0:T1 %fpi %end
.entry da /0 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp add ST0, ST0, FT0 %fpi %end
.entry de /0 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp add ST0, ST0, FT0 %fpi %end
.entry da /1 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp mul ST0, ST0, FT0 %fpi %end
.entry de /1 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp mul ST0, ST0, FT0 %fpi %end
.entry da /2 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp com -, ST0, FT0 %fpi %end
.entry de /2 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp com -, ST0, FT0 %fpi %end
.entry da /3 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp com -, ST0, FT0 %fpi %pop %end
.entry de /3 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp com -, ST0, FT0 %fpi %pop %end
.entry da /4 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp sub ST0, ST0, FT0 %fpi %end
.entry de /4 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp sub ST0, ST0, FT0 %fpi %end
.entry da /5 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp subr ST0, ST0, FT0 %fpi %end
.entry de /5 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp subr ST0, ST0, FT0 %fpi %end
.entry da /6 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp div ST0, ST0, FT0 %fpi %end
.entry de /6 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp div ST0, ST0, FT0 %fpi %end
.entry da /7 mem
        ld.d T0, M %fpi
        fp ild.i32 FT0, -, T0
        fp divr ST0, ST0, FT0 %fpi %end
.entry de /7 mem
        ld.w T0, M %fpi
        fp ild.i16 FT0, -, T0
        fp divr ST0, ST0, FT0 %fpi %end

; ---- Loads
.entry dd /0 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp mov.f64 STN, -, T0:T1 %fpi %push %end
.entry db /5 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        ld.w T3, SEG:[T2+8]{a}
        fp mov.x80 STN, T3, T0:T1 %fpi %push %end
.entry df /5 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        fp ild.i64 STN, -, T0:T1 %fpi %push %end
.entry df /4 mem
        lea T2, M %fpi
        ld.d T0, SEG:[T2]{a} %fpi %al8
        ld.d T1, SEG:[T2+4]{a}
        ld.w T3, SEG:[T2+8]{a}
        fp bld STN, T3, T0:T1 %fpi %push %end
; ---- Stores: the address is checked before the conversion can set flags
.entry d9 /2 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi
        fp sts T0, ST0 %fpi
        st.d SEG:[T2]{a}, T0 %end
.entry d9 /3 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi
        fp sts T0, ST0 %fpi
        st.d SEG:[T2]{a}, T0 %pop %end
.entry dd /2 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi %al8
        probe.d SEG:[T2+4]{a}
        fp std T0:T1, ST0 %fpi
        st.d SEG:[T2]{a}, T0
        st.d SEG:[T2+4]{a}, T1 %end
.entry dd /3 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi %al8
        probe.d SEG:[T2+4]{a}
        fp std T0:T1, ST0 %fpi
        st.d SEG:[T2]{a}, T0
        st.d SEG:[T2+4]{a}, T1 %pop %end
.entry db /7 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi %al8
        probe.d SEG:[T2+4]{a}
        probe.w SEG:[T2+8]{a}
        fp stxm T0:T1, ST0 %fpi
        st.d SEG:[T2]{a}, T0
        st.d SEG:[T2+4]{a}, T1
        fp stxe T3, ST0 %fpi
        st.w SEG:[T2+8]{a}, T3 %pop %end
.entry df /2 mem
        lea T2, M %fpi
        probe.w SEG:[T2]{a} %fpi
        fp ist16 T0, ST0 %fpi
        st.w SEG:[T2]{a}, T0 %end
.entry df /3 mem
        lea T2, M %fpi
        probe.w SEG:[T2]{a} %fpi
        fp ist16 T0, ST0 %fpi
        st.w SEG:[T2]{a}, T0 %pop %end
.entry db /2 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi
        fp ist32 T0, ST0 %fpi
        st.d SEG:[T2]{a}, T0 %end
.entry db /3 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi
        fp ist32 T0, ST0 %fpi
        st.d SEG:[T2]{a}, T0 %pop %end
.entry df /7 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi %al8
        probe.d SEG:[T2+4]{a}
        fp ist64 T0:T1, ST0 %fpi
        st.d SEG:[T2]{a}, T0
        st.d SEG:[T2+4]{a}, T1 %pop %end
.entry df /6 mem
        lea T2, M %fpi
        probe.d SEG:[T2]{a} %fpi %al8
        probe.d SEG:[T2+4]{a}
        probe.w SEG:[T2+8]{a}
        fp bst T0:T1, ST0 %fpi
        st.d SEG:[T2]{a}, T0
        st.d SEG:[T2+4]{a}, T1
        fp bsth T3, ST0
        st.w SEG:[T2+8]{a}, T3 %pop %end

; ---- Constants (ROM index), stack control

.entry d9 /5.0 reg
        fp ldc STN, -, #0 %fpi %push %end
.entry d9 /5.1 reg
        fp ldc STN, -, #1 %fpi %push %end
.entry d9 /5.2 reg
        fp ldc STN, -, #2 %fpi %push %end
.entry d9 /5.3 reg
        fp ldc STN, -, #3 %fpi %push %end
.entry d9 /5.4 reg
        fp ldc STN, -, #4 %fpi %push %end
.entry d9 /5.5 reg
        fp ldc STN, -, #5 %fpi %push %end
.entry d9 /5.6 reg
        fp ldc STN, -, #6 %fpi %push %end
.entry d9 /6.7 reg
        fp mov FT0, -, FT0 %fpi %fincstp %end
.entry d9 /6.6 reg
        fp mov FT0, -, FT0 %fpi %fdecstp %end
.entry dd /0 reg
        fp mov FT0, -, FT0 %fpi %ffree %end
.entry d9 /6.4 reg
        fp xexp FT0, ST0 %fpi
        fp xsig FT1, ST0 %fpi
        fp mov ST0, -, FT0 %fpi
        fp mov STN, -, FT1 %fpi %push %end
; ---- Partial remainders
.entry d9 /7.0 reg
        fp rem ST0, ST0, ST1 %fpi %end
.entry d9 /6.5 reg
        fp rem1 ST0, ST0, ST1 %fpi %end

; ---- Control and status words
.entry d9 /5 mem
        ld.w T0, M %fpn
        wrsr FCW, T0 %end %flush
.entry d9 /7 mem
        rdsr T0, FCW %ser
        lea T1, M
        st.w SEG:[T1]{a}, T0 %end
.entry dd /7 mem
        rdsr T0, FSW %ser
        lea T1, M
        st.w SEG:[T1]{a}, T0 %end
.entry df /4.0 reg
        rdsr T0, FSW %ser
        mov.w EAX, T0 %end
.entry db /4.2 reg
        wrsr FCLR, #0 %ser %end %flush
.entry db /4.3 reg
        call finit
        nop %finit %end %flush
.entry db /4.0 reg
        nop %end
.entry db /4.1 reg
        nop %end
.entry db /4.4 reg
        nop %end
finit:  mov T0, #0x37f
        wrsr FCW, T0 %ser
        wrsr FSW, #0
        wrsr FTW, #0xffff
        wrsr FIP, #0
        wrsr FCS, #0
        wrsr FDP, #0
        wrsr FDS, #0
        wrsr FOP, #0
        ret

; ---- Environment at SEG:T4, which advances past it
fstenv: rdsr T0, FCW %ser
        rdsr T1, FSW
        rdsr T2, FTW
        rdsr T5, FIP
        rdsr T6, FCS
        rdsr T7, FDP
        rdsr T8, FDS
        rdsr T9, FOP
        sj PM fse_p
        shl T6, T6, #4                  ; real format: linear addresses
        add T5, T5, T6
        shl T8, T8, #4
        add T7, T7, T8
        sj OSZ fse_r32
        shr T6, T5, #4
        and T6, T6, #0xf000
        or T6, T6, T9
        shr T8, T7, #4
        and T8, T8, #0xf000
        goto fse_16
fse_r32: shr T6, T5, #4
        and T6, T6, #0xffff000
        or T6, T6, T9
        shr T8, T7, #4
        and T8, T8, #0xffff000
        or T5, T5, #0xffff0000
        or T7, T7, #0xffff0000
        goto fse_32
fse_p:  sj !OSZ fse_16
        shl T9, T9, #16
        or T6, T6, T9
        or T8, T8, #0xffff0000
fse_32: or T0, T0, #0xffff0000
        or T1, T1, #0xffff0000
        or T2, T2, #0xffff0000
        probe.d SEG:[T4+24]{a}
        st.d SEG:[T4]{a}, T0
        st.d SEG:[T4+4]{a}, T1
        st.d SEG:[T4+8]{a}, T2
        st.d SEG:[T4+12]{a}, T5
        st.d SEG:[T4+16]{a}, T6
        st.d SEG:[T4+20]{a}, T7
        st.d SEG:[T4+24]{a}, T8
        add.a T4, T4, #28
        ret
fse_16: probe.w SEG:[T4+12]{a}
        st.w SEG:[T4]{a}, T0
        st.w SEG:[T4+2]{a}, T1
        st.w SEG:[T4+4]{a}, T2
        st.w SEG:[T4+6]{a}, T5
        st.w SEG:[T4+8]{a}, T6
        st.w SEG:[T4+10]{a}, T7
        st.w SEG:[T4+12]{a}, T8
        add.a T4, T4, #14
        ret
fldenv: ld.v T0, SEG:[T4]{a}
        add.a T4, T4, #OSB
        ld.v T1, SEG:[T4]{a}
        add.a T4, T4, #OSB
        ld.v T2, SEG:[T4]{a}
        add.a T4, T4, #OSB
        ld.v T5, SEG:[T4]{a}
        add.a T4, T4, #OSB
        ld.v T6, SEG:[T4]{a}
        add.a T4, T4, #OSB
        ld.v T7, SEG:[T4]{a}
        add.a T4, T4, #OSB
        ld.v T8, SEG:[T4]{a}
        add.a T4, T4, #OSB
        sj PM fle_p
        and T9, T6, #0x7ff
        and T6, T6, #0xffff000
        shl T6, T6, #4
        and T5, T5, #0xffff
        or T5, T5, T6
        and T8, T8, #0xffff000
        shl T8, T8, #4
        and T7, T7, #0xffff
        or T7, T7, T8
        mov T6, #0
        mov T8, #0
        goto fle_1
fle_p:  shr T9, T6, #16
        and T9, T9, #0x7ff
        and T6, T6, #0xffff
        and T8, T8, #0xffff
fle_1:  ret
wrenv:  wrsr FCW, T0
        wrsr FSW, T1
        wrsr FTW, T2
        wrsr FIP, T5
        wrsr FCS, T6
        wrsr FDP, T7
        wrsr FDS, T8
        wrsr FOP, T9
        ret
.entry d9 /6 mem
        lea T4, M
        call fstenv
        rdsr T0, FCW
        or T0, T0, #0x3f
        wrsr FCW, T0 %end %flush
.entry d9 /4 mem
        lea T4, M %fpn
        call fldenv
        call wrenv
        nop %end %flush
.entry dd /6 mem
        lea T4, M
        call fstenv
        fp stxm T0:T1, ST0
        fp stxe T2, ST0
        st.d SEG:[T4+0]{a}, T0
        st.d SEG:[T4+4]{a}, T1
        st.w SEG:[T4+8]{a}, T2
        fp stxm T0:T1, ST1
        fp stxe T2, ST1
        st.d SEG:[T4+10]{a}, T0
        st.d SEG:[T4+14]{a}, T1
        st.w SEG:[T4+18]{a}, T2
        fp stxm T0:T1, ST2
        fp stxe T2, ST2
        st.d SEG:[T4+20]{a}, T0
        st.d SEG:[T4+24]{a}, T1
        st.w SEG:[T4+28]{a}, T2
        fp stxm T0:T1, ST3
        fp stxe T2, ST3
        st.d SEG:[T4+30]{a}, T0
        st.d SEG:[T4+34]{a}, T1
        st.w SEG:[T4+38]{a}, T2
        fp stxm T0:T1, ST4
        fp stxe T2, ST4
        st.d SEG:[T4+40]{a}, T0
        st.d SEG:[T4+44]{a}, T1
        st.w SEG:[T4+48]{a}, T2
        fp stxm T0:T1, ST5
        fp stxe T2, ST5
        st.d SEG:[T4+50]{a}, T0
        st.d SEG:[T4+54]{a}, T1
        st.w SEG:[T4+58]{a}, T2
        fp stxm T0:T1, ST6
        fp stxe T2, ST6
        st.d SEG:[T4+60]{a}, T0
        st.d SEG:[T4+64]{a}, T1
        st.w SEG:[T4+68]{a}, T2
        fp stxm T0:T1, ST7
        fp stxe T2, ST7
        st.d SEG:[T4+70]{a}, T0
        st.d SEG:[T4+74]{a}, T1
        st.w SEG:[T4+78]{a}, T2
        call finit
        nop %finit %end %flush
.entry dd /4 mem
        lea T4, M %fpn
        call fldenv
        ld.w T3, SEG:[T4+78]{a}
        call wrenv
        refst
        ld.d T0, SEG:[T4+0]{a}
        ld.d T1, SEG:[T4+4]{a}
        ld.w T2, SEG:[T4+8]{a}
        fp mov.x80 ST0, T2, T0:T1
        ld.d T0, SEG:[T4+10]{a}
        ld.d T1, SEG:[T4+14]{a}
        ld.w T2, SEG:[T4+18]{a}
        fp mov.x80 ST1, T2, T0:T1
        ld.d T0, SEG:[T4+20]{a}
        ld.d T1, SEG:[T4+24]{a}
        ld.w T2, SEG:[T4+28]{a}
        fp mov.x80 ST2, T2, T0:T1
        ld.d T0, SEG:[T4+30]{a}
        ld.d T1, SEG:[T4+34]{a}
        ld.w T2, SEG:[T4+38]{a}
        fp mov.x80 ST3, T2, T0:T1
        ld.d T0, SEG:[T4+40]{a}
        ld.d T1, SEG:[T4+44]{a}
        ld.w T2, SEG:[T4+48]{a}
        fp mov.x80 ST4, T2, T0:T1
        ld.d T0, SEG:[T4+50]{a}
        ld.d T1, SEG:[T4+54]{a}
        ld.w T2, SEG:[T4+58]{a}
        fp mov.x80 ST5, T2, T0:T1
        ld.d T0, SEG:[T4+60]{a}
        ld.d T1, SEG:[T4+64]{a}
        ld.w T2, SEG:[T4+68]{a}
        fp mov.x80 ST6, T2, T0:T1
        ld.d T0, SEG:[T4+70]{a}
        ld.d T1, SEG:[T4+74]{a}
        ld.w T2, SEG:[T4+78]{a}
        fp mov.x80 ST7, T2, T0:T1
        nop %end %flush
