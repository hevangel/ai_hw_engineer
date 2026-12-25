# Directed checks of what the 5x86 adds. A failed check writes its number to F4h.
.include "boot.inc"

.macro check id
    je 9f
    movl $\id, %eax
    outl %eax, $0xf4
9:
.endm
.macro expect value, expected, id
    cmpl \expected, \value
    check \id
.endm
.macro faults vector, id
    movl %esp, FAULT_RESUME
    movl $0xf0000 + 8f, FAULT_RESUME_EIP
    movb $0xff, FAULT_VECTOR
.endm
.macro faulted vector, id
    movl $\id, %eax                # reached only if no fault was taken
    outl %eax, $0xf4
8:
    cmpb $\vector, FAULT_VECTOR
    check \id
.endm
.macro cfg_write index, value
    movb $\index, %al
    outb %al, $0x22
    movb $\value, %al
    outb %al, $0x23
.endm
.macro cfg_read index
    movb $\index, %al
    outb %al, $0x22
    inb  $0x23, %al
    movzbl %al, %eax
.endm

program:
# CPUID and EFLAGS.ID are off after reset.
    faults 6, 1
    cpuid
    faulted 6, 1
    pushfl
    orl $0x200000, (%esp)
    popfl
    pushfl
    popl %eax
    andl $0x200000, %eax
    expect %eax, $0, 2
# Identification registers, then MAPEN and CPUIDEN.
    cfg_read 0xfe
    expect %eax, $0x29, 3
    cfg_read 0xff
    expect %eax, $0x10, 4
    cfg_write 0xc3, 0x10
    cfg_read 0xe8
    expect %eax, $0x05, 5
    cfg_write 0xe8, 0x85
    pushfl
    orl $0x200000, (%esp)
    popfl
    pushfl
    popl %eax
    andl $0x200000, %eax
    expect %eax, $0x200000, 6
    xorl %eax, %eax
    cpuid
    expect %eax, $1, 7
    expect %ebx, $0x69727943, 8
    expect %edx, $0x736e4978, 9
    expect %ecx, $0x64616574, 10
    movl $1, %eax
    cpuid
    expect %eax, $0x429, 11
    expect %edx, $1, 12

# BSWAP, XADD and CMPXCHG.
    movl $0x11223344, %esi
    bswap %esi
    expect %esi, $0x44332211, 20
    movl $5, %eax
    movl $7, %ebx
    xaddl %eax, %ebx
    expect %ebx, $12, 21
    expect %eax, $7, 22
    movl $9, %ecx
    xaddl %ecx, %ecx
    expect %ecx, $18, 23
    movl $100, 0x2000
    movl $23, %edx
    xaddl %edx, 0x2000
    expect %edx, $100, 24
    expect 0x2000, $123, 25
    movl $0x0102, %eax
    xaddb %al, %ah
    expect %eax, $0x0301, 26
    movl $50, 0x2000
    movl $50, %eax
    movl $60, %ebx
    cmpxchgl %ebx, 0x2000
    check 27
    expect 0x2000, $60, 28
    expect %eax, $50, 29
    cmpxchgl %ebx, 0x2000
    jne 1f
    outl %eax, $0xf4
1:  expect %eax, $60, 30
    movl $1, %eax
    movl $1, %ecx
    movl $2, %edx
    cmpxchgl %edx, %ecx
    check 31
    expect %ecx, $2, 32
    movl $0x1234, %eax
    movl $0x5677, %ebx
    cmpxchgb %bh, %bl
    expect %eax, $0x1277, 33
    lock cmpxchgl %ebx, 0x2000

# Decimal adjusts and BOUND.
    movl $0x99, %eax
    addb $1, %al
    daa
    movzbl %al, %eax
    expect %eax, $0, 40
    movl $0x0109, %eax
    addb $1, %al
    aaa
    expect %eax, $0x0200, 41
    movl $63, %eax
    aam
    expect %eax, $0x0603, 42
    aad
    expect %eax, $63, 43
    faults 0, 44
    aam $0
    faulted 0, 44
    movl $-5, 0x2004
    movl $10, 0x2008
    movl $-5, %eax
    boundl %eax, 0x2004
    movl $10, %eax
    boundl %eax, 0x2004
    faults 5, 45
    movl $11, %eax
    boundl %eax, 0x2004
    faulted 5, 45
    faults 5, 46
    movl $-6, %eax
    boundl %eax, 0x2004
    faulted 5, 46

# Branch prediction: enable the return stack, BTB and loop buffer.
    movl $3, %ebp                  # three passes: cold, warm, warm
pass:
    cfg_write 0x20, 0x00
    cmpl $3, %ebp
    je 1f
    cfg_write 0x20, 0x07
1:  xorl %eax, %eax
    movl $200, %ecx
2:  addl %ecx, %eax
    loop 2b
    expect %eax, $20100, 50
    xorl %eax, %eax
    xorl %ecx, %ecx
    xorl %edi, %edi
3:  testl $1, %ecx
    jz 4f
    addl $3, %eax
    jmp 5f
4:  addl $5, %eax
5:  call leaf
    incl %ecx
    cmpl $100, %ecx
    jne 3b
    expect %eax, $400, 51
    expect %edi, $100, 52
    movl $20, %eax
    call recurse
    expect %eax, $210, 53
    xorl %esi, %esi
    movl $99, %ecx
6:  movl %ecx, %eax
    andl $3, %eax
    call *0xf0000 + table(,%eax,4)
    decl %ecx
    jns 6b
    expect %esi, $25*(1+10+100+1000), 54
    # A return address changed on the stack defeats the return stack.
    call detour
    movl $1, %eax
    outl %eax, $0xf4
landed:
    decl %ebp
    jnz pass

# Address-generation interlocks across both address stages.
    movl $0x2100, 0x2100
    movl $0x2100, %ebx
    movl (%ebx), %ecx
    movl (%ecx), %edx
    expect %edx, $0x2100, 60
    movl $0x2104, %ebx
    subl $4, %ebx
    movl (%ebx), %edx
    expect %edx, $0x2100, 61
    movl $0x44332211, 0x2200
    movl $0x2200, %ebx
    movl $2, %eax
    xlatb
    expect %eax, $0x33, 62
    movl $35, %ecx
    movl $0x8, 0x2304
    btl %ecx, 0x2300
    jc 1f
    movl $63, %eax
    outl %eax, $0xf4
1:

.include "cache.inc"

# Interrupts while predicted loops and calls run.
    movl $37, %eax
    outl %eax, $0xec
    sti
    movl $3000, %ecx
    xorl %eax, %eax
    xorl %edi, %edi
1:  call leaf
    addl %ecx, %eax
    loop 1b
    expect %eax, $3000*3001/2, 90
    expect %edi, $3000, 91
    xorl %eax, %eax
    outl %eax, $0xec
    cli
    cmpl $5, IRQ_COUNT
    jae 1f
    movl $92, %eax
    outl %eax, $0xf4
1:
    xorl %eax, %eax
    outl %eax, $0xf4
    hlt

leaf:
    incl %edi
    ret
recurse:
    testl %eax, %eax
    jz 1f
    pushl %eax
    decl %eax
    call recurse
    popl %edx
    addl %edx, %eax
1:  ret
detour:
    movl $0xf0000 + landed, (%esp)
    ret $0
case0: addl $1, %esi
    ret
case1: addl $10, %esi
    ret
case2: addl $100, %esi
    ret
case3: addl $1000, %esi
    ret
.align 4
table: .long 0xf0000 + case0, 0xf0000 + case1, 0xf0000 + case2, 0xf0000 + case3
