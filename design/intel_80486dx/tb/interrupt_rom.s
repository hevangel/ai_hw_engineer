.code16
.global reset_entry, after_interrupt, handler, stop, finished
reset_entry:
    cli
    xorw %ax, %ax
    movw %ax, %ss
    movw $0x80, %sp
    movw $handler, 0x60
    movw $0xf000, 0x62
    movw $stack_frame, 0x64
    movw $0xf000, 0x66
    pushw $0xbabe
    lcall *0x64
    movw $direct_far_return, 0x68
    movw $0xf000, 0x6a
    lcall $0xf000, $direct_far
    sti
    int $0x18
after_interrupt:
    movw 0x200, %ax
stop:
    hlt
finished:

handler:
    pushal
    movw $0xffff, %ax
    movw $0x5678, %dx
    xchgw %bx, %dx
    movw $near_target, %ax
    call *%ax
    movw $0x1234, %cx
    xchgb %ch, %cl
    cmpw $0x3412, %cx
    jne bad_scan
    movl $-17, %eax
    cltd
    movl $5, %ecx
    idivl %ecx
    cmpl $-3, %eax
    jne bad_scan
    cmpl $-2, %edx
    jne bad_scan
    movw $0x1234, 0x228
    rolw $8, 0x228
    cmpw $0x3412, 0x228
    jne bad_scan
    movw $3, %ax
    mulw 0x228
    cmpw $0x9c36, %ax
    jne bad_scan
    testw %dx, %dx
    jne bad_scan
    movw $0xabcd, %ax
    xchgw %ax, 0x228
    cmpw $0x3412, %ax
    jne bad_scan
    cmpw $0xabcd, 0x228
    jne bad_scan
    movw $3, %ax
    testw %ax, 0x228
    jz bad_scan
    movw $0x204, %bx
    movw $0x5500, %ax
    movw $0x005a, 0x204
    xlat
    cmpw $0x555a, %ax
    jne bad_scan
    movw $direct_far, %bx
    xorw %ax, %ax
    cs xlat
    cmpb $0xff, %al
    jne bad_scan
    movw $0x811a, %ax
    sahf
    jnc bad_scan
    jns bad_scan
    lahf
    cmpw $0x831a, %ax
    jne bad_scan
    smsw %bx
    testw $1, %bx
    jnz bad_scan
    setz %ah
    cmpb $1, %ah
    jne bad_scan
    cmpb $0, %ah
    setne 0x22e
    cmpb $1, 0x22e
    jne bad_scan
    movw $0x100, %cx
    bsfw %cx, %dx
    cmpw $8, %dx
    jne bad_scan
    movw $0x005a, 0x204
    movw $0x204, %di
    movw $2, %cx
    xorw %ax, %ax
    repne scasb
    cmpw $0x206, %di
    jne bad_scan
    jcxz scan_done
bad_scan:
    ud2
scan_done:
    movl $0x12345678, %eax
    movl $0x765499ab, %edx
    shldw $4, %ax, %dx
    jnc bad_scan
    cmpl $0x76549ab5, %edx
    jne bad_scan
    movl $0x89abcdef, 0x250
    movb $4, %cl
    shrdl %cl, %eax, 0x250
    jnc bad_scan
    cmpl $0x889abcde, 0x250
    jne bad_scan
    movb $32, %cl
    stc
    shldw %cl, %ax, %dx
    jnc bad_scan
    cmpl $0x76549ab5, %edx
    jne bad_scan

    movw $0x220, %di
    movw $0x1f0, %dx
    movw $2, %cx
    rep insw
    movw $0x220, %si
    movw $2, %cx
    rep outsw
    movw $0x220, %si
    movw %si, %di
    movw $2, %cx
    repe cmpsw
    jne bad_scan
    jcxz strings_done
    jmp bad_scan
strings_done:
    sidt 0x230
    cmpw $0x03ff, 0x230
    jne bad_scan
    cmpl $0, 0x232
    jne bad_scan
    movw $0x1234, 0x238
    movl $0x87654321, 0x23a
    data32 lgdt 0x238
    sgdt 0x23e
    cmpw $0x1234, 0x23e
    jne bad_scan
    cmpl $0x87654321, 0x240
    jne bad_scan
    movw $nm_handler, 0x1c
    movw $0xf000, 0x1e
    movw $4, %ax
    lmsw %ax
nm_retry:
    fnstcw 0x244
    cmpw $0x037f, 0x244
    jne bad_scan
    ljmp $0xf001, $query_real_entry - 16
query_real_entry:
    lgdt %cs:query_gdt_pointer - 16
    movw $1, %ax
    lmsw %ax
    ljmp $8, $query_protected
query_protected:
    movw $7, 0x250
    imulw $-3, 0x250, %di
    jo bad_scan
    cmpw $-21, %di
    jne bad_scan
    movl $0x40000000, 0x250
    imull $256, 0x250, %edi
    jno bad_scan
    jnc bad_scan
    testl %edi, %edi
    jne bad_scan
    movw $0x1357, %dx
    pusha
    xorw %dx, %dx
    popa
    cmpw $0x1357, %dx
    jne bad_scan
    movw $0x10, %bx
    lsl %bx, %ax
    jnz bad_scan
    cmpw $0x1234, %ax
    jne bad_scan
    larl %bx, %eax
    jnz bad_scan
    cmpl $0x9200, %eax
    jne bad_scan
    movw %bx, 0x248
    lsl 0x248, %cx
    jnz bad_scan
    cmpw $0x1234, %cx
    jne bad_scan
    xorw %bx, %bx
    lsl %bx, %ax
    jz bad_scan
    cmpw $0x9200, %ax
    jne bad_scan
    movw $8, %bx
    verr %bx
    jnz bad_scan
    verw %bx
    jz bad_scan
    movw $query_far_target, 0x24c
    movw $8, 0x24e
    lcall *0x24c
    cmpw $0x4321, %ax
    jne bad_scan
    movw %sp, %dx
    movw $query_far_jump_target, 0x24c
    ljmp *0x24c
    jmp bad_scan
query_far_jump_target:
    cmpw %dx, %sp
    jne bad_scan
    movw $39, 0x270
    movl $0x280, 0x272
    lgdt 0x270
    movl $0x0000ffff, 0x288
    movl $0x00009a0f, 0x28c
    movl $0x00001234, 0x290
    movl $0x00001200, 0x294
    movw $0x5f, 0x276
    movl $0x300, 0x278
    movw $np_handler, 0x358
    movw $8, 0x35a
    movl $0x8600, 0x35c
    lidt 0x276
    movw $0x10, %ax
np_retry:
    movw %ax, %es
    movw %es, %dx
    cmpw $0x10, %dx
    jne bad_scan
    movl $0x89abcdef, 0x260
    movw $0x10, 0x264
    lgs 0x260, %edi
    cmpl $0x89abcdef, %edi
    jne bad_scan
    movw %gs, %dx
    cmpw $0x10, %dx
    jne bad_scan
    movw $0x6543, 0x266
    movw $0x10, 0x268
    lfs 0x266, %di
    cmpl $0x89ab6543, %edi
    jne bad_scan
    movw %fs, %dx
    cmpw $0x10, %dx
    jne bad_scan

    # Use a 32-bit operand on the 16-bit stack, as the DOS extender does.
    movw %sp, 0x254
    movl $0xabcd4040, %esp
    movl $0x1000, %eax
    movl %eax, %cr3
    movl %cr0, %eax
    orl $0x80000000, %eax
    movl %eax, %cr0
    movl $0x89abcdef, %eax
    movl $0x76543210, %edi
    pushal
    cmpl $0xabcd4020, %esp
    jne bad_scan
    cmpl $0xabcd4040, 0x402c
    jne bad_scan
    movl $0xdeadbeef, 0x402c
    xorl %eax, %eax
    xorl %edi, %edi
    popal
    cmpl $0x89abcdef, %eax
    jne bad_scan
    cmpl $0x76543210, %edi
    jne bad_scan
    cmpl $0xabcd4040, %esp
    jne bad_scan
    movzwl 0x254, %esp
    movl $paged_far_target, 0x258
    movw $8, 0x25c
    data32 ljmp *0x258
    jmp bad_scan
paged_far_target:
    movl $0x12345678, 0x4ffe
    cmpl $0x12345678, 0x4ffe
    jne bad_scan

    movw $0x77, 0x276
    movw $pf_handler, 0x370
    movw $8, 0x372
    movl $0x8600, 0x374
    lidt 0x276
    movw $0xbeef, 0x5ffe
pf_store:
    movl $0x11223344, 0x5ffe
pf_checked:
    cmpw $0xbeef, 0x5ffe
    jne bad_scan

    # JMP to a TSS ignores the encoded offset and saves the following IP.
    movl $0x06000067, 0x298
    movl $0x00008900, 0x29c
    movl $0x07000067, 0x2a0
    movl $0x00008900, 0x2a4
    movl $0x1000, 0x61c
    movl $0x1000, 0x71c
    movl $task_rom_target, 0x720
    movl $2, 0x724
    movl $0x8f0, 0x738
    movw $0x10, 0x748
    movw $8, 0x74c
    movw $0x10, 0x750
    movw $0x10, 0x754
    movw $0x10, %ax
    movw %ax, %ds
    movw %ax, %ss
    movw $0x18, %ax
    ltr %ax
    orl $0xa5a50000, %esp
    ljmp $0x20, $0x123
    cmpw $0xabcd, 0x2a8
    jne bad_scan
    movzwl %sp, %esp
    movl %cr0, %eax
    andl $0x7fffffff, %eax
    movl %eax, %cr0

    # Even at IOPL 3 a VM86 port access is checked against the task bitmap.
    movl $0x0700007f, 0x2a0
    movl $vm_task_target, 0x720
    movl $0x23002, 0x724
    movl $0xa00, 0x704
    movw $0x10, 0x708
    movl $0x8f0, 0x738
    movw $0xf000, 0x74c
    movw $0, 0x748
    movw $0, 0x750
    movw $0, 0x754
    movw $0x68, 0x766
    movb $2, 0x778
    movw $vm_gp_handler, 0x368
    movw $8, 0x36a
    movl $0x8e00, 0x36c
    ljmp $0x20, $0
    cmpw $0xbabe, 0x2aa
    jne bad_scan

    movw $0x3ff, 0x276
    movl $0, 0x278
    lidt 0x276
    movl %cr0, %eax
    andl $0x7ffffffe, %eax
    movl %eax, %cr0
    ljmp $0xf000, $query_done
query_done:
    movw $ud_handler, 0x18
    movw $0xf000, 0x1a
    xorw %dx, %dx
    movw %dx, %es
ud_instruction:
    .byte 0x0f, 0xff
    cmpw $0x2468, %dx
    jne bad_scan
    # Real mode checks the 64 KiB limit: vector 13 with no error code.
    movw $limit_handler, 0x34
    movw $0xf000, 0x36
limit_access:
    movw 0xffff, %ax
    cmpw $0x1357, %dx
    jne bad_scan
    pushw $0xface
    popw 0x22c
    cmpw $0xface, 0x22c
    jne bad_scan
    popal
    pushfw
    popw %ax
    movw %ax, 0x200
    iret

np_handler:
    movw %sp, %bx
    cmpw $0x10, (%bx)
    jne bad_scan
    cmpw $np_retry, 2(%bx)
    jne bad_scan
    orl $0x8000, 0x294
    addw $2, %sp
    iret

pf_handler:
    movw %sp, %bx
    cmpw $2, (%bx)
    jne bad_scan
    cmpw $pf_store, 2(%bx)
    jne bad_scan
    movl %cr2, %eax
    cmpl $0x6000, %eax
    jne bad_scan
    movw $pf_checked, 2(%bx)
    addw $2, %sp
    iret

task_rom_target:
    pushfl
    popl %eax
    testl $0xffff0000, %eax
    jne bad_scan
    movw $0xabcd, 0x2a8
    ljmp $0x18, $0x123

vm_task_target:
    inb $0x80, %al
    cmpb $0x5a, %al
    jne bad_scan
vm_denied:
    inb $0x81, %al
    ud2

vm_gp_handler:
    movw %sp, %bx
    cmpl $0, %ss:(%bx)
    jne bad_scan
    cmpl $vm_denied, %ss:4(%bx)
    jne bad_scan
    cmpl $0xf000, %ss:8(%bx)
    jne bad_scan
    testl $0x20000, %ss:12(%bx)
    jz bad_scan
    movw $0xbabe, %ss:0x2aa
    ljmp $0x18, $0

ud_handler:
    movw %sp, %bx
    cmpw $ud_instruction, (%bx)
    jne bad_scan
    addw $2, (%bx)
    movw $0x2468, %dx
    iret

limit_handler:
    movw %sp, %bx
    cmpw $limit_access, (%bx)
    jne bad_scan
    addw $3, (%bx)
    movw $0x1357, %dx
    iret

query_far_target:
    movw $0x4321, %ax
    lret

nm_handler:
    movw %sp, %bx
    cmpw $nm_retry, (%bx)
    jne bad_scan
    xorw %ax, %ax
    lmsw %ax
    iret

stack_frame:
    enter $0x28, $0
    movw %bp, %ax
    subw %sp, %ax
    cmpw $0x28, %ax
    jne bad_scan
    leave
    lret $2

near_target:
    ret

direct_far:
    ljmp *0x68
direct_far_return:
    lret

.p2align 3
query_gdt:
    .long 0, 0
    .long 0x0000ffff, 0x00009a0f
    .long 0x00001234, 0x00009200
query_gdt_pointer:
    .word 23
    .long 0xf0000 + query_gdt
