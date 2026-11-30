; V86DBG.COM: 386 debug facilities at CPL 3 and in virtual-8086 mode. Enters
; 32-bit protected mode with its own GDT, IDT and TSS (interrupts off), then:
;  A. ring 3 (IRETD to a DPL 3 code segment): DR0 instruction breakpoint
;     (the ring-0 #DB handler sets RF), DR1 dword write breakpoint, TF
;     single-stepping, MOV from DR7 (#GP, skipped by the handler) and INT 3
;     (DPL 3 gate); INT 20h (DPL 3 gate) returns to ring 0;
;  B. virtual-8086 mode (IRETD with VM = 1, IOPL 3): DR0 instruction
;     breakpoint, DR1 word write breakpoint, DR2 byte read/write breakpoint
;     hit by a read, TF single-stepping (PUSHF/POPF), MOV from DR7 (#GP),
;     INT 3; INT 20h returns to ring 0;
;  C. returns to real mode and prints the log (per event: DR6 low word or
;     a vector tag 0D0Dh/0303h, and the return EIP low word) on port E9h.
; Handlers address their data through SS (SS0), which is valid whatever
; DS was in the interrupted code (zero after a V86 interrupt).
        cpu 386
        org 100h
        bits 16
start:  cli
        mov ax, cs
        mov [rm_cs], ax
        mov [v86_seg], ax
        movzx eax, ax
        shl eax, 4
        mov [base], eax
        mov ebx, eax
        mov di, gdt + 8                 ; 08 code32, 10 data32, 18 code16,
        mov cx, 6                       ; 20 data16, 28 code32 r3, 30 data32 r3
.fixd:  mov [di+2], bx
        ror ebx, 16
        mov [di+4], bl
        mov [di+7], bh
        ror ebx, 16
        add di, 8
        loop .fixd
        mov edx, eax
        add edx, tss0
        mov [gdt+38h+2], dx
        shr edx, 16
        mov [gdt+38h+4], dl
        mov [gdt+38h+7], dh
        mov edx, eax
        add edx, gdt
        mov [gdtr+2], edx
        mov edx, eax
        add edx, idt
        mov [idtr+2], edx
        ; IDT (33 vectors): 1 db32, 3 int3 (DPL 3), 13 gp32, 32 ret0 (DPL 3)
        mov di, idt
        xor si, si
.fidt:  mov ax, fault32
        mov bx, 8E00h
        cmp si, 1
        jne .n1
        mov ax, db32
.n1:    cmp si, 3
        jne .n3
        mov ax, int3h
        mov bx, 0EE00h
.n3:    cmp si, 13
        jne .n13
        mov ax, gp32
.n13:   cmp si, 32
        jne .n32
        mov ax, ret0
        mov bx, 0EE00h
.n32:   mov [di], ax
        mov word [di+2], 08h
        mov [di+4], bx
        mov word [di+6], 0
        add di, 8
        inc si
        cmp si, 33
        jb .fidt
        mov dword [tss0+4], stk0_top    ; ESP0
        mov word [tss0+8], 10h          ; SS0
        mov word [tss0+66h], 68h
        mov [rm_sp], sp
        mov [rm_ss], ss
        lgdt [gdtr]
        lidt [idtr]
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp dword 08h:pm32

        bits 32
pm32:   mov ax, 10h
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov esp, stk0_top
        mov ax, 38h
        ltr ax
        ; ---- A. ring 3
        mov eax, [base]
        add eax, r3bp
        mov dr0, eax
        mov eax, [base]
        add eax, r3var
        mov dr1, eax
        mov eax, 0D00005h               ; L0, L1; RW1=01 LEN1=11
        mov dr7, eax
        xor eax, eax
        mov dr6, eax
        push dword 33h                  ; SS (30h | RPL 3)
        push dword stk3_top
        push dword 2
        push dword 2Bh                  ; CS (28h | RPL 3)
        push dword ring3
        iretd
after3: mov ax, 10h
        mov ds, ax
        mov es, ax
        mov esp, stk0_top
        ; ---- B. virtual-8086 mode
        mov eax, [base]
        add eax, v86bp
        mov dr0, eax
        mov eax, [base]
        add eax, v86var
        mov dr1, eax
        mov eax, [base]
        add eax, v86rvar
        mov dr2, eax
        mov eax, 3500015h               ; L0 L1 L2; RW1=01 LEN1=01; RW2=11 LEN2=00
        mov dr7, eax
        xor eax, eax
        mov dr6, eax
        movzx eax, word [v86_seg]
        push eax                        ; GS
        push eax                        ; FS
        push eax                        ; DS
        push eax                        ; ES
        push eax                        ; SS
        push dword v86stk_top
        push dword 23002h               ; VM, IOPL 3
        push eax                        ; CS
        push dword v86code
        iretd
afterv: mov ax, 10h
        mov ds, ax
        mov es, ax
        mov fs, ax
        mov gs, ax
        mov esp, stk0_top
        xor eax, eax
        mov dr7, eax
        jmp 18h:pm16

ring3:  mov ax, 33h
        mov ds, ax
        mov es, ax
r3bp:   inc dword [count]               ; DR0 fault
        mov dword [r3var], 0A5A5A5A5h   ; DR1 trap
        pushfd
        or dword [esp], 100h
        popfd
        mov ebx, 5
        add ebx, ebx
        pushfd
        and dword [esp], 0FFFFFEFFh
        popfd
        mov eax, dr7                    ; #GP at CPL 3
        int3
        int 20h

; #DB: log DR6 and the return EIP; set RF for an instruction breakpoint
db32:   push eax
        push ebx
        mov ebx, [ss:nlog]
        mov eax, dr6
        mov [ss:log+ebx*4], ax
        mov eax, [esp+8]
        mov [ss:log+ebx*4+2], ax
        inc dword [ss:nlog]
        mov eax, dr6
        test al, 1
        jz .nrf
        or dword [esp+16], 10000h
.nrf:   xor eax, eax
        mov dr6, eax
        pop ebx
        pop eax
        iretd

gp32:   push eax
        push ebx
        mov ebx, [ss:nlog]
        mov word [ss:log+ebx*4], 0D0Dh
        mov eax, [esp+12]               ; return EIP (above the error code)
        mov [ss:log+ebx*4+2], ax
        inc dword [ss:nlog]
        add dword [esp+12], 3           ; skip MOV r32, DR7 (0F 21 F8)
        pop ebx
        pop eax
        add esp, 4
        iretd

int3h:  push eax
        push ebx
        mov ebx, [ss:nlog]
        mov word [ss:log+ebx*4], 0303h
        mov eax, [esp+8]
        mov [ss:log+ebx*4+2], ax
        inc dword [ss:nlog]
        pop ebx
        pop eax
        iretd

; INT 20h from ring 3 or V86: drop the frame and continue in ring 0
ret0:   mov ax, 10h
        mov ds, ax
        cmp byte [phase], 0
        jne .v
        mov byte [phase], 1
        jmp after3
.v:     jmp afterv

fault32: mov ax, 10h
        mov ds, ax
        mov byte [fault], 1
        mov esp, stk0_top
        jmp 18h:pm16

        bits 16
v86code:
v86bp:  inc word [count]                ; DR0 fault
        mov word [v86var], 1234h        ; DR1 trap
        mov al, [v86rvar]               ; DR2 trap (read)
        pushf
        mov bp, sp
        or word [bp], 100h
        popf
        mov bx, 7
        add bx, bx
        pushf
        mov bp, sp
        and word [bp], 0FEFFh
        popf
        mov eax, dr7                    ; #GP in V86 mode
        int3
        int 20h

pm16:   mov ax, 20h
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
        mov fs, ax
        mov gs, ax
        mov ss, [rm_ss]
        mov sp, [rm_sp]
        lidt [rm_idtr]
        sti
        mov dx, 0E9h
        mov al, 'F'
        cmp byte [fault], 0
        je .nf
        out dx, al
.nf:    mov si, log
        mov cx, [nlog]
        shl cx, 2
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

rm_jmp: dw rm
rm_cs:  dw 0
rm_ss:  dw 0
rm_sp:  dw 0
v86_seg: dw 0
rm_idtr: dw 3FFh
        dd 0
base:   dd 0
count:  dd 0
        align 4
r3var:  dd 0
v86var: dw 0
v86rvar: db 5Ah
phase:  db 0
nlog:   dd 0
fault:  db 0
        align 8
gdt:    dq 0
        dw 0FFFFh, 0, 9A00h, 0040h      ; 08 code32
        dw 0FFFFh, 0, 9200h, 0040h      ; 10 data32
        dw 0FFFFh, 0, 9A00h, 0000h      ; 18 code16
        dw 0FFFFh, 0, 9200h, 0000h      ; 20 data16
        dw 0FFFFh, 0, 0FA00h, 0040h     ; 28 code32 DPL 3
        dw 0FFFFh, 0, 0F200h, 0040h     ; 30 data32 DPL 3
        dw 67h, 0, 8900h, 0000h         ; 38 TSS
gdt_end:
gdtr:   dw gdt_end - gdt - 1
        dd 0
idtr:   dw 33*8 - 1
        dd 0
        align 8
idt:    times 33*8 db 0
tss0:   times 104 db 0
log:    times 32 dd 0
        times 256 db 0
stk0_top:
        times 256 db 0
stk3_top:
        times 256 db 0
v86stk_top:
