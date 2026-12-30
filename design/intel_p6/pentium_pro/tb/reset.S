/* A ROM for the package bench. The reset alias is mapped by the bus agent. */
.intel_syntax noprefix
.code16
.section .text
.org 0x500
gdtr:
    .word 23
    .long gdt
gdt:
    .quad 0, 0x00cf9b000000ffff, 0x00cf93000000ffff
# Secondary processor startup vector 81h. Check the visible selector,
# processor signature and APIC_BASE.BSP before signalling the agent.
.org 0x81000
ap_entry:
    cmp edx, 0x617
    jne ap_fail
    mov ax, cs
    cmp ax, 0x8100
    jne ap_fail
    mov ecx, 0x1b
    rdmsr
    cmp eax, 0xfee00800
    jne ap_fail
    mov al, 0xac
    out 0x80, al
    hlt
ap_fail:
    ud2
.org 0x82000
    mov ax, cs
    cmp ax, 0x8200
    jne ap_restart_fail
    mov al, 0xad
    out 0x80, al
    hlt
ap_restart_fail:
    ud2
.org 0xf0000
start:
    cmp edx, 0x617
    jne fail
    mov ax, cs
    cmp ax, 0xf000
    jne fail
    mov eax, cr0
.ifdef INIT_TEST
    cmp eax, 0x10
    je warm_entry
.endif
    cmp eax, 0x60000010
    jne fail
    mov al, 0x51
    out 0x80, al
.ifdef ATOMIC
    /* Caches still disabled. Each dword spans two package transfers.
       The agent writes a new value before granting each request. */
    mov eax, 0xcafef00d
    xchg dword ptr [0x601e], eax
    cmp eax, 0x01234567
    jne fail
    lock add dword ptr [0x601e], 1
.endif
    lgdt [0x500]
    mov ecx, 0x2ff
    rdmsr
    or eax, edx
    jnz fail
    mov eax, 0x806
    wrmsr
    mov eax, 0x11
    mov cr0, eax
    .byte 0x66,0xea
    .long protected
    .word 8
fail:
    hlt
.code32
.org 0xf0100
protected:
    mov ax, 16
    mov ds, ax
    mov ss, ax
    mov esp, 0x8000
.ifdef INIT_TEST
    # Leave a dirty cache line, a nonempty x87 stack, a custom control
    # word, and a nonzero performance counter across INIT.
    mov dword ptr [0x7000], 0xdeadbeef
    mov word ptr [0x7004], 0x77f
    fldcw [0x7004]
    fld1
    mov ecx, 0xc1
    xor edx, edx
    mov eax, 0x13579
    wrmsr
    mov ebx, 0x123
.endif
    mov eax, 0x12345678
    push eax
    pop ebx
    cmp ebx, eax
    jne stop
.ifdef PAIR
    # Enable the local APIC, address AP 3, and send INIT and SIPI.
    mov edi, 0xfee00000
    mov dword ptr [edi+0xf0], 0x1ff
    mov dword ptr [edi+0x310], 0x03000000
    mov dword ptr [edi+0x300], 0x4500
    mov dword ptr [edi+0x300], 0x4681
    # The agent holds the port read until the AP signals success.
.endif
    mov dx, 0x1234
    out dx, eax
.ifdef INIT_TEST
.ifdef INIT_LOCK
    # Make page six UC. INIT arrives after the low half is written.
    mov ecx, 0x200
    mov eax, 0x6000
    xor edx, edx
    wrmsr
    inc ecx
    mov eax, 0xfffff800
    mov edx, 15
    wrmsr
    mov eax, 0xcafef00d
    xchg dword ptr [0x601e], eax
.endif
    # The ordinary INIT cases interrupt this loop.
spin:
    inc edi
    jmp spin
.code16
warm_entry:
    test ebx, ebx
    jnz warm_fail
    test edi, edi
    jnz warm_fail
    test esp, esp
    jnz warm_fail
    mov ecx, 0xc1
    rdmsr
    cmp eax, 0x13579
    jne warm_fail
    mov ecx, 0x2ff
    rdmsr
    cmp eax, 0x806
    jne warm_fail
    cmp dword ptr [0x7000], 0xdeadbeef
    jne warm_fail
    fnstsw ax
    and ax, 0x3800
    cmp ax, 0x3800
    jne warm_fail
    fnstcw [0x7006]
    cmp word ptr [0x7006], 0x77f
    jne warm_fail
    fistp dword ptr [0x7008]
    cmp dword ptr [0x7008], 1
    jne warm_fail
    mov dx, 0x1234
.endif
    xor eax, eax
    in eax, dx
    cmp eax, 0x89abcdef
    jne stop
    mov al, 0xa5
    out 0x80, al
stop:
warm_fail:
    hlt
.org 0xffff0
.code16
    ljmp 0xf000, 0
.org 0x100000
