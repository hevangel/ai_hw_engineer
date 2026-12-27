; Transcendental functions: table-driven argument reduction, polynomials and
; double-length intermediate results, so that the last rounding dominates the
; error (below 1 unit in the last place). ROPs without %fpi round to nearest
; with 64 bits, an extended exponent range and no exceptions. A value written
; as (h, l) is the unevaluated sum of two registers.
;
; `cls` returns operand classes: 1 zero, 2 infinity, 4 NaN, unsupported or
; empty, 8 denormal, 10h negative, B operand in the next byte, 10000h ST7 in use.
; `flg` rounds to the exponent range and is inexact when A is not zero;
; .c2c clears and .c2s sets C2.

.entry d9 /6.0 reg
; ASSUMPTION A15: outside -1 to +1 the operand is returned.
f2xm1:  fp cls T0, ST0, -
        and! -, T0, #7
        jnz f2_sp
        fp cls -, ST0, - %fpi
        fp stxe T1, ST0
        and T1, T1, #0x7fff
        sub! -, T1, #0x3fff
        jc f2_go
        ja f2_same                      ; the result is undefined outside -1 to 1: ST0 stays
        fp stxm T2:T3, ST0
        shl T3, T3, #1
        or! T2, T2, T3
        jnz f2_same
f2_go:  fp ldc FT0, -, #C_K32
        fp mul FT0, ST0, FT0
        fp rnd FT0, FT0                 ; n = nearest integer of 32x
        fp ist32 T0, FT0
        fp ldc FT1, -, #C_KI32
        fp mul FT1, FT0, FT1
        fp sub FT0, ST0, FT1            ; r = x - n/32
        fp ldc FT1, -, #C_LN2
        fp mul FT2, FT0, FT1            ; y = r ln 2
        fp mull FT3, FT0, FT1
        fp ldc FT1, -, #C_LN2_L
        fp mul FT1, FT0, FT1
        fp add FT3, FT3, FT1
        fp ldc FT1, -, #C_FAC10
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC9
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC8
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC7
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC6
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC5
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC4
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC3
        fp add FT1, FT1, FT0
        fp mul FT1, FT1, FT2
        fp ldc FT0, -, #C_FAC2
        fp add FT1, FT1, FT0
        fp mul FT0, FT2, FT2
        fp mul FT1, FT1, FT0            ; q = e^y - 1 - y
        shl T0, T0, #1
        add T0, T0, #C_E2_32
        fp ldc FT4, -, T0               ; t = 2^(n/32) - 1
        add T0, T0, #1
        fp ldc FT5, -, T0
        fp add FT0, FT2, FT1
        fp mul FT0, FT0, FT4
        fp add FT0, FT0, FT5
        fp add FT0, FT0, FT1
        fp add FT0, FT0, FT3
        fp add FT5, FT4, FT2            ; t + y + (t(y + q) + q)
        fp sub FT6, FT5, FT4
        fp sub FT6, FT2, FT6
        fp add FT1, FT0, FT6
        fp add FT0, FT5, FT1
        fp flg ST0, FT1, FT0 %fpi %end
f2_sp:  and! -, T0, #4
        jnz tr_nan
        and! -, T0, #0x12
        jz f2_same
        and! -, T0, #1
        jnz f2_same
        and! -, T0, #0x10
        jz f2_same
        fp ldc FT0, -, #C_K1            ; 2^-infinity - 1
        fp chs FT0, FT0
        fp mov ST0, -, FT0 %fpi %end
f2_same: fp mov FT0, -, FT0 %fpi %end
tr_nan: fp ldc FT0, -, #C_K1
        fp mul ST0, ST0, FT0 %fpi %end
tr_nan2: fp add ST1, ST0, ST1 %fpi %pop %end

; ---- Logarithms
.entry d9 /6.1 reg
fyl2x:  fp cls T0, ST0, ST1
        and! -, T0, #0x404
        jnz tr_nan2
        and! -, T0, #1
        jnz fy_zero
        and! -, T0, #0x10
        jnz fy_inv
        and! -, T0, #2
        jnz fy_mul
        and! -, T0, #0x300
        jnz fy_one
        fp cls -, ST0, ST1 %fpi
        fp mov FT0, -, ST0
fy_core: fp xexp FT7, FT0       ; x = 2^k m, m from 0.71875 to 1.4375
        fp xsig FT0, FT0
        fp ldc FT5, -, #C_K0
        fp stxm T2:T1, FT0
        sub! -, T1, #0xb8000000
        jc fy_1
        fp ldc FT1, -, #C_KHALF
        fp mul FT0, FT0, FT1
        fp ldc FT1, -, #C_K1
        fp add FT7, FT7, FT1
fy_1:   fp ldc FT1, -, #C_K32
        fp mul FT1, FT0, FT1
        fp ist32 T0, FT1
fy_2:   sub T0, T0, #23
        add T1, T0, T0
        add T0, T0, T1
        add T0, T0, #C_LC_0
        fp ldc FT1, -, T0               ; u = m/c - 1 as (FT0, FT1)
        fp mul FT2, FT0, FT1
        fp mull FT3, FT0, FT1
        fp mul FT5, FT5, FT1
        fp add FT3, FT3, FT5
        fp ldc FT4, -, #C_K1
        fp sub FT2, FT2, FT4
        fp add FT0, FT2, FT3
        fp sub FT4, FT0, FT2
        fp sub FT1, FT3, FT4
fy_3:   fp ldc FT2, -, #C_K2    ; t = u / (2 + u) as (FT2, FT5)
        fp add FT3, FT2, FT0
        fp sub FT4, FT3, FT2
        fp sub FT4, FT0, FT4
        fp div FT2, FT0, FT3
        fp mul FT5, FT2, FT3
        fp mull FT6, FT2, FT3
        fp sub FT5, FT0, FT5
        fp sub FT5, FT5, FT6
        fp mul FT6, FT2, FT4
        fp sub FT5, FT5, FT6
        fp mul FT6, FT2, FT1
        fp sub FT6, FT1, FT6
        fp add FT5, FT5, FT6
        fp div FT5, FT5, FT3
        fp mul FT3, FT2, FT2
        fp ldc FT4, -, #C_INV15
        fp mul FT4, FT4, FT3
        fp ldc FT6, -, #C_INV13
        fp add FT4, FT4, FT6
        fp mul FT4, FT4, FT3
        fp ldc FT6, -, #C_INV11
        fp add FT4, FT4, FT6
        fp mul FT4, FT4, FT3
        fp ldc FT6, -, #C_INV9
        fp add FT4, FT4, FT6
        fp mul FT4, FT4, FT3
        fp ldc FT6, -, #C_INV7
        fp add FT4, FT4, FT6
        fp mul FT4, FT4, FT3
        fp ldc FT6, -, #C_INV5
        fp add FT4, FT4, FT6
        fp mul FT4, FT4, FT3
        fp ldc FT6, -, #C_INV3
        fp add FT4, FT4, FT6
        fp mul FT4, FT4, FT3
        fp mul FT4, FT4, FT2
        fp add FT4, FT4, FT5
        fp add FT5, FT2, FT4
        fp sub FT6, FT5, FT2
        fp sub FT4, FT4, FT6
        fp add FT5, FT5, FT5
        fp add FT4, FT4, FT4
        fp ldc FT2, -, #C_L2E           ; log2(1 + u) as (FT0, FT1)
        fp mul FT0, FT5, FT2
        fp mull FT1, FT5, FT2
        fp mul FT4, FT4, FT2
        fp add FT1, FT1, FT4
        fp ldc FT2, -, #C_L2E_L
        fp mul FT2, FT2, FT5
        fp add FT1, FT1, FT2
        add T0, T0, #1
        fp ldc FT2, -, T0               ; + k + log2(c)
        add T0, T0, #1
        fp ldc FT3, -, T0
        fp add FT4, FT7, FT2
        fp sub FT5, FT4, FT7
        fp sub FT5, FT2, FT5
        fp add FT5, FT5, FT3
        fp add FT6, FT4, FT0
        fp sub FT2, FT6, FT4
        fp sub FT2, FT0, FT2
        fp add FT1, FT1, FT5
        fp add FT1, FT1, FT2
        fp add FT0, FT6, FT1
        fp sub FT2, FT0, FT6
        fp sub FT1, FT1, FT2
        fp cls T0, FT0, -
        and! -, T0, #1                  ; x = 1: a zero with the sign of y
        jnz fy_nil
        fp mul FT2, ST1, FT0            ; times y
        fp mull FT3, ST1, FT0
        fp mul FT4, ST1, FT1
        fp add FT3, FT3, FT4
        fp add FT4, FT2, FT3
        fp sub FT5, FT4, FT2
        fp sub FT5, FT3, FT5
        fp flg ST1, FT5, FT4 %fpi %pop %end
fy_nil: fp mul ST1, ST1, FT0 %fpi %pop %end
fy_zero: fp ldc FT0, -, #C_K0   ; division by zero, or 0 times infinity
        fp chs FT0, FT0
        fp div ST1, ST1, FT0 %fpi %pop %end
fy_inv: fp ldc FT0, -, #C_K1
        fp chs FT0, FT0
        fp sqrt ST1, FT0 %fpi %pop %end
fy_mul: fp mul ST1, ST1, ST0 %fpi %pop %end
fy_one: fp ldc FT0, -, #C_K1    ; y is 0 or infinite: only the sign of the logarithm counts
        fp sub FT0, ST0, FT0
        fp mul ST1, ST1, FT0 %fpi %pop %end
.entry d9 /7.1 reg
fyl2xp1: fp cls T0, ST0, ST1
        and! -, T0, #0x404
        jnz tr_nan2
        and T1, T0, #0x12
        sub! -, T1, #0x12               ; minus infinity
        jz fy_inv
        and! -, T0, #0x303
        jnz fy_mul
        fp cls -, ST0, ST1 %fpi
        fp ldc FT4, -, #C_K1
        fp add FT0, FT4, ST0
        fp stxe T1, ST0
        and T1, T1, #0x7fff
        sub! -, T1, #0x3fff
        jnc fyp_out
        fp sub FT5, FT0, FT4            ; 1 + x as (FT0, FT5)
        fp sub FT5, ST0, FT5
        fp ldc FT7, -, #C_K0
        fp ldc FT1, -, #C_K32
        fp mul FT1, FT0, FT1
        fp ist32 T0, FT1
        sub! -, T0, #32
        jz fyp_1
        sub! -, T0, #23
        jc fy_core                      ; outside the defined range
        sub! -, T0, #46
        ja fy_core
        goto fy_2
fyp_1:  fp mov FT0, -, ST0
        fp ldc FT1, -, #C_K0
        mov T0, #C_LC_9
        goto fy_3
fyp_out: and! -, T0, #0x10
        jnz fy_inv
        goto fy_core

; ---- Sine and cosine. ASSUMPTION A14: arguments are reduced with 192 bits of pi/2.
.entry d9 /7.6 reg
fsin:   fp cls T0, ST0, -
        and! -, T0, #7
        jnz sn_sp
        mov T3, #0
sn_go:  call trigred
        add T0, T0, T3
        and! -, T0, #1
        jz sn_1
        call cosk
        fp mov FT4, -, FT6
        goto sn_2
sn_1:   call sink
sn_2:   and! -, T0, #2
        jz sn_3
        fp chs FT4, FT4
sn_3:   fp ldc FT0, -, #C_K1
        fp flg.c2c ST0, FT0, FT4 %fpi %end
sn_sp:  fp ldc FT0, -, #C_K0
        fp flg.c2c -, FT0, FT0 %fpi
        and! -, T0, #4
        jnz tr_nan
        and! -, T0, #2
        jnz tr_inf
        nop %end
tr_inf: fp sub ST0, ST0, ST0 %fpi %end
.entry d9 /7.7 reg
fcos:   fp cls T0, ST0, -
        and! -, T0, #7
        jnz cs_sp
        mov T3, #1
        goto sn_go
cs_sp:  and! -, T0, #6
        jnz sn_sp
        fp ldc FT0, -, #C_K0
        fp ldc FT1, -, #C_K1
        fp flg.c2c ST0, FT0, FT1 %fpi %end
.entry d9 /7.3 reg
fsincos: fp cls T0, ST0, -
        and! -, T0, #0x10006
        jnz sc_sp
        and! -, T0, #1
        jnz sc_zero
        call trigred
        call cosk
        call sink
        and! -, T0, #1
        jz sc_1
        fp mov FT0, -, FT4              ; exchange sine and cosine
        fp mov FT4, -, FT6
        fp chs FT6, FT0
sc_1:   and! -, T0, #2
        jz sc_2
        fp chs FT4, FT4
        fp chs FT6, FT6
sc_2:   fp ldc FT0, -, #C_K1
        fp flg.c2c ST0, FT0, FT4 %fpi
        fp flg.c2c STN, FT0, FT6 %fpi %push %end
sc_zero: fp ldc FT1, -, #C_K0
        fp flg.c2c -, FT1, FT1 %fpi
        fp ldc FT1, -, #C_K1
        fp mov STN, -, FT1 %fpi %push %end
sc_sp:  fp ldc FT0, -, #C_K0    ; NaN, infinity, empty or full stack
        fp flg.c2c -, FT0, FT0 %fpi
        fp ldc FT0, -, #C_K1
        and! -, T0, #0x10004
        jnz sc_3
        fp sub ST0, ST0, ST0 %fpi
        goto sc_4
sc_3:   fp mul ST0, ST0, FT0 %fpi
sc_4:   fp mov STN, -, ST0 %fpi %push %end
.entry d9 /6.2 reg
fptan:  fp cls T0, ST0, -
        and! -, T0, #0x10006
        jnz sc_sp
        and! -, T0, #1
        jnz sc_zero
        call trigred
        call cosk
        call sink
        and! -, T0, #1
        jz pt_1
        fp mov FT0, -, FT4              ; -cos / sin
        fp mov FT1, -, FT5
        fp chs FT4, FT6
        fp chs FT5, FT7
        fp mov FT6, -, FT0
        fp mov FT7, -, FT1
pt_1:   fp div FT0, FT4, FT6
        fp mul FT1, FT0, FT6
        fp mull FT2, FT0, FT6
        fp sub FT1, FT4, FT1
        fp sub FT1, FT1, FT2
        fp add FT1, FT1, FT5
        fp mul FT2, FT0, FT7
        fp sub FT1, FT1, FT2
        fp div FT1, FT1, FT6
        fp add FT0, FT0, FT1
        fp ldc FT1, -, #C_K1
        fp flg.c2c ST0, FT1, FT0 %fpi
        fp mov STN, -, FT1 %fpi %push %end
        ; r = ST0 - k pi/2 as (FT0, FT1), k in T0. Arguments from 2^63 on set C2.
trigred: fp stxe T1, ST0
        and T1, T1, #0x7fff
        sub! -, T1, #0x403e
        jnc tr_big
        fp cls -, ST0, - %fpi
        fp ldc FT2, -, #C_TWOPI
        fp mul FT2, ST0, FT2
        fp rnd FT2, FT2
        fp ist64 T0:T1, FT2
        fp ldc FT3, -, #C_PIO2_0
        fp mul FT4, FT2, FT3
        fp mull FT5, FT2, FT3
        fp sub FT4, ST0, FT4
        fp ldc FT3, -, #C_PIO2_1
        fp mul FT6, FT2, FT3
        fp mull FT7, FT2, FT3
        fp ldc FT3, -, #C_PIO2_2
        fp mul FT3, FT2, FT3
        fp add FT7, FT7, FT3
        fp sub FT0, FT4, FT5
        fp sub FT1, FT4, FT0
        fp sub FT1, FT1, FT5
        fp sub FT4, FT0, FT6
        fp sub FT5, FT4, FT0
        fp sub FT3, FT4, FT5
        fp sub FT3, FT0, FT3
        fp add FT5, FT6, FT5
        fp sub FT3, FT3, FT5
        fp add FT1, FT1, FT3
        fp sub FT1, FT1, FT7
        fp add FT0, FT4, FT1
        fp sub FT5, FT0, FT4
        fp sub FT1, FT1, FT5
        ret
tr_big: fp flg.c2s -, -, - %fpi %end
        ; cos(FT0, FT1) as (FT6, FT7)
cosk:   fp mul FT2, FT0, FT0
        fp mull FT3, FT0, FT0
        fp ldc FT6, -, #C_FAC20
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC18
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC16
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC14
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC12
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC10
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC8
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC6
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp ldc FT7, -, #C_FAC4
        fp sub FT6, FT7, FT6
        fp mul FT6, FT6, FT2
        fp mul FT6, FT6, FT2
        fp mul FT4, FT0, FT1
        fp sub FT6, FT6, FT4
        fp ldc FT5, -, #C_KHALF
        fp mul FT3, FT3, FT5
        fp sub FT6, FT6, FT3
        fp mul FT2, FT2, FT5
        fp ldc FT5, -, #C_K1
        fp sub FT3, FT5, FT2
        fp sub FT4, FT5, FT3
        fp sub FT4, FT4, FT2
        fp add FT4, FT4, FT6
        fp add FT6, FT3, FT4
        fp sub FT7, FT6, FT3
        fp sub FT7, FT4, FT7
        ret
        ; sin(FT0, FT1) as (FT4, FT5); keeps FT6 and FT7
sink:   fp mul FT2, FT0, FT0
        fp ldc FT4, -, #C_FAC21
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC19
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC17
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC15
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC13
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC11
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC9
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC7
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC5
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_FAC3
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp mul FT4, FT4, FT0
        fp ldc FT3, -, #C_KHALF
        fp mul FT2, FT2, FT3
        fp ldc FT3, -, #C_K1
        fp sub FT2, FT3, FT2
        fp mul FT2, FT2, FT1
        fp sub FT2, FT2, FT4
        fp add FT4, FT0, FT2
        fp sub FT5, FT4, FT0
        fp sub FT5, FT2, FT5
        ret

; ---- Arctangent of ST1 / ST0
.entry d9 /6.3 reg
fpatan: fp cls T0, ST0, ST1
        and! -, T0, #0x404
        jnz tr_nan2
        fp cls -, ST0, ST1 %fpi
        fp abs FT0, ST1                 ; a = |y|, b = |x|
        fp abs FT1, ST0
        and! -, T0, #0x303
        jz at_go
        fp ldc FT2, -, #C_K1            ; zeros and infinities become simple ratios
        fp ldc FT3, -, #C_K0
        and! -, T0, #0x202
        jz at_z
        fp mov FT0, -, FT3
        fp mov FT1, -, FT3
        and! -, T0, #0x200
        jz at_x
        fp mov FT0, -, FT2
at_x:   and! -, T0, #2
        jz at_go
        fp mov FT1, -, FT2
        goto at_go
at_z:   and T1, T0, #0x101
        sub! -, T1, #0x101
        jnz at_go
        fp mov FT1, -, FT2
at_go:  mov T1, #0
        fp stxe T2, FT0
        fp stxe T3, FT1
        sub! -, T2, T3
        jc at_1
        ja at_sw
        fp stxm T4:T5, FT0
        fp stxm T6:T7, FT1
        sub! -, T5, T7
        jc at_1
        ja at_sw
        sub! -, T4, T6
        jbe at_1
at_sw:  mov T1, #1              ; pi/2 - atan(x / y)
        fp mov FT2, -, FT0
        fp mov FT0, -, FT1
        fp mov FT1, -, FT2
at_1:   fp div FT2, FT0, FT1
        fp ldc FT3, -, #C_K32
        fp mul FT2, FT2, FT3
        fp ist32 T2, FT2
        fp ild.i32 FT3, -, T2
        fp ldc FT4, -, #C_KI32
        fp mul FT3, FT3, FT4            ; c = n/32
        fp mul FT4, FT3, FT1            ; (a - cb) / (b + ca)
        fp mull FT5, FT3, FT1
        fp mul FT6, FT3, FT0
        fp mull FT7, FT3, FT0
        fp sub FT0, FT0, FT4
        fp add FT2, FT1, FT6
        fp sub FT3, FT2, FT1
        fp sub FT3, FT6, FT3
        fp add FT3, FT3, FT7
        fp sub FT6, FT0, FT5
        fp div FT1, FT6, FT2            ; t
        fp mul FT6, FT1, FT2
        fp mull FT7, FT1, FT2
        fp sub FT6, FT0, FT6
        fp sub FT6, FT6, FT5
        fp sub FT6, FT6, FT7
        fp mul FT7, FT1, FT3
        fp sub FT6, FT6, FT7
        fp div FT6, FT6, FT2
        fp mul FT2, FT1, FT1
        fp ldc FT4, -, #C_INV15
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_INV13
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_INV11
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_INV9
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_INV7
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_INV5
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp ldc FT3, -, #C_INV3
        fp sub FT4, FT3, FT4
        fp mul FT4, FT4, FT2
        fp mul FT4, FT4, FT1
        fp sub FT4, FT6, FT4            ; atan t = t + FT4
        shl T2, T2, #1
        add T2, T2, #C_AT_0
        fp ldc FT2, -, T2
        add T2, T2, #1
        fp ldc FT3, -, T2
        fp add FT5, FT2, FT1            ; + atan c, as (FT0, FT1)
        fp sub FT6, FT5, FT2
        fp sub FT6, FT1, FT6
        fp add FT4, FT4, FT3
        fp add FT4, FT4, FT6
        fp add FT0, FT5, FT4
        fp sub FT1, FT0, FT5
        fp sub FT1, FT4, FT1
        fp ldc FT2, -, #C_PIO2_0
        fp ldc FT3, -, #C_PIO2_1
        and! -, T1, #1
        jnz at_2
        and! -, T0, #0x10
        jz at_4                         ; first octant
        fp add FT2, FT2, FT2            ; pi - atan
        fp add FT3, FT3, FT3
        goto at_3
at_2:   and! -, T0, #0x10
        jnz at_5
at_3:   fp chs FT0, FT0
        fp chs FT1, FT1
at_5:   fp add FT4, FT2, FT0
        fp sub FT5, FT4, FT2
        fp sub FT5, FT0, FT5
        fp add FT5, FT5, FT1
        fp add FT5, FT5, FT3
        fp add FT0, FT4, FT5
at_4:   and! -, T0, #0x1000
        jz at_6
        fp chs FT0, FT0
at_6:   fp ldc FT1, -, #C_K1
        fp flg ST1, FT1, FT0 %fpi %pop %end
