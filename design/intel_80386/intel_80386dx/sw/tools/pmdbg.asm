; PMDBG.COM: 386 debug facilities in 32-bit protected mode. Enters PM with
; its own GDT, IDT and two 386 TSSs (interrupts off), then:
;  1. an instruction breakpoint (DR0): the #DB handler sets RF in the 32-bit
;     EFLAGS image and returns with IRETD, so the instruction then executes;
;  2. a data write breakpoint (DR1, dword) taken as a trap;
;  3. TF single-stepping of three instructions;
;  4. a JMP to a task whose TSS has the T bit set: #DB with BT on entry,
;     then the task jumps back to the first task;
;  5. returns to real mode and prints the #DB log (DR6 low word and the
;     return EIP low word of each #DB) through port E9h.
; The lockstep bench compares every step with the trace oracle.
        cpu 386
        org 100h
        bits 16
start:  cli
        mov ax, cs
        mov [rm_cs], ax
        movzx eax, ax
        shl eax, 4
        mov [base], eax
        ; patch descriptor bases with the linear base of this program
        mov ebx, eax
        mov di, gdt + 8                 ; code32, data32, code16, data16
        mov cx, 4
.fixd:  mov [di+2], bx
        ror ebx, 16
        mov [di+4], bl
        mov [di+7], bh
        ror ebx, 16
        add di, 8
        loop .fixd
        ; TSS descriptors (selectors 28h and 30h)
        mov edx, eax
        add edx, tss0
        mov [gdt+28h+2], dx
        shr edx, 16
        mov [gdt+28h+4], dl
        mov [gdt+28h+7], dh
        mov edx, eax
        add edx, tss1
        mov [gdt+30h+2], dx
        shr edx, 16
        mov [gdt+30h+4], dl
        mov [gdt+30h+7], dh
        ; pseudo-descriptors
        mov edx, eax
        add edx, gdt
        mov [gdtr+2], edx
        mov edx, eax
        add edx, idt
        mov [idtr+2], edx
        ; IDT: vector 1 -> db32, all others -> fault32
        mov di, idt
        mov cx, 32
        xor si, si
.fidt:  mov ax, fault32
        cmp si, 1
        jne .g
        mov ax, db32
.g:     mov [di], ax
        mov word [di+2], 08h
        mov word [di+4], 8E00h          ; 386 interrupt gate, DPL 0
        mov word [di+6], 0
        add di, 8
        inc si
        loop .fidt
        ; task 1: CS=08, SS/DS/ES=10h, EIP=task1, ESP=stk1, T bit set
        mov dword [tss1+20h], task1
        mov dword [tss1+24h], 2         ; EFLAGS
        mov dword [tss1+38h], stk1_top  ; ESP
        mov word [tss1+48h], 10h        ; ES
        mov word [tss1+4Ch], 08h        ; CS
        mov word [tss1+50h], 10h        ; SS
        mov word [tss1+54h], 10h        ; DS
        mov word [tss1+64h], 1          ; T bit
        mov word [tss1+66h], 68h        ; I/O map base beyond the limit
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
        mov ax, 28h
        ltr ax
        ; 1. instruction breakpoint at bp1
        mov eax, [base]
        add eax, bp1
        mov dr0, eax
        mov eax, [base]
        add eax, wvar
        mov dr1, eax
        mov eax, 0D00000h | 5           ; L0, L1; RW1=01 LEN1=11
        mov dr7, eax
        xor eax, eax
        mov dr6, eax
bp1:    inc dword [count]               ; #DB fault, handler sets RF
        mov dword [wvar], 55AA55AAh     ; 2. write breakpoint trap
        ; 3. single step
        pushfd
        or dword [esp], 100h
        popfd
        mov ebx, 3
        add ebx, ebx
        nop
        pushfd
        and dword [esp], 0FFFFFEFFh
        popfd
        xor eax, eax
        mov dr7, eax
        ; 4. task switch to task 1 (T bit)
        jmp 30h:0
back0:  ; resumed here by task 1's jump back to TSS 0; the task switches
        ; set CR0.TS, which DOS does not expect
        clts
        ; 5. return to real mode
        jmp 18h:pm16
task1:  inc dword [count]
        jmp 28h:0                       ; back to task 0 (EIP saved = back0)

db32:   push eax
        push ebx
        mov ebx, [nlog]
        mov eax, dr6
        mov [log+ebx*4], ax
        mov eax, [esp+8]                ; return EIP
        mov [log+ebx*4+2], ax
        inc dword [nlog]
        mov eax, dr6
        test al, 1
        jz .nrf
        or dword [esp+16], 10000h       ; RF in the pushed EFLAGS
.nrf:   xor eax, eax
        mov dr6, eax
        pop ebx
        pop eax
        iretd

fault32: mov byte [fault], 1
        clts
        jmp 18h:pm16

        bits 16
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
rm_idtr: dw 3FFh
        dd 0
base:   dd 0
count:  dd 0
        align 4
wvar:   dd 0
nlog:   dd 0
fault:  db 0
        align 8
gdt:    dq 0
        dw 0FFFFh, 0, 9A00h, 0040h      ; 08: code32, limit FFFFh
        dw 0FFFFh, 0, 9200h, 0040h      ; 10: data32
        dw 0FFFFh, 0, 9A00h, 0000h      ; 18: code16
        dw 0FFFFh, 0, 9200h, 0000h      ; 20: data16
        dw 67h, 0, 8900h, 0000h         ; 28: TSS 0 (available 386 TSS)
        dw 67h, 0, 8900h, 0000h         ; 30: TSS 1
gdt_end:
gdtr:   dw gdt_end - gdt - 1
        dd 0
idtr:   dw 32*8 - 1
        dd 0
        align 8
idt:    times 32*8 db 0
tss0:   times 104 db 0
tss1:   times 104 db 0
log:    times 32 dd 0
        times 256 db 0
stk0_top:
        times 256 db 0
stk1_top:
