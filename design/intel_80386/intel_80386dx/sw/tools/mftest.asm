; MFTEST.COM: exception 16 (#MF) from the 80387 ERROR# signal. Checked on a
; 386 whose ERROR# input is wired to the 387 (bench --error-pin) against
; Bochs at CPU level 4 with CR0.NE = 1, which raises #MF at the same
; instructions; the 386 ignores CR0 bit 5 (the bench masks it).
; Real mode, interrupts off; vector 16 is redirected to a logging handler
; that clears the exception (FNCLEX) and returns to the faulting instruction.
;  1. FDIV by zero with ZE unmasked, then FWAIT: #MF at the FWAIT;
;  2. pending error, then FLD1 (a numeric ESC): #MF at the FLD1;
;  3. pending error, then FNSTSW AX, FNSTCW, FNSTENV (control forms, no #MF);
;     FNSTENV also masks all exceptions, which clears ES, so the following
;     FLD m32 runs without #MF;
;  4. pending error, then FNCLEX: no #MF; FWAIT passes;
;  5. pending error, then FNINIT: no #MF;
;  6. invalid operation (FSQRT of -1, IE unmasked) then FADD with prefix 66h
;     and a segment override: #MF at the prefixed instruction.
; The log (vector-16 count and each return IP and status word) goes to E9h.
        cpu 386
        org 100h
        bits 16
start:  cli
        xor ax, ax
        mov es, ax
        mov eax, [es:16*4]
        mov [old16], eax
        mov word [es:16*4], mf_h
        mov [es:16*4+2], cs
        mov eax, cr0
        or al, 20h                      ; NE (ignored by a 386)
        mov cr0, eax
        fninit
        fldcw [cw_ze]
        ; 1
        fld1
        fldz
        fdivp st1, st0
t1:     fwait
        ; 2
        fld1
        fldz
        fdivp st1, st0
t2:     fld1
        ; 3
        fninit
        fldcw [cw_ze]
        fld1
        fldz
        fdivp st1, st0
        fnstsw ax
        mov [sw3], ax
        fnstcw [cw3]
        fnstenv [env3]
t3:     fld dword [one]
        ; 4
        fld1
        fldz
        fdivp st1, st0
        fnclex
        fwait
        ; 5
        fld1
        fldz
        fdivp st1, st0
        fninit
        fwait
        ; 6
        fldcw [cw_ie]
        fld dword [mone]
        fsqrt
t6:     o32 fadd dword [cs:one]
        fninit
        ; restore
        mov eax, cr0
        and al, 0DFh
        mov cr0, eax
        xor ax, ax
        mov es, ax
        mov eax, [old16]
        mov [es:16*4], eax
        sti
        mov dx, 0E9h
        mov al, [n16]
        call hex2
        mov si, log
        mov cx, [nlog]
.p:     jcxz .done
        lodsb
        call hex2
        dec cx
        jmp .p
.done:  mov al, 13
        out dx, al
        mov al, 10
        out dx, al
        mov ax, 4C00h
        int 21h

mf_h:   push ax
        push bx
        push bp
        inc byte [cs:n16]
        mov bx, [cs:nlog]
        mov bp, sp
        mov ax, [bp+6]                  ; return IP
        mov [cs:log+bx], ax
        fnstsw [cs:log+bx+2]
        add word [cs:nlog], 4
        fnclex
        pop bp
        pop bx
        pop ax
        iret

hex2:   push ax
        shr al, 4
        call hex1
        pop ax
hex1:   and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     out dx, al
        ret

old16:  dd 0
cw_ze:  dw 037Bh                        ; ZE unmasked
cw_ie:  dw 037Eh                        ; IE unmasked
one:    dd 1.0
mone:   dd -1.0
sw3:    dw 0
cw3:    dw 0
n16:    db 0
        align 2
nlog:   dw 0
env3:   times 14 db 0
log:    times 64 db 0
