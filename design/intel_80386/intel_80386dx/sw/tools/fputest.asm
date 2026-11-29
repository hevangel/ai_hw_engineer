; FPUTEST.COM: exercises the x87 from real mode (no checks of its own; the
; lockstep bench compares every step with the trace oracle). Covers loads
; and stores of every format, arithmetic, transcendentals, compares, FXAM,
; constants under each rounding mode, environment and save images, and
; FNSTSW AX. Prints the 8 result bytes through port E9h.
        org 100h
        finit
        mov cx, 4                ; four rounding modes
        xor bx, bx
.rc:    fstcw [cw]
        and word [cw], 0F3FFh
        mov ax, bx
        shl ax, 10
        or [cw], ax
        fldcw [cw]
        fldpi
        fldl2e
        fmulp st1, st0
        fld dword [f32]
        fadd qword [f64]
        fdiv st0, st1
        fsqrt
        fsin
        fld tword [f80]
        fptan
        fpatan
        fyl2x
        fld1
        fscale
        fxtract
        fprem
        fprem1
        frndint
        fistp dword [i32]
        fist word [i16]
        fistp qword [i64]
        fild dword [i32]
        fbstp [bcd]
        fbld [bcd]
        fcom st0
        fnstsw ax
        fxam
        fstp tword [out80]
        fld qword [f64]
        fsincos
        fcompp
        fnstsw ax
        sahf
        inc bx
        loop .rc
        fnstenv [env]
        fldenv [env]
        fld1
        fldz
        fdiv st1, st0           ; zero divide, masked
        fnsave [save]
        frstor [save]
        fld dword [f32]
        fst qword [out64]
        fnclex
        mov si, out64
        mov dx, 0E9h
        mov cx, 8
.p:     lodsb
        aam 16
        call hex
        mov al, ah
        call hex
        loop .p
        mov al, 13
        out dx, al
        mov al, 10
        out dx, al
        mov ax, 4C00h
        int 21h
hex:    and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     out dx, al
        ret
cw:     dw 0
f32:    dd 1.75
f64:    dq 2.718281828459045
f80:    dt 0.3
i16:    dw 0
i32:    dd 0
i64:    dq 0
bcd:    times 10 db 0
out80:  times 10 db 0
out64:  dq 0
env:    times 28 db 0
save:   times 108 db 0
