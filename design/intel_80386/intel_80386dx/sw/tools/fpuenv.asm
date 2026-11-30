; FPUENV.COM: 80387 environment and state images in all four formats
; (16-/32-bit operand size, real/protected mode). In each mode it executes
; numeric instructions with and without memory operands, stores the
; environment (FNSTENV) and full state (FNSAVE/FRSTOR), then loads an image
; with edited instruction/data pointers and opcode (FLDENV) and stores it
; again. The pointer fields come from the 386 (spec A19), so every image
; the lockstep bench compares checks the CPU-side pointer bookkeeping.
        cpu 386
        org 100h
        bits 16
start:  cli
        mov ax, cs
        movzx eax, ax
        shl eax, 4
        mov [base], eax
        mov ebx, eax
        mov di, gdt + 8                 ; 08 code32, 10 data32, 18 code16, 20 data16
        mov cx, 4
.fixd:  mov [di+2], bx
        ror ebx, 16
        mov [di+4], bl
        mov [di+7], bh
        ror ebx, 16
        add di, 8
        loop .fixd
        mov edx, eax
        add edx, gdt
        mov [gdtr+2], edx
        ; ---- real mode, 16- and 32-bit formats
        mov di, img_r16
        call numeric
        fnstenv [di]
        o32 fnstenv [di+32]
        call edit16
        fldenv [di+64]
        fnstenv [di+96]
        call edit32r
        o32 fldenv [di+128]
        o32 fnstenv [di+160]
        fnsave [sv0]
        frstor [sv0]
        o32 fnsave [sv1]
        o32 frstor [sv1]
        ; ---- 16-bit protected mode
        mov [rm_sp], sp
        mov [rm_ss], ss
        lgdt [gdtr]
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp 18h:pm16
pm16:   mov ax, 20h
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov di, img_p16
        call numeric
        fnstenv [di]
        call edit16
        mov word [di+64+8], 18h         ; FCS
        mov word [di+64+12], 20h        ; FDS
        fldenv [di+64]
        fnstenv [di+96]
        fnsave [sv2]
        frstor [sv2]
        jmp dword 08h:pm32
        ; ---- 32-bit protected mode
        bits 32
pm32:   mov ax, 10h
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov edi, img_p32
        fld dword [fval]
        fmul st0, st0
        fadd dword [fval+4]
        fstp qword [dval]
        fld qword [dval]
        fnstenv [edi]
        o16 fnstenv [edi+32]
        mov dword [edi+64+12], 12345678h ; FIP
        mov dword [edi+64+16], 01D30008h ; opcode 1D3h, FCS 08h
        mov dword [edi+64+20], 9ABCDEF0h ; FDP
        mov dword [edi+64+24], 0FFFF0010h ; FDS 10h
        mov eax, [edi]
        mov [edi+64], eax
        mov eax, [edi+4]
        mov [edi+68], eax
        mov eax, [edi+8]
        mov [edi+72], eax
        fldenv [edi+64]
        fnstenv [edi+96]
        fnsave [sv3]
        frstor [sv3]
        fnop                            ; pointers updated by a register form
        fnstenv [edi+128]
        jmp 18h:pm16b
        bits 16
pm16b:  mov ax, 20h
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov eax, cr0
        and al, 0FEh
        mov cr0, eax
        jmp far [rm_jmp]
rm:     mov ax, cs
        mov ds, ax
        mov es, ax
        mov ss, [rm_ss]
        mov sp, [rm_sp]
        sti
        fninit
        fnstenv [img_end]               ; pointers cleared by FNINIT
        mov ax, 4C00h
        int 21h

; Numeric work in the current mode (16-bit code).
numeric:
        fninit
        fld dword [fval]
        fmul st0, st0
        fadd dword [fval+4]
        fstp qword [dval]
        fld qword [dval]
        fsqrt
        ret
; Copy the 16-bit image at [di] to [di+64] with edited pointer fields.
edit16: push bx
        mov bx, 0
.c:     mov ax, [di+bx]
        mov [di+64+bx], ax
        add bx, 2
        cmp bx, 14
        jb .c
        mov word [di+64+6], 1234h       ; IP (real: IP[15:0])
        mov word [di+64+8], 5677h       ; real: IP[19:16]=5, opcode 677h
        mov word [di+64+10], 9ABCh      ; DP
        mov word [di+64+12], 0D000h     ; real: DP[19:16]=D
        pop bx
        ret
; Same for the 32-bit real-mode image at [di+32] to [di+128].
edit32r: push bx
        mov bx, 0
.c:     mov eax, [di+32+bx]
        mov [di+128+bx], eax
        add bx, 4
        cmp bx, 28
        jb .c
        mov dword [di+128+12], 0FFFF4321h
        mov dword [di+128+16], 0ABCD7155h ; IP[31:16]=BCD7, opcode 155h
        mov dword [di+128+20], 0FFFF8765h
        mov dword [di+128+24], 0F012E000h ; DP[31:16]=012E
        pop bx
        ret

rm_jmp: dw rm
rm_ss:  dw 0
rm_sp:  dw 0
base:   dd 0
        align 4
fval:   dd 1.5, 0.25
dval:   dq 0
        align 8
gdt:    dq 0
        dw 0FFFFh, 0, 9A00h, 0040h
        dw 0FFFFh, 0, 9200h, 0040h
        dw 0FFFFh, 0, 9A00h, 0000h
        dw 0FFFFh, 0, 9200h, 0000h
gdt_end:
gdtr:   dw gdt_end - gdt - 1
        dd 0
        align 16
img_r16: times 192 db 0
img_p16: times 192 db 0
img_p32: times 192 db 0
img_end: times 32 db 0
sv0:    times 112 db 0
sv1:    times 112 db 0
sv2:    times 112 db 0
sv3:    times 112 db 0
