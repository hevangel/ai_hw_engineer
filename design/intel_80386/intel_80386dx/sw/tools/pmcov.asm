; PMCOV.COM: coverage-guided protected-mode paths (the regions the 2026-12-02
; code-coverage run left unreached). Enters 32-bit protected mode with its own
; GDT, LDT, IDT and TSSs (interrupts off), then at ring 0:
;  F. system instructions with memory operands: SGDT/SIDT (O32 and O16),
;     SLDT/STR/LLDT/LTR, LTR of a busy TSS (#GP), VERR/VERW, LAR/LSL,
;     SMSW/LMSW; MOV to and from CR2 and CR3; DR7.GD (#DB, DR6.BD);
;     ENTER with nesting levels 1 and 3 (O32) and 2 (O16); BOUND in and out
;     of range (#BR, O32 and O16); INTO with OF clear and set (#OF); WAIT
;     and an escape with CR0.MP/TS (#NM) and CR0.EM (#NM);
;  G. INT 40h beyond the IDT limit (#GP(202h));
;  H. segment-register loads that fault: not-present data (#NP), not-present
;     stack (#SS), null SS, code into SS, a TSS into DS, a DPL 0 segment with
;     RPL 3, execute-only code into ES, LDS of a not-present segment, an LDT
;     selector past the LDT limit (#GP); valid LDT loads; CALL to
;     not-present code (#NP); CALL and JMP through a DPL 0 call gate;
;  I. ring 3 in a 16-bit code segment entered by O16 IRET; INT 22h through a
;     286 interrupt gate (inner level, 16-bit frame) and a 16-bit IRET back
;     to ring 3; INT 20h returns to ring 0;
;  J. JMP to a TSS whose limit is below 67h (#TS before the switch), then JMP
;     to a TSS whose DS selector is past the GDT limit (#TS in the new task);
;  then returns to real mode and prints the log (hex words) on port E9h.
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
        mov di, gdt + 08h               ; 08..30: segments
        mov cx, 6
        call fixd
        mov ebx, eax
        mov di, gdt + 48h               ; 48..68: segments
        mov cx, 5
        call fixd
        mov ebx, eax
        mov di, ldt                     ; LDT entries 0 and 1
        mov cx, 2
        call fixd
        mov edx, eax
        add edx, tss0
        mov di, gdt + 38h
        call fixb
        mov edx, eax
        add edx, ldt
        mov di, gdt + 70h
        call fixb
        mov edx, eax
        add edx, tssb
        mov di, gdt + 78h
        call fixb
        mov edx, eax
        add edx, tssc
        mov di, gdt + 80h
        call fixb
        mov edx, eax
        add edx, tssb
        mov di, gdt + 88h
        call fixb
        mov edx, eax
        add edx, gdt
        mov [gdtr+2], edx
        mov edx, eax
        add edx, idt
        mov [idtr+2], edx
        ; IDT: 35 gates from the table
        mov si, idtab
        mov di, idt
        mov cx, 35
.fidt:  lodsw
        mov [di], ax
        lodsw
        mov [di+2], ax
        lodsw
        mov [di+4], ax
        mov word [di+6], 0
        add di, 8
        loop .fidt
        mov dword [tss0+4], stk0_top    ; ESP0, SS0
        mov word [tss0+8], 10h
        mov word [tss0+66h], 68h
        mov dword [tssb+4], stk0_top
        mov word [tssb+8], 10h
        mov word [tssb+66h], 68h
        mov dword [tssc+20h], tsk_c     ; EIP
        mov dword [tssc+24h], 2         ; EFLAGS
        mov dword [tssc+38h], stkc_top  ; ESP
        mov word [tssc+48h], 10h        ; ES
        mov word [tssc+4Ch], 08h        ; CS
        mov word [tssc+50h], 10h        ; SS
        mov word [tssc+54h], 0FFF8h     ; DS: past the GDT limit
        mov word [tssc+66h], 68h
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
%macro EXPECT 1                         ; the next instruction faults
        mov dword [resume], %1
%endmacro

pm32:   mov ax, 10h
        mov ds, ax
        mov es, ax
        mov ss, ax
        mov esp, stk0_top
        mov ax, 38h
        ltr ax
        ; ---- F. system instructions
        sgdt [scr]
        o16 sgdt [scr+8]
        sidt [scr+16]
        o16 sidt [scr+24]
        mov esi, scr
        mov ecx, 16
.f1:    lodsw
        call putw
        loop .f1
        sldt [scr]                      ; LDTR = 0
        str [scr+2]
        mov word [scr+4], 70h
        lldt [scr+4]
        sldt [scr+6]
        sldt ax
        call putw
        mov ax, [scr]
        call putw
        mov ax, [scr+2]
        call putw
        mov ax, [scr+6]
        call putw
        mov ax, 0Ch                     ; LDT entry 1
        mov fs, ax
        mov eax, [fs:scr+4]
        call putw
        mov ax, 04h                     ; LDT entry 0
        mov gs, ax
        EXPECT .f2
        mov ax, 14h                     ; LDT entry 2: past the LDT limit
        mov gs, ax
        jmp abort
.f2:    mov word [scr+8], 38h
        EXPECT .f3
        ltr [scr+8]                     ; busy: #GP(38h)
        jmp abort
.f3:    mov word [scr+8], 78h
        ltr [scr+8]
        str ax
        call putw
        mov word [scr], 10h             ; data
        mov word [scr+2], 08h           ; code (readable)
        mov word [scr+4], 60h           ; execute-only code
        mov word [scr+6], 0FFF8h        ; past the GDT limit
        mov word [scr+8], 0             ; null
        mov word [scr+10], 2Bh          ; DPL 3 code
        xor esi, esi
.f4:    verr [scr+esi*2]
        setz al
        call putw
        verw [scr+esi*2]
        setz al
        call putw
        lar eax, [scr+esi*2]
        setz bl
        call putw
        mov al, bl
        call putw
        lsl eax, [scr+esi*2]
        call putw
        inc esi
        cmp esi, 6
        jb .f4
        smsw [scr]
        mov ax, [scr]
        call putw
        lmsw [scr]
        mov eax, 12345678h
        mov cr2, eax
        mov ebx, cr2
        mov eax, ebx
        call putw
        shr eax, 16
        call putw
        mov eax, cr3
        mov ebx, eax
        mov eax, 5000h                  ; paging is off
        mov cr3, eax
        mov eax, cr3
        call putw
        mov cr3, ebx
        ; DR7.GD: the next debug-register access faults with DR6.BD
        mov eax, 2000h
        mov dr7, eax
        EXPECT .f5
        mov eax, dr0
        jmp abort
.f5:    mov eax, dr6
        call putw
        shr eax, 16
        call putw
        mov eax, dr7
        call putw
        xor eax, eax
        mov dr6, eax
        ; ENTER with nesting
        mov ebp, esp
        mov dword [esp-4], 0AAAA0001h
        mov dword [esp-8], 0AAAA0002h
        enter 16, 1
        mov eax, ebp
        call putw
        mov eax, esp
        call putw
        leave
        mov ebp, esp
        sub ebp, 8
        mov dword [ebp-4], 0BBBB0001h
        mov dword [ebp-8], 0BBBB0002h
        enter 8, 3
        mov eax, [esp+8]
        call putw
        mov eax, [esp+12]
        call putw
        leave
        mov ebp, esp
        o16 enter 4, 2
        mov ax, [esp+4]
        call putw
        o16 leave
        mov esp, stk0_top
        ; BOUND
        mov eax, 15
        bound eax, [bnd32]
        EXPECT .f6
        mov eax, 25
        bound eax, [bnd32]                ; #BR
        jmp abort
.f6:    mov ax, 5
        EXPECT .f7
        bound ax, [bnd16]               ; below the lower bound: #BR
        jmp abort
.f7:    mov ax, 300h
        bound ax, [bnd16]
        ; INTO
        xor eax, eax
        into                            ; OF clear: no trap
        mov al, 7Fh
        add al, 1                       ; OF set
        EXPECT .f8
        into                            ; #OF (trap)
        jmp abort
        ; WAIT and escapes with CR0.MP/TS/EM
.f8:    fninit
        mov eax, cr0
        or al, 0Ah                      ; MP, TS
        mov cr0, eax
        EXPECT .f9
        wait                            ; #NM
        jmp abort
.f9:    EXPECT .f10
        fld1                            ; TS: #NM
        jmp abort
.f10:   clts
        wait
        mov eax, cr0
        and al, 0F5h
        or al, 04h                      ; EM
        mov cr0, eax
        wait                            ; EM without MP: no fault
        EXPECT .f11
        fld1                            ; EM: #NM
        jmp abort
.f11:   mov eax, cr0
        and al, 0FBh
        or al, 02h                      ; MP back on
        mov cr0, eax
        ; ---- G. IDT limit
        EXPECT .g1
        int 40h                         ; #GP(40h * 8 + 2)
        jmp abort
        ; ---- H. segment-register loads
.g1:    EXPECT .h1
        mov ax, 58h                     ; not present: #NP(58h)
        mov ds, ax
        jmp abort
.h1:    EXPECT .h2
        mov ax, 58h
        mov ss, ax                      ; not present: #SS(58h)
        jmp abort
.h2:    EXPECT .h3
        xor eax, eax
        mov ss, ax                      ; null: #GP(0)
        jmp abort
.h3:    EXPECT .h4
        mov ax, 08h
        mov ss, ax                      ; code: #GP(08h)
        jmp abort
.h4:    EXPECT .h5
        mov ax, 38h
        mov ds, ax                      ; TSS: #GP(38h)
        jmp abort
.h5:    EXPECT .h6
        mov ax, 13h
        mov ss, ax                      ; RPL 3 into SS at CPL 0: #GP(10h)
        jmp abort
.h6:    EXPECT .h7
        mov ax, 60h
        mov es, ax                      ; execute-only: #GP(60h)
        jmp abort
.h7:    mov dword [scr], 0
        mov word [scr+4], 58h
        EXPECT .h8
        lds esi, [scr]                  ; not present: #NP(58h)
        jmp abort
.h8:    mov ax, 10h
        mov ds, ax
        EXPECT .h9
        call 68h:0                      ; not-present code: #NP(68h)
        jmp abort
.h9:    call 40h:0                      ; DPL 0 call gate, same level
        call putw
        jmp 90h:0                       ; DPL 0 call gate, JMP
h10:    call putw
        ; ---- I. ring 3, 16-bit
        mov dword [resume], .i1
        push word 53h                   ; SS (50h | RPL 3)
        push word stk3_top
        push word 2
        push word 4Bh                   ; CS (48h | RPL 3)
        push word r3_16
        o16 iret
.i1:    mov ax, 10h
        mov es, ax
        ; ---- J. task switches that fault
        EXPECT .j1
        jmp 88h:0                       ; TSS limit 20h: #TS(88h)
        jmp abort
.j1:    EXPECT .j2
        jmp 80h:0                       ; DS past the GDT limit: #TS
        jmp abort
.j2:    str ax
        call putw
        jmp 18h:pm16

abort:  mov ax, 10h
        mov ds, ax
        mov byte [fault], 1
        jmp 18h:pm16

tsk_c:  jmp abort

; log AX (ring 0, any DS)
putw:   push ebx
        mov ebx, [ss:nlog]
        mov [ss:log+ebx*2], ax
        inc dword [ss:nlog]
        pop ebx
        ret

; call gate targets (ring 0, same level)
cgj:    mov ax, 0C001h
        retf
cgj2:   mov ax, 0C002h
        jmp h10

; INT 20h from ring 3: drop the frame and continue in ring 0
ret0:   mov ax, 10h
        mov ds, ax
        mov ss, ax
        mov esp, stk0_top
        jmp dword [resume]

; logged faults: vector, error code (0 if none), EIP; then resume
f01:    push dword 0
        push dword 1
        jmp fcom
f04:    push dword 0
        push dword 4
        jmp fcom
f05:    push dword 0
        push dword 5
        jmp fcom
f07:    push dword 0
        push dword 7
        jmp fcom
f08:    push dword 8
        jmp fcom
f10:    push dword 10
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
; ring 3, 16-bit code segment
r3_16:  mov ax, 53h
        mov ds, ax
        mov ax, 0D001h
        int 22h                         ; 286 interrupt gate to ring 0
        mov [r3v], ax
        int 20h

; 286 interrupt gate target (ring 0, 16-bit): IP CS FLAGS SP SS
ig16:   push bp
        mov bp, sp
        call putw16
        mov ax, [bp+2]
        call putw16
        mov ax, [bp+4]
        call putw16
        mov ax, [bp+8]
        call putw16
        mov ax, [bp+10]
        call putw16
        mov ax, 0D002h
        pop bp
        iret                            ; 16-bit, to ring 3

putw16: push bx
        mov bx, [nlog]
        add bx, bx
        mov [log+bx], ax
        inc word [nlog]
        pop bx
        ret

pm16:   clts                            ; the task switches set CR0.TS
        mov ax, 20h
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
r3v:    dw 0
bnd32:  dd 10, 20
bnd16:  dw 100h, 400h
        align 4
nlog:   dd 0
fault:  db 0
        align 8
scr:    times 32 db 0
; IDT source: offset, selector, access per vector 0..34
%define A 8E00h
idtab:  dw fault32, 08h, A, f01, 08h, A, fault32, 08h, A, fault32, 08h, A
        dw f04, 08h, A, f05, 08h, A, fault32, 08h, A, f07, 08h, A
        dw f08, 08h, A, fault32, 08h, A, f10, 08h, A, f11, 08h, A
        dw f12, 08h, A, f13, 08h, A
%rep 18
        dw fault32, 08h, A
%endrep
        dw ret0, 08h, 0EE00h            ; 32: 386 interrupt gate, DPL 3
        dw fault32, 08h, A
        dw ig16, 18h, 0E600h            ; 34: 286 interrupt gate, DPL 3
        align 8
gdt:    dq 0
        dw 0FFFFh, 0, 9A00h, 0040h      ; 08 code32
        dw 0FFFFh, 0, 9200h, 0040h      ; 10 data32
        dw 0FFFFh, 0, 9A00h, 0000h      ; 18 code16
        dw 0FFFFh, 0, 9200h, 0000h      ; 20 data16
        dw 0FFFFh, 0, 0FA00h, 0040h     ; 28 code32 DPL 3
        dw 0FFFFh, 0, 0F200h, 0040h     ; 30 data32 DPL 3
        dw 67h, 0, 8900h, 0000h         ; 38 386 TSS
        dw cgj, 08h, 8C00h, 0           ; 40 386 call gate, DPL 0
        dw 0FFFFh, 0, 0FA00h, 0000h     ; 48 code16 DPL 3
        dw 0FFFFh, 0, 0F200h, 0000h     ; 50 data16 DPL 3
        dw 0FFFFh, 0, 1200h, 0040h      ; 58 data32, not present
        dw 0FFFFh, 0, 9800h, 0040h      ; 60 code32, execute-only
        dw 0FFFFh, 0, 1A00h, 0040h      ; 68 code32, not present
        dw 0Fh, 0, 8200h, 0000h         ; 70 LDT, 2 entries
        dw 67h, 0, 8900h, 0000h         ; 78 386 TSS (second)
        dw 67h, 0, 8900h, 0000h         ; 80 386 TSS, DS past the GDT limit
        dw 20h, 0, 8900h, 0000h         ; 88 386 TSS, limit below 67h
        dw cgj2, 08h, 8C00h, 0          ; 90 386 call gate, DPL 0 (JMP)
gdt_end:
gdtr:   dw gdt_end - gdt - 1
        dd 0
idtr:   dw 35*8 - 1
        dd 0
        align 8
ldt:    dw 0FFFFh, 0, 9200h, 0040h      ; 04 data32
        dw 0FFFFh, 0, 9200h, 0040h      ; 0C data32
idt:    times 35*8 db 0
tss0:   times 104 db 0
tssb:   times 104 db 0
tssc:   times 104 db 0
        align 4
log:    times 256 dw 0
        times 256 db 0
stk0_top:
        times 256 db 0
stk3_top:
        times 256 db 0
stkc_top:
