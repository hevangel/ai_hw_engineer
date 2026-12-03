; PMPATHS.COM: protected-mode paths no other traced program reaches. Enters
; 32-bit protected mode with its own GDT, IDT and TSS (interrupts off), then:
;  A. ring 3 (IRETD to a DPL 3 code segment):
;     - CALL through a 386 call gate (DPL 3) with a dword count of 2 to a
;       ring-0 32-bit handler; parameters are copied to the ring-0 stack,
;       RETF 8 returns across levels and releases them on both stacks;
;     - the same through a 286 call gate with a word count of 3 to a
;       ring-0 16-bit handler (16-bit frame, O16 RETF 6);
;     - CALL to a conforming DPL 0 code segment (CPL stays 3);
;     - INT 20h (DPL 3 gate) returns to ring 0;
;  B. expand-down data segments (32-bit B = 1 and 16-bit B = 0): accesses
;     above the limit succeed, below it and past the upper bound raise
;     #GP(0); a 16-bit expand-down stack segment raises #SS(0) on a push
;     below the limit;
;  C. 286 TSS (type 1): CALL to the 286 task, IRET back to the 386 task
;     (nested task, back link), a second CALL resumes the saved 286 state,
;     then INT 21h through a task gate to the same task;
;  D. double fault: the #GP gate is marked not present, so a #GP raises
;     #NP(IDT 13) during its delivery, which becomes #DF(0);
;  E. returns to real mode and prints the log (one hex word per event) on
;     port E9h.
; Fault handlers log (vector, error code, EIP) and resume at [resume].
        cpu 386
        org 100h
        bits 16
start:  cli
        mov ax, cs
        mov [rm_cs], ax
        movzx eax, ax
        shl eax, 4
        mov [base], eax
        mov ebx, eax
        mov di, gdt + 8                 ; 08..30 and 50..60: segments
        mov cx, 6
        call fixd
        mov di, gdt + 50h
        mov cx, 3
        call fixd
        mov di, gdt + 38h               ; 386 TSS
        mov edx, eax
        add edx, tss0
        call fixb
        mov di, gdt + 68h               ; 286 TSS
        mov edx, eax
        add edx, tss2
        call fixb
        mov edx, eax
        add edx, gdt
        mov [gdtr+2], edx
        mov edx, eax
        add edx, idt
        mov [idtr+2], edx
        ; IDT (34 vectors): default abort; 8/11/12/13 logged faults;
        ; 32 ret0 (DPL 3); 33 task gate to the 286 TSS
        mov di, idt
        xor si, si
.fidt:  mov ax, fault32
        cmp si, 8
        jne .n8
        mov ax, f08
.n8:    cmp si, 11
        jne .n11
        mov ax, f11
.n11:   cmp si, 12
        jne .n12
        mov ax, f12
.n12:   cmp si, 13
        jne .n13
        mov ax, f13
.n13:   mov bx, 8E00h
        cmp si, 32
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
        mov dword [di], 680000h         ; 33: task gate, TSS selector 68h
        mov dword [di+4], 8500h
        mov dword [tss0+4], stk0_top    ; ESP0
        mov word [tss0+8], 10h          ; SS0
        mov word [tss0+66h], 68h
        mov word [tss2+0Eh], task286    ; IP
        mov word [tss2+10h], 2          ; FLAGS
        mov word [tss2+18h], stk2_top   ; SP
        mov word [tss2+22h], 20h        ; ES
        mov word [tss2+24h], 18h        ; CS
        mov word [tss2+26h], 20h        ; SS
        mov word [tss2+28h], 20h        ; DS
        mov [rm_sp], sp
        mov [rm_ss], ss
        lgdt [gdtr]
        lidt [idtr]
        mov eax, cr0
        or al, 1
        mov cr0, eax
        jmp dword 08h:pm32

