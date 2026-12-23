# Self-checking real-mode ROM for the Cx486SLC/DLC pin tops.
# Ports of the testbench:
#   E0h out32 report a result        E4h out32 watch an address (clears count)
#   E6h in16  bus reads seen         E8h out32 external master writes there
#   EAh out8  pins: b0 KEN# high, b1 pulse FLUSH#, b2 assert A20M#, b3 HOLD
.code16
.macro report
    outl %eax, $0xe0
.endm
.macro watch addr
    movl $\addr, %eax
    outl %eax, $0xe4
.endm
.macro count
    inw $0xe6, %ax
    movzwl %ax, %eax
    report
.endm
.macro dma value
    movl $\value, %eax
    outl %eax, $0xe8
.endm
.macro pins value
    movb $\value, %al
    outb %al, $0xea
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
    xorl %eax, %eax
    inb $0x23, %al
.endm

.globl _start
_start:
    xorw %ax, %ax
    movw %ax, %ds
    movw %ax, %ss
    movw $0x7000, %sp
    # 1-2: RESET values of EDX and CR0.
    movl %edx, %eax
    report
    movl %cr0, %eax
    report
    # 3: Cyrix 5/2 test, flags unchanged by DIV.
    xorw %ax, %ax
    sahf
    movw $5, %ax
    movb $2, %bl
    divb %bl
    lahf
    movzbl %ah, %eax
    report
    # 4: no CPUID, so #UD with the faulting IP.
    movw $ud_handler, 6*4
    movw %cs, 6*4+2
cpuid_at:
    cpuid
    # 5-6: configuration reset values.
    cfg_read 0xc0
    report
    cfg_read 0xc6
    report
    # 7: a second port 23h access goes off chip.
    xorl %eax, %eax
    inb $0x23, %al
    report
    # 8: an index outside C0h-CFh stays off chip.
    cfg_read 0x10
    report
    # 9: after RESET nothing is cacheable (NCR1 = 4 GBytes).
    movl %cr0, %eax
    andl $0x9fffffff, %eax
    movl %eax, %cr0
    movl $0x11223344, 0x2000
    watch 0x2000
    movl 0x2000, %ebx
    movl 0x2000, %ebx
    count
    # Release region 1.
    cfg_write 0xc6, 0x00
    cfg_read 0xc6
    report
    # 11-13: miss, hit, then write-through keeps the line current.
    watch 0x2000
    movl 0x2000, %ebx
    movl 0x2000, %ebx
    count
    movl $0x55667788, 0x2000
    watch 0x2000
    movl 0x2000, %eax
    report
    count
    # 14-16: an external master leaves a stale line until INVD.
    dma 0xcafef00d
    movl 0x2000, %eax
    report
    invd
    movl 0x2000, %eax
    report
    count
    # 17-18: CR0.CD stops fills but not hits.
    movl %cr0, %eax
    orl $0x40000000, %eax
    movl %eax, %cr0
    watch 0x2000
    movl 0x2000, %eax
    movl 0x2100, %eax
    movl 0x2100, %eax
    count
    watch 0x2100
    movl 0x2100, %eax
    movl 0x2100, %eax
    count
    movl %cr0, %eax
    andl $0xbfffffff, %eax
    movl %eax, %cr0
    # 19: without KEN# a byte read fills only that byte.
    invd
    watch 0x2000
    movb 0x2001, %al
    movb 0x2001, %al
    movl 0x2000, %eax
    count
    # 20-21: FLUSH# is ignored until CCR0 enables it.
    movl 0x2000, %eax
    dma 0x01020304
    pins 2
    movl 0x2000, %eax
    report
    cfg_write 0xc0, 0x10
    pins 2
    movl 0x2000, %eax
    report
    # 22: a non-cacheable 4 KByte region 2 at 3000h.
    cfg_write 0xc9, 0x31
    watch 0x3000
    movl 0x3000, %eax
    movl 0x3000, %eax
    count
    # 23-24: NC0 (first 64 KBytes of each MByte) and NC1 (640K-1M).
    cfg_write 0xc0, 0x01
    watch 0x0800
    movl 0x0800, %eax
    movl 0x0800, %eax
    count
    cfg_write 0xc0, 0x02
    movw $0xa000, %ax
    movw %ax, %es
    watch 0xa0000
    movl %es:0, %eax
    movl %es:0, %eax
    count
    # 25-28: KEN# gates fills and widens them to the bus width.
    cfg_write 0xc0, 0x08
    invd
    pins 1
    watch 0x2200
    movl 0x2200, %eax
    movl 0x2200, %eax
    count
    pins 0
    watch 0x2200
    movb 0x2200, %al
    count
    movb 0x2201, %al
    count
    movl 0x2200, %eax
    count
    # 29: two-way keeps lines 1 KByte apart.
    cfg_write 0xc0, 0x00
    invd
    watch 0x2400
    movl 0x2000, %eax
    movl 0x2400, %eax
    movl 0x2000, %eax
    movl 0x2400, %eax
    count
    # 30-31: LRU. A, B, A, C evicts B.
    invd
    movl 0x2008, %eax
    movl 0x2208, %eax
    movl 0x2008, %eax
    movl 0x2408, %eax
    watch 0x2008
    movl 0x2008, %eax
    count
    watch 0x2208
    movl 0x2208, %eax
    count
    # 32: direct mapped, the same pair conflicts.
    cfg_write 0xc0, 0x40
    watch 0x2400
    movl 0x2000, %eax
    movl 0x2400, %eax
    movl 0x2000, %eax
    movl 0x2400, %eax
    count
    # 33-34: BARB flushes on hold acknowledge; without it the line stays.
    cfg_write 0xc0, 0x00
    movl $0x0badcafe, 0x2000
    movl 0x2000, %eax
    dma_setup:
    watch 0x2000
    dma 0x12345678
    pins 8
    movl 0x2000, %eax
    report
    cfg_write 0xc0, 0x20
    pins 8
    movl 0x2000, %eax
    report
    # 35-36: A20M# only when enabled; it masks address bit 20.
    movl $0xaaaa5555, 0x0500
    movw $0xffff, %ax
    movw %ax, %es
    movl $0x99990000, %es:0x0510
    cfg_write 0xc0, 0x00
    pins 4
    movl %es:0x0510, %eax
    report
    cfg_write 0xc0, 0x04
    movl %es:0x0510, %eax
    report
    pins 0
    # 37-39: 486 instructions.
    movl $0x11223344, %eax
    bswap %eax
    report
    movl $5, 0x2500
    movl $3, %eax
    xaddl %eax, 0x2500
    movl 0x2500, %ebx
    shll $16, %eax
    orl %ebx, %eax
    report
    movl $8, %eax
    movl $9, %ebx
    lock cmpxchgl %ebx, 0x2500
    movl 0x2500, %eax
    report
    # End marker.
    movl $0x600dc0de, %eax
    report
    cli
    hlt

ud_handler:
    pushw %bp
    movw %sp, %bp
    xorl %eax, %eax
    movw 2(%bp), %ax
    subw $cpuid_at, %ax
    addl $0x0d000000, %eax
    report
    addw $2, 2(%bp)
    popw %bp
    iretw

.org 0xfff0
    .byte 0xea
    .word _start, 0xf000
.org 0x10000
