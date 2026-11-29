; DRTEST.COM: exercises the 386 debug facilities from real mode: an
; instruction breakpoint (DR0), a data write breakpoint (DR1), a data
; read/write breakpoint inside REP MOVSB (DR2), a single-step run (TF), the
; general-detect trap (DR7.GD), and DR6 status. An INT 1 handler records
; DR6 and the return IP of every #DB. Results go to port E9h. The lockstep
; bench compares every step with the trace oracle.
        cpu 386
        org 100h
        xor ax, ax
        mov es, ax
        mov word [es:4], db_handler     ; INT 1 vector -> our handler
        mov [es:6], cs
        ; linear address of code/data: CS*16 + offset
        mov ax, cs
        movzx eax, ax
        shl eax, 4
        mov [base], eax
        ; --- instruction breakpoint at bp_here (DR0, RW=00, LEN=00, L0)
        mov ebx, eax
        add ebx, bp_here
        mov dr0, ebx
        ; --- data write breakpoint on wvar (DR1, RW=01, LEN=11 dword, L1)
        mov ebx, eax
        add ebx, wvar
        mov dr1, ebx
        ; --- read/write breakpoint on buf+5 (DR2, RW=11, LEN=00, L2)
        mov ebx, eax
        add ebx, buf+5
        mov dr2, ebx
        ; DR7: L0 L1 L2 = bits 0,2,4; RW1=01 LEN1=11 -> bits 20-23 = 1101b;
        ; RW2=11 LEN2=00 -> bits 24-27 = 0011b; GE (bit 9) for exact matching
        mov eax, 0315h | (0Dh << 20) | (03h << 24)
        mov dr7, eax
        xor eax, eax
        mov dr6, eax
        nop
bp_here: inc word [count]               ; instruction breakpoint fires here
        mov dword [wvar], 12345678h     ; write breakpoint trap after this
        mov si, buf
        mov di, buf2
        mov cx, 16
        cld
        rep movsb                       ; reads buf+5 -> trap mid-string
        ; --- single step: set TF, run five instructions, clear TF
        pushf
        pop ax
        or ax, 100h
        push ax
        popf
        mov bx, 1
        add bx, bx
        add bx, bx
        nop
        pushf
        pop ax
        and ax, 0FEFFh
        push ax
        popf
        ; --- general detect: set GD, then touch a debug register
        mov eax, dr7
        or eax, 2000h
        mov dr7, eax
        mov eax, dr0                    ; #DB with DR6.BD, GD cleared
        xor eax, eax
        mov dr7, eax
        ; --- report
        mov si, log
        mov cx, [nlog]
        shl cx, 2
        mov dx, 0E9h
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

; INT 1 handler: log DR6 low word and the return IP, clear DR6. An
; instruction breakpoint would refire on return (no RF in a 16-bit frame),
; so the handler disables DR0 once it has hit.
db_handler:
        push bp
        mov bp, sp
        push eax
        push bx
        mov bx, [cs:nlog]
        shl bx, 2
        mov eax, dr6
        mov [cs:log+bx], ax
        mov ax, [bp+2]
        mov [cs:log+bx+2], ax
        inc word [cs:nlog]
        mov eax, dr6
        test al, 1
        jz .keep
        mov eax, dr7
        and al, 0FCh                    ; disable breakpoint 0
        mov dr7, eax
.keep:  xor eax, eax
        mov dr6, eax
        pop bx
        pop eax
        pop bp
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

base:   dd 0
count:  dw 0
wvar:   dd 0
nlog:   dw 0
buf:    db "0123456789ABCDEF"
buf2:   times 16 db 0
log:    times 64 dd 0