; base (ebx) into CX descriptors at DI
fixd:   mov [di+2], bx
        ror ebx, 16
        mov [di+4], bl
        mov [di+7], bh
        ror ebx, 16
        add di, 8
        loop fixd
        ret
; base (edx) into the descriptor at DI
fixb:   mov [di+2], dx
        shr edx, 16
        mov [di+4], dl
        mov [di+7], dh
        ret

        bits 32
pm32:   mov ax, 10h
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov esp, stk0_top
        mov ax, 38h
        ltr ax
        ; ---- A. ring 3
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
        ; ---- B. expand-down segments
        mov ax, 58h                     ; 32-bit, limit 0FFFh
        mov es, ax
        mov dword [es:2000h], 0C0DE0001h
        mov eax, [es:2000h]
        call putw
        mov eax, [es:0FFFFFFFCh]        ; top of the 4 GB bound
        mov dword [resume], .b1
        mov eax, [es:800h]              ; below the limit: #GP(0)
        jmp abort
.b1:    mov dword [resume], .b2
        mov eax, [es:0FFFh]             ; at the limit: #GP(0)
        jmp abort
.b2:    mov ax, 60h                     ; 16-bit, limit 0FFFh
        mov fs, ax
        mov ax, [fs:0FFFEh]
        mov ax, [fs:1000h]
        mov dword [resume], .b3
        mov eax, [fs:0FFFEh]            ; past the 64 KB bound: #GP(0)
        jmp abort
.b3:    mov dword [resume], .b4
        mov ax, [fs:0FFEh]              ; below the limit: #GP(0)
        jmp abort
.b4:    mov dword [resume], .b5
        mov ax, 60h                     ; 16-bit expand-down stack
        mov ss, ax
        mov esp, 0AB001004h             ; B = 0: SP is used
        push ax                         ; SP 1002h
        push ax                         ; SP 1000h
        push ax                         ; SP 0FFEh: #SS(0)
        jmp abort
        ; ---- C. 286 TSS
.b5:    mov word [stage], 1
        call 68h:0                      ; to the 286 task
        mov ax, 0C1C1h
        call putw
        call 68h:0                      ; resumes after its IRET
        mov ax, 0C2C2h
        call putw
        int 21h                         ; task gate
        mov ax, 0C3C3h
        call putw
        str ax
        call putw
        ; ---- D. double fault
        and byte [idt+13*8+5], 7Fh      ; #GP gate not present
        mov dword [resume], .d1
        mov ax, 0FFF8h                  ; beyond the GDT limit: #GP
        mov ds, ax
        jmp abort
.d1:    or byte [idt+13*8+5], 80h
        mov dword [resume], .d2
        mov ax, 0FFF8h                  ; the same with the gate present
        mov ds, ax
        jmp abort
.d2:    jmp 18h:pm16

abort:  mov byte [fault], 1
        jmp 18h:pm16

; log AX (ring 0, any DS)
putw:   push ebx
        mov ebx, [ss:nlog]
        mov [ss:log+ebx*2], ax
        inc dword [ss:nlog]
        pop ebx
        ret

ring3:  mov ax, 33h
        mov ds, ax
        mov es, ax
        push dword 11111111h
        push dword 22222222h
        call 43h:0                      ; 386 call gate, 2 dwords
        mov eax, esp
        call putw3
        push word 3333h
        push word 4444h
        push word 5555h
        call 4Bh:0                      ; 286 call gate, 3 words
        mov eax, esp
        call putw3
        call 53h:confn                  ; conforming DPL 0 code
        mov ax, cs
        call putw3
        int 20h

; log AX at CPL 3 (DS = 33h)
putw3:  push ebx
        mov ebx, [nlog]
        mov [log+ebx*2], ax
        inc dword [nlog]
        pop ebx
        ret

; 386 call gate target (ring 0): EIP, CS, p2, p1, ESP, SS
cg32:   mov eax, [esp+4]
        call putw
        mov eax, [esp+8]
        call putw
        mov eax, [esp+12]
        call putw
        mov eax, [esp+16]
        call putw
        mov eax, [esp+20]
        call putw
        mov ax, ss
        call putw
        retf 8

; conforming target: runs at CPL 3 with CS = 53h
confn:  mov ax, cs
        call putw3
        mov ax, ss
        call putw3
        retf

; INT 20h from ring 3: drop the frame and continue in ring 0
ret0:   mov ax, 10h
        mov ds, ax
        jmp after3

; logged faults: vector, error code, EIP; then resume
f08:    push dword 8
        jmp fcom
f11:    push dword 11
        jmp fcom
f12:    push dword 12
        jmp fcom
f13:    push dword 13
fcom:   mov ax, 10h
        mov ds, ax
        mov es, ax
        mov eax, [esp]
        call putw
        mov eax, [esp+4]
        call putw
        mov eax, [esp+8]
        call putw
        mov ax, 10h
        mov ss, ax
        mov esp, stk0_top
        jmp dword [resume]

fault32: mov ax, 10h
        mov ds, ax
        mov byte [fault], 1
        mov esp, stk0_top
        jmp 18h:pm16

        bits 16
; 286 call gate target (ring 0, 16-bit): IP, CS, p3, p2, p1, SP, SS
cg16:   mov bp, sp
        mov ax, [bp+2]
        call putw16
        mov ax, [bp+4]
        call putw16
        mov ax, [bp+6]
        call putw16
        mov ax, [bp+8]
        call putw16
        mov ax, [bp+12]
        call putw16
        o16 retf 6

; the 286 task (CPL 0, 16-bit): three entries, IRET back each time
task286:
        mov ax, 0A001h
        call putw16
        pushf
        pop ax
        call putw16                     ; NT set
        iret
        mov ax, 0A002h
        call putw16
        str ax
        call putw16
        iret
        mov ax, 0A003h
        call putw16
        mov ax, [tss2]                  ; back link
        call putw16
        iret

putw16: push bx
        mov bx, [nlog]
        add bx, bx
        mov [log+bx], ax
        inc word [nlog]
        pop bx
        ret

pm16:   mov ax, 20h
        mov ds, ax
        mov es, ax
        mov fs, ax
        mov gs, ax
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
.p:     jcxz .done
        lodsw
        xchg al, ah
        call hex2
        xchg al, ah
        call hex2
        mov al, ' '
        out dx, al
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
hex1:   push ax
        and al, 0Fh
        add al, '0'
        cmp al, '9'
        jbe .o
        add al, 7
.o:     out dx, al
        pop ax
        ret

rm_jmp: dw rm
rm_cs:  dw 0
rm_ss:  dw 0
rm_sp:  dw 0
rm_idtr: dw 3FFh
        dd 0
base:   dd 0
resume: dd 0
stage:  dw 0
        align 4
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
        dw 67h, 0, 8900h, 0000h         ; 38 386 TSS
        dw cg32, 08h, 0EC02h, 0         ; 40 386 call gate, DPL 3, 2 dwords
        dw cg16, 18h, 0E403h, 0         ; 48 286 call gate, DPL 3, 3 words
        dw 0FFFFh, 0, 9E00h, 0040h      ; 50 code32 conforming DPL 0
        dw 0FFFh, 0, 9600h, 0040h       ; 58 data32 expand-down, limit 0FFFh
        dw 0FFFh, 0, 9600h, 0000h       ; 60 data16 expand-down, limit 0FFFh
        dw 2Bh, 0, 8100h, 0000h         ; 68 286 TSS
gdt_end:
gdtr:   dw gdt_end - gdt - 1
        dd 0
idtr:   dw 34*8 - 1
        dd 0
        align 8
idt:    times 34*8 db 0
tss0:   times 104 db 0
tss2:   times 44 db 0
        align 4
log:    times 96 dw 0
        times 256 db 0
stk0_top:
        times 256 db 0
stk3_top:
        times 256 db 0
stk2_top:
