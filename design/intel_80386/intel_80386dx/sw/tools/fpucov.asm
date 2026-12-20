; FPUCOV.COM: coverage-guided x87 paths (the regions the 2026-12-02 code-
; coverage run left unreached), all with exceptions masked:
;  - the four rounding modes and the three precision controls on FADD, FMUL,
;    FDIV, FSQRT, FRNDINT, FIST and the constants (FLDPI ... FLDL2T);
;  - each exception: invalid (sqrt of a negative, inf - inf, 0/0, SNaN
;    operands, FIST overflow, stack overflow and underflow, FCOM with a NaN),
;    zero divide (x/0, FXTRACT of 0), overflow, underflow, denormal operand
;    (m32, m64, m80) and precision;
;  - integer memory forms (m16, m32, m64) of FILD/FIST/FISTP and the
;    FIADD...FIDIVR/FICOM(P) arithmetic; FSUBR/FDIVR and the popping and
;    ST(i)-destination forms;
;  - FXAM over zero, denormal, normal, infinity, NaN, empty and an unnormal;
;    FUCOM/FUCOMP/FUCOMPP with QNaN and SNaN; FTST, FCHS, FABS, FXCH;
;  - F2XM1, FYL2XP1, FCOS, FSIN/FPTAN of an argument >= 2^63 (C2 set),
;    FPREM/FPREM1 with a large exponent difference (partial remainder),
;    FSCALE, FBSTP of large and negative values, FBLD of a negative;
;  - FDECSTP, FINCSTP, FFREE, FNOP, FSETPM;
;  - stores to m32/m64 that overflow, underflow or convert a NaN.
; Every instruction is compared in lockstep; the program prints the status
; words it collects on port E9h.
        cpu 386
        org 100h
        bits 16
%macro SW 0                             ; record the status word
        fnstsw [di]
        add di, 2
%endmacro
%macro CW 1                             ; load a control word
        mov word [cw], %1
        fldcw [cw]
%endmacro

start:  mov di, sws
        ; ---- rounding and precision
        mov si, cws
.rc:    lodsw
        cmp ax, 0FFFFh
        je .rcdone
        fninit
        mov [cw], ax
        fldcw [cw]
        fld qword [third]
        fadd qword [two5]
        fst qword [out64]
        fmul qword [third]
        fdiv qword [three]
        fsqrt
        fstp tword [out80]
        fld qword [two5]
        frndint
        fstp qword [out64]
        fld qword [mtwo5]
        frndint
        fistp word [out16]
        fld qword [two5]
        fistp dword [out32]
        fldpi
        fldl2t
        fldl2e
        fldlg2
        fldln2
        fstp tword [out80]
        fstp tword [out80]
        fstp tword [out80]
        fstp tword [out80]
        fstp tword [out80]
        SW
        jmp .rc
.rcdone:
        ; ---- invalid
        fninit
        fld qword [mtwo5]
        fsqrt
        SW
        fstp st0
        fnclex
        fld qword [inf]
        fsub qword [inf]
        SW
        fstp st0
        fnclex
        fldz
        fdiv qword [zero]
        SW
        fstp st0
        fnclex
        fld qword [snan]                ; SNaN load: invalid, quietened
        SW
        fadd qword [two5]
        fstp qword [out64]
        fnclex
        fld qword [big]
        fistp word [out16]              ; overflow: integer indefinite
        SW
        fnclex
        fld qword [big]
        fistp dword [out32]
        fnclex
        fld qword [qnan]
        fcom qword [two5]               ; FCOM with a QNaN: invalid
        SW
        fucom st0                       ; FUCOM QNaN: no exception
        SW
        fld qword [snan]
        fnclex
        fucomp st1                      ; FUCOMP SNaN: invalid
        SW
        fld1
        fucompp
        fnclex
        mov cx, 9                       ; stack overflow on the 9th push
.so:    fld1
        loop .so
        SW
        fninit
        fstp st0                        ; stack underflow
        SW
        fadd st0, st3
        SW
        ; ---- zero divide, overflow, underflow, denormal, precision
        fninit
        fld1
        fdiv qword [zero]
        SW
        fninit
        fldz
        fxtract                         ; zero divide
        SW
        fninit
        fld qword [big]
        fmul st0, st0
        fmul st0, st0
        fmul st0, st0
        fmul st0, st0                   ; 1e304^16: overflow in extended
        SW
        fst dword [out32]
        fstp qword [out64]
        fninit
        fld qword [tiny]
        fst dword [out32]               ; underflow to single
        SW
        fmul st0, st0
        SW
        fstp st0
        fninit
        fld dword [den32]               ; denormal operands
        SW
        fld qword [den64]
        SW
        fld tword [den80]
        SW
        faddp st1, st0
        fmulp st1, st0
        fstp tword [out80]
        fninit
        fld1
        fdiv qword [three]              ; precision
        fst dword [out32]
        SW
        fstp st0
        fninit
        fld qword [two5]
        fld1
        fscale                          ; 2.5 scaled by 2^1
        fstp st1
        fld qword [hugeexp]
        fxch
        fscale                          ; overflow
        SW
        fstp tword [out80]
        fchs
        fld1
        fscale                          ; 1 * 2^-big: underflow
        SW
        fninit
        ; ---- integer memory forms
        fild word [i16]
        fild dword [i32]
        fild qword [i64]
        fiadd word [i16]
        fisub dword [i32]
        fisubr word [i16]
        fimul dword [i32]
        fidiv word [i16]
        fidivr dword [i32]
        ficom word [i16]
        SW
        ficomp dword [i32]
        SW
        fistp qword [out80]
        fist word [out16]
        fistp dword [out32]
        fninit
        ; ---- reverse and ST(i) forms
        fld qword [three]
        fld qword [two5]
        fsubr st0, st1
        fdivr st0, st1
        fsubr st1, st0
        fdivr st1, st0
        fsub st1, st0
        fdiv st1, st0
        fsubrp st1, st0
        fld qword [two5]
        fdivrp st1, st0
        fld qword [third]
        fsubp st1, st0
        fld qword [third]
        fdivp st1, st0
        fsubr dword [f32]
        fdivr dword [f32]
        fsubr qword [two5]
        fdivr qword [two5]
        fstp qword [out64]
        ; ---- FXAM classes
        fninit
        fxam                            ; empty
        SW
        fldz
        fxam
        SW
        fld tword [den80]
        fxam
        SW
        fld qword [inf]
        fxam
        SW
        fld qword [qnan]
        fxam
        SW
        fld tword [unnorm]
        fxam
        SW
        fadd st0, st0                   ; unnormal operand: invalid
        SW
        fninit
        fld qword [mtwo5]
        ftst
        SW
        fabs
        fchs
        fld1
        fxch st1
        fxch
        fcompp
        SW
        ; ---- transcendentals and partial results
        fninit
        fld qword [half]
        f2xm1
        fld qword [half]
        fld1
        fyl2xp1
        fld qword [half]
        fcos
        fld qword [two64]
        fsin                            ; |x| >= 2^63: C2 set, ST unchanged
        SW
        fptan
        SW
        fcos
        SW
        fninit
        fld1
        fld qword [two64]
        fprem                           ; large exponent difference: C2
        SW
        fprem
        SW
        fprem1
        SW
        fninit
        fld qword [big]
        fbstp tword [out80]             ; too large: invalid, BCD indefinite
        SW
        fnclex
        fld qword [mtwo5]
        fbstp tword [out80]
        fbld tword [bcdneg]
        fistp dword [out32]
        ; ---- stack control
        fninit
        fld1
        fldz
        ffree st1
        fdecstp
        fincstp
        fincstp
        fnop
        db 0DBh, 0E4h                   ; FSETPM (a no-op on the 387)
        fstp st0
        SW
        ; ---- NaN stores
        fninit
        fld qword [qnan]
        fst dword [out32]
        fistp word [out16]              ; NaN to integer: invalid
        SW
        ; ---- print the status words
        mov si, sws
        mov dx, 0E9h
.p:     cmp si, di
        jae .done
        lodsw
        xchg al, ah
        call hex2
        xchg al, ah
        call hex2
        mov al, ' '
        out dx, al
        jmp .p
.done:  mov al, 13
        out dx, al
        mov al, 10
        out dx, al
        fninit
        mov ax, 4C00h
        int 21h

hex2:   push ax
        shr al, 4
        call hex1
        pop ax
hex1:   push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     out dx, al
        pop ax
        ret

        align 8
; control words: masked, RC 0..3 with PC 64, then PC 24 and PC 53
cws:    dw 037Fh, 077Fh, 0B7Fh, 0F7Fh, 007Fh, 027Fh, 0FFFFh
third:  dq 0.333333333333333333
two5:   dq 2.5
mtwo5:  dq -2.5
three:  dq 3.0
half:   dq 0.5
zero:   dq 0.0
inf:    dq 7FF0000000000000h
qnan:   dq 7FF8000000000001h
snan:   dq 7FF0000000000001h
big:    dq 1.0e304
tiny:   dq 1.0e-300
hugeexp: dq 20000.0
two64:  dq 18446744073709551616.0
den32:  dd 00000123h
den64:  dq 0000000000012345h
den80:  dq 8000000000000000h >> 1
        dw 0000h
unnorm: dq 4000000000000000h            ; integer bit clear, exponent nonzero
        dw 4000h
bcdneg: dq 0000000000123456h
        dw 8000h
f32:    dd 1.5
i16:    dw -1234
i32:    dd 98765
i64:    dq -1234567890123
cw:     dw 0
out16:  dw 0, 0
out32:  dd 0
out64:  dq 0
out80:  times 10 db 0
        align 2
sws:    times 128 dw 0
