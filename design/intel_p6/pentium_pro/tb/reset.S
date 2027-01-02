/* A ROM for the package bench. The reset alias is mapped by the bus agent. */
.intel_syntax noprefix
.code16
.ifndef SIGNATURE
.set SIGNATURE, 0x617
.endif
.section .text
.org 0x500
gdtr:
    .word 23
    .long gdt
gdt:
    .quad 0, 0x00cf9b000000ffff, 0x00cf93000000ffff
.ifdef INTA_TEST
.org 0x600
idtr:
    .word 0x20f
    .long 0x1000
.org 0x1010
    .quad 0x000f8e0000080380   # NMI
.org 0x1100
    .quad 0x000f8e0000080300   # external vector 20h
.org 0x1200
    .quad 0x000f8e0000080340   # local vector 40h
.endif
.ifdef INIT_FAULT
.org 0x600
idtr:
    .word 0x37
    .long 0x1000
.org 0x1030
    .quad 0x000f8e0000080300   # invalid opcode
.endif
.ifdef HARD_TEST
.org 0x600
idtr:
    .word 0x97
    .long 0x1000
.org 0x1090
    .quad 0x000f8e0000080300   # machine check
.endif
.ifdef MIXED_TYPE
.org 0x9fe0
    .long 0x12345678
.org 0x9ffe
.ifdef WB_PRESSURE
    .long 0x9876ffff
.else
    .long 0x01234567
.endif
.org 0xa01c
    .long 0x76543210
.endif
.macro dirty_set base
    # Four congruent lines for either L2 size. The address doubles
    # as the data pattern checked by the external agent.
    .irp delta, 0x20000, 0x40000, 0x60000, 0x80000
        mov dword ptr [\base + \delta], (\base + \delta)
    .endr
.ifdef SL264
    # Displace all four dirty L1 ways into L2. These loads index
    # the same L1 set but leave the target L2 set undisturbed.
    .irp delta, 0x11000, 0x12000, 0x13000, 0x14000
        mov ebx, dword ptr [\base + \delta]
    .endr
.endif
.endm
.ifdef WB_PRESSURE
.ifndef MIXED_TYPE
.org 0x6000
    .long 0x12345678
.org 0x6014
    .long 0x01234567
.endif
.endif
# Secondary processor startup vector 81h. Check the visible selector,
# processor signature and APIC_BASE.BSP before signalling the agent.
.org 0x81000
ap_entry:
    cmp edx, SIGNATURE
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
    cmp edx, SIGNATURE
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
.ifdef CACHE_ID
    .ifdef SL264
    mov eax, 1
    cpuid
    cmp eax, SIGNATURE
    jne stop
    and edx, 0x800800
    cmp edx, 0x800800
    jne stop
    mov eax, 0x12345678
    movd mm1, eax
    # Forward a queued store to a memory-source add, then reload
    # the packed result across a 32-byte cache-line boundary.
    movq qword ptr [0x6800], mm1
    paddb mm1, qword ptr [0x6800]
    movq qword ptr [0x683d], mm1
    movq mm2, qword ptr [0x683d]
    movd eax, mm2
    emms
    cmp eax, 0x2468acf0
    jne stop
    .endif
    mov eax, 2
    cpuid
    cmp eax, 0x03020101
    jne stop
    or ebx, ecx
    jnz stop
    cmp edx, CACHE_ID
    jne stop
    .ifdef SL264
    # The GDT ends at selector 10h. The user pair must be synthesized.
    mov ecx, 0x174
    xor edx, edx
    mov eax, 8
    wrmsr
    inc ecx
    mov eax, 0x8000
    wrmsr
    inc ecx
    mov eax, offset sep_kernel
    wrmsr
    mov ecx, 0x7000
    mov edx, offset sep_user
    sysexit
    ud2
sep_user:
    cmp esp, 0x7000
    jne stop
    mov ax, cs
    cmp ax, 0x1b
    jne stop
    mov ax, ss
    cmp ax, 0x23
    jne stop
    sysenter
    ud2
sep_kernel:
    cmp esp, 0x8000
    jne stop
    mov ax, cs
    cmp ax, 8
    jne stop
    mov ax, ss
    cmp ax, 0x10
    jne stop
    .endif
.endif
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
.ifdef INTA_TEST
    lidt [idtr]
    xor esi, esi
.ifdef EXTINT_TEST
    mov edi, 0xfee00000
    mov dword ptr [edi+0xf0], 0x1ff
    mov dword ptr [edi+0x350], 0x700
.endif
.endif
    mov dx, 0x1234
    out dx, eax
.ifdef WB_LOCK
    # The peer takes the dirty line(s) before grant and after release.
.ifdef WB_SPLIT
    .set wb_operand, 0x601e
    mov dword ptr [0x603c], 0x76543210
.else
    .set wb_operand, 0x6014
.endif
.ifdef WB_PRESSURE
    dirty_set 0x6000
.else
    mov dword ptr [0x6000], 0x12345678
    mov dword ptr [wb_operand], 0x01234567
.endif
    lock add dword ptr [wb_operand], 1
.endif
.ifdef MIXED_TYPE
    # The MTRR covers only the direct half of the locked dword.
    mov ecx, 0x200
    mov eax, (0x9000 + MIXED_HIGH * 4096 + MIXED_TYPE)
    xor edx, edx
    wrmsr
    inc ecx
    mov eax, 0xfffff800
    mov edx, 15
    wrmsr
.ifdef WB_PRESSURE
    # Leave the operand cold. The WB half must evict a dirty line.
.if MIXED_HIGH
    dirty_set 0x9fe0
.else
    dirty_set 0xa000
.endif
.else
.if MIXED_HIGH
    mov word ptr [0x9ffe], 0x4567
.else
    mov word ptr [0xa000], 0x0123
.endif
.endif
    lock add dword ptr [0x9ffe], 1
    mov dx, 0x1234
.endif
.ifdef HARD_TEST
    lidt [idtr]
    mov eax, 0x40
    mov cr4, eax
    mov ecx, 0x17b
    mov eax, -1
    mov edx, -1
    wrmsr
    mov ecx, 0x2a
    rdmsr
    and eax, ~0x10
    wrmsr
    mov eax, [0x9018]
    ud2
.org 0xf0300
    # A hard response is fatal. Log it instead of retrying the instruction.
    mov ecx, 0x17a
    rdmsr
    cmp eax, 4
    jne hard_fail
    mov ecx, 0x401
    rdmsr
    cmp eax, 0x20000810
    jne hard_fail
    cmp edx, 0xb6000400
    jne hard_fail
    mov ecx, 1
    rdmsr
    cmp eax, 0x20000810
    jne hard_fail
    cmp edx, 0xb6000400
    jne hard_fail
    xor ecx, ecx
    rdmsr
    cmp eax, 0x9018
    jne hard_fail
    test edx, edx
    jnz hard_fail
    mov dx, 0x1234
    jmp hard_ok
hard_fail:
    ud2
hard_ok:
.endif
.ifdef INTA_TEST
    sti
    hlt
resume:
    cli
    cmp esi, 2
    jne stop
    cmp esp, 0x8000
    jne stop
.endif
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
.ifdef INIT_FAULT
    lidt [idtr]
fault_site:
    ud2
.endif
    # The ordinary INIT cases interrupt this loop.
spin:
    inc edi
    jmp spin
.code16
warm_entry:
.ifdef INIT_FAULT
    # INIT arrived during the IDT read. Require the entire #UD
    # frame in the preserved cache, including the faulting IP.
    cmp dword ptr [0x7ff4], offset fault_site
    jne warm_fail
    cmp word ptr [0x7ff8], 8
    jne warm_fail
    test dword ptr [0x7ffc], 0x10000
    jz warm_fail
.endif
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
.ifdef MIXED_TYPE
    cmp dword ptr [0x9ffe], 0x89abcdef
    jne stop
.endif
.ifdef WB_LOCK
    # The port response follows the peer's post-release write.
    cmp dword ptr [wb_operand], 0x89abcdef
    jne stop
    cmp dword ptr [0x6000], 0x12345678
    jne stop
.ifdef WB_SPLIT
    cmp dword ptr [0x603c], 0x76543210
    jne stop
.endif
.endif
    mov al, 0xa5
    out 0x80, al
stop:
warm_fail:
    hlt
.ifdef INTA_TEST
.org 0xf0300
    cmp dword ptr [esp], offset resume
    jne irq_fail
    cmp word ptr [esp+4], 8
    jne irq_fail
    test dword ptr [esp+8], 0x200
    jz irq_fail
.ifdef EXTINT_TEST
    test esi, esi
    jnz irq_fail
.else
    # NMI nests at the external handler entry, before its first instruction.
    cmp esi, 1
    jne irq_fail
.endif
    inc esi
    iretd
irq_fail:
    ud2
.org 0xf0340
    cmp esi, 1
    jne irq_fail
    inc esi
    mov dword ptr [edi+0xb0], 0
    iretd
.org 0xf0380
    cmp dword ptr [esp], 0xf0300
    jne irq_fail
    test dword ptr [esp+8], 0x200
    jnz irq_fail
    test esi, esi
    jnz irq_fail
    inc esi
    iretd
.endif
.ifdef INIT_FAULT
.org 0xf0300
.code32
    # A pending INIT must restart the processor before handler I/O.
    out 0x80, al
    hlt
.endif
.org 0xffff0
.code16
    ljmp 0xf000, 0
.org 0x100000
