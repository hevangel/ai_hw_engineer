# Write-back cache: what reaches memory, and when.
.macro peek address
    movl $\address, %eax
    outl %eax, $0xf8
    inl  $0xf8, %eax
.endm
.macro dma address, value
    movl $\address, %eax
    outl %eax, $0xf8
    movl $\value, %eax
    outl %eax, $0xfc
.endm
.macro snoop address
    movl $\address, %eax
    outl %eax, $0xf0
.endm
# Write-through first: CR0.NW is clear.
    movl 0x20000, %ebx             # allocate the line
    movl $0x11111111, 0x20000
    peek 0x20000
    expect %eax, $0x11111111, 70
# USE_WBAK, then NW: write-back.
    cfg_write 0xc2, 0x02
    movl %cr0, %eax
    orl $0x20000000, %eax
    movl %eax, %cr0
    movl 0x20000, %ebx
    movl $0x22222222, 0x20000
    movl 0x20000, %ebx
    expect %ebx, $0x22222222, 71
    peek 0x20000
    expect %eax, $0x11111111, 72
    snoop 0x20000                  # another master asks: HITM, then invalid
    peek 0x20000
    expect %eax, $0x22222222, 73
    dma 0x20000, 0x33333333
    movl 0x20000, %ebx
    expect %ebx, $0x33333333, 74
# WBINVD copies dirty data out; INVD drops it.
    movl $0x44444444, 0x20000
    movl $0x55555555, 0x2000c
    wbinvd
    peek 0x20000
    expect %eax, $0x44444444, 75
    peek 0x2000c
    expect %eax, $0x55555555, 76
    movl 0x20000, %ebx
    movl $0x66666666, 0x20000
    invd
    movl 0x20000, %ebx
    expect %ebx, $0x44444444, 77
# Three dirty doublewords leave as a whole line.
    movl 0x20010, %ebx
    movl $1, 0x20010
    movl $2, 0x20014
    movl $3, 0x20018
    wbinvd
    peek 0x20018
    expect %eax, $3, 78
# Eviction: five lines of one set, 4 KB apart.
    .irp n, 0x20000, 0x21000, 0x22000, 0x23000, 0x24000
    movl \n, %ebx
    movl $\n + 7, \n
    .endr
    .irp n, 0x20000, 0x21000, 0x22000, 0x23000, 0x24000
    movl \n, %ebx
    expect %ebx, $\n + 7, 79
    .endr
    .irp n, 0x25000, 0x26000, 0x27000, 0x28000
    movl \n, %ebx
    .endr
    peek 0x20000
    expect %eax, $0x20007, 80
    peek 0x24000
    expect %eax, $0x24007, 81
# CCR2.WT1 keeps 640K to 1M write-through.
    cfg_write 0xc2, 0x12
    movl 0xa0000, %ebx
    movl $0x77777777, 0xa0000
    peek 0xa0000
    expect %eax, $0x77777777, 82
# LOCK_NW freezes the mode.
    cfg_write 0xc2, 0x06
    movl %cr0, %eax
    andl $0xdfffffff, %eax
    movl %eax, %cr0
    movl %cr0, %eax
    andl $0x20000000, %eax
    expect %eax, $0x20000000, 83
# Identity paging with write-back, then off again.
    movl $0x40000 + 7, 0x30000     # page directory
    xorl %ecx, %ecx
1:  movl %ecx, %eax
    shll $12, %eax
    orl $7, %eax
    movl %eax, 0x40000(,%ecx,4)
    incl %ecx
    cmpl $256, %ecx
    jne 1b
    movl $0x30000, %eax
    movl %eax, %cr3
    movl %cr0, %eax
    orl $0x80000000, %eax
    movl %eax, %cr0
    movl $300, %ecx
    xorl %edi, %edi
2:  call leaf
    movl %edi, 0x25000(,%ecx,4)
    loop 2b
    expect %edi, $300, 84
    expect 0x25004, $300, 85
    movl %cr0, %eax
    andl $0x7fffffff, %eax
    movl %eax, %cr0
    wbinvd
    peek 0x25004
    expect %eax, $300, 86
