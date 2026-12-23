# Directed reset-ROM program for tb_am5x86. Real mode unless noted; DS=ES=SS=0.
# TB ports (dword): E0 result, E4 command, E8 straps in, EC snoop status in,
# F0 address out / memory word in, F4 sleeping device, F8 event counters in,
# FC byte stream, C8 number of SMI entries seen.
    .code16
    .set RESULT, 0xe0
    .set CMD, 0xe4
    .set STRAPS, 0xe8
    .set SNOOP, 0xec
    .set PEEK, 0xf0
    .set DEVICE, 0xf4
    .set EVENTS, 0xf8
    .set STREAM, 0xfc
    .set PHASE, 0x7000          # progress across SRESET
    .set MODE, 0x7004           # SMI handler action
    .set LOG, 0x7010            # values left by the SMI handler
    .set UDCOUNT, 0x7080
    .set NMICOUNT, 0x7084
    .set INTRCOUNT, 0x7088
    .set SMICOUNT, 0x708c
    .set LINE, 0x8000           # cached test area

    .macro fail_if cond, code
    j\cond 9f
    jmp 8f
9:  mov $\code, %bp
    jmp failed
8:
    .endm
    .macro expect_mem addr, value, code
    cmpl $\value, \addr
    fail_if ne, \code
    .endm
    .macro command op
    push %eax
    mov $\op, %eax
    out %eax, $CMD
    pop %eax
    .endm
    .macro peek addr                   # %eax = external memory
    mov $\addr, %eax
    out %eax, $PEEK
    in $PEEK, %eax
    .endm
    .macro snoop addr, op              # %eax = 1 when HITM# answered
    mov $\addr, %eax
    out %eax, $PEEK
    mov $\op, %eax
    out %eax, $CMD
7:  in $SNOOP, %eax
    test %eax, %eax
    jns 7b
    and $1, %eax
    .endm

    .globl _start
_start:
    # Keep the reset EDX. The cache is still off after RESET.
    mov %edx, %esi
    xor %eax, %eax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov $0x6000, %sp
    in $STRAPS, %eax
    mov %eax, %edi              # bit 0 write-back, bit 1 tripled
    cmpl $0x51, PHASE
    je after_sreset
    cmpl $0x52, PHASE
    je after_shutdown

    # ---- reset signature (19751C section 9)
    mov $0x4e4, %eax
    test $2, %edi
    jz 1f
    mov $0x484, %eax
1:  test $1, %edi
    jz 1f
    or $0x10, %eax
1:  cmp %eax, %esi
    fail_if ne, 0x01
    mov %cr0, %eax
    cmp $0x60000010, %eax
    fail_if ne, 0x02

    # ---- vectors
    movw $ud_handler, 6*4
    movw $0xf000, 6*4+2
    movw $nmi_handler, 2*4
    movw $0xf000, 2*4+2
    movw $intr_handler, 0x20*4
    movw $0xf000, 0x20*4+2
    movl $0, UDCOUNT
    movl $0, NMICOUNT
    movl $0, INTRCOUNT
    movl $0, SMICOUNT
    movl $0, MODE

    # ---- CPUID and EFLAGS.ID
    pushfl
    pop %eax
    test $0x200000, %eax
    fail_if nz, 0x03
    or $0x200000, %eax
    push %eax
    popfl
    pushfl
    pop %eax
    test $0x200000, %eax
    fail_if z, 0x04
    xor %eax, %eax
    stc
    cpuid
    fail_if nc, 0x05            # flags unchanged
    cmp $1, %eax
    fail_if ne, 0x06
    cmp $0x68747541, %ebx
    fail_if ne, 0x07
    cmp $0x69746e65, %edx
    fail_if ne, 0x08
    cmp $0x444d4163, %ecx
    fail_if ne, 0x09
    mov $1, %eax
    cpuid
    cmp %esi, %eax
    fail_if ne, 0x0a
    mov %ebx, %eax
    or %ecx, %eax
    fail_if nz, 0x0b
    cmp $1, %edx
    fail_if ne, 0x0c
    mov $2, %eax
    cpuid
    or %ebx, %eax
    or %ecx, %eax
    or %edx, %eax
    fail_if nz, 0x0d

    # ---- RSM outside SMM and the 386 LOADALL opcode raise #UD
    movw $1f, %bx
    .byte 0x0f, 0xaa
1:  cmpl $1, UDCOUNT
    fail_if ne, 0x0e
    movw $1f, %bx
    .byte 0x0f, 0x07
1:  cmpl $2, UDCOUNT
    fail_if ne, 0x0f

    # ---- cache size detection, 19720C Figure 5-1
    mov $2, %ebx
    .byte 0x0f, 0x26, 0xeb      # mov %ebx, %tr5
    .byte 0x0f, 0x24, 0xe0      # mov %tr4, %eax
    xor $0x800, %eax
    .byte 0x0f, 0x26, 0xe0      # mov %eax, %tr4
    mov $1, %ebx
    .byte 0x0f, 0x26, 0xeb
    push %eax
    mov $2, %ebx
    .byte 0x0f, 0x26, 0xeb
    .byte 0x0f, 0x24, 0xe0
    pop %ebx
    and $0x08, %bh
    and $0x08, %ah
    cmp %ah, %bh
    fail_if e, 0x10             # equal means 8 Kbytes

    # ---- cache test write and read, set A5h, entry 2 (section 8.3)
    xor %ecx, %ecx
1:  mov %ecx, %ebx
    shl $2, %ebx
    .byte 0x0f, 0x26, 0xeb      # TR5: fill buffer doubleword
    mov %ecx, %eax
    imul $0x11111111, %eax, %eax
    add $0x01020304, %eax
    .byte 0x0f, 0x26, 0xd8      # mov %eax, %tr3
    inc %ecx
    cmp $4, %ecx
    jne 1b
    mov $0x00345400, %eax       # tag 00345h, valid
    .byte 0x0f, 0x26, 0xe0
    mov $0x00040a59, %ebx       # modified, set A5h, entry 2, write
    .byte 0x0f, 0x26, 0xeb
    mov $0x00080a5a, %ebx       # extended view, read
    .byte 0x0f, 0x26, 0xeb
    .byte 0x0f, 0x24, 0xe0
    mov %eax, %edx
    mov $0x00000a5a, %ebx       # tag view, read
    .byte 0x0f, 0x26, 0xeb
    .byte 0x0f, 0x24, 0xe0
    mov %eax, %ecx
    and $0xfffffc00, %eax
    cmp $0x00345400, %eax
    fail_if ne, 0x11
    mov %ecx, %eax
    and $0x78, %eax
    cmp $0x20, %eax             # only way 2 valid
    fail_if ne, 0x12
    test $1, %edi
    jz 2f
    and $0x7ff00000, %edx       # STn and ST2 modified
    cmp $0x42000000, %edx
    fail_if ne, 0x13
2:  xor %ecx, %ecx
1:  mov %ecx, %ebx
    shl $2, %ebx
    .byte 0x0f, 0x26, 0xeb
    .byte 0x0f, 0x24, 0xda      # mov %tr3, %edx
    mov %ecx, %eax
    imul $0x11111111, %eax, %eax
    add $0x01020304, %eax
    cmp %edx, %eax
    fail_if ne, 0x14
    inc %ecx
    cmp $4, %ecx
    jne 1b
    mov $3, %ebx                # flush
    .byte 0x0f, 0x26, 0xeb
    mov $0x00000a5a, %ebx
    .byte 0x0f, 0x26, 0xeb
    .byte 0x0f, 0x24, 0xe0
    test $0x7f8, %eax           # valid, LRU and set valid bits clear
    fail_if nz, 0x15

    mov %cr0, %eax
    and $0x9fffffff, %eax
    mov %eax, %cr0              # cache on

    # ---- internal clock multiplier: a loop that runs from the cache. The
    # bench counts CLK between the two commands and rejects bus cycles.
    push %edi
    mov $0x9000, %di
    mov $rate_loop, %si
    mov $rate_loop_end - rate_loop, %cx
    cld
    rep movsb %cs:(%si), %es:(%di)
    pop %edi
    lcall $0, $0x9000
    jmp 1f
    .balign 16
rate_loop:
    mov $2, %bx                 # first pass loads the cache
2:  mov $1000, %cx
    mov $30, %eax
    cmp $1, %bx
    jne 3f
    out %eax, $CMD
3:  dec %cx
    jnz 3b
    mov $31, %eax
    cmp $1, %bx
    jne 4f
    out %eax, $CMD
4:  dec %bx
    jnz 2b
    lret
    .balign 16
rate_loop_end:
1:
    # ---- MESI transitions seen from the bus
    movl $0x11110000, LINE
    mov LINE, %eax              # read miss fills
    movl $0x22220000, LINE
    peek LINE
    test $1, %edi
    jz wt_mesi
    cmp $0x11110000, %eax       # E to M: nothing on the bus
    fail_if ne, 0x20
    snoop LINE, 1
    cmp $1, %eax
    fail_if ne, 0x21
    peek LINE
    cmp $0x22220000, %eax       # written back
    fail_if ne, 0x22
    snoop LINE, 1               # now shared: no HITM#
    cmp $0, %eax
    fail_if ne, 0x23
    movl $0x33330000, LINE      # shared write goes to the bus
    peek LINE
    cmp $0x33330000, %eax
    fail_if ne, 0x24
    movl $0x44440000, LINE      # and the line stays shared
    peek LINE
    cmp $0x44440000, %eax
    fail_if ne, 0x25
    snoop LINE, 2               # INV: invalid, a write misses to the bus
    cmp $0, %eax
    fail_if ne, 0x26
    movl $0x55550000, LINE
    peek LINE
    cmp $0x55550000, %eax
    fail_if ne, 0x27
    mov LINE, %eax              # exclusive, then snooped shared
    snoop LINE, 1
    cmp $0, %eax
    fail_if ne, 0x28
    movl $0x66660000, LINE
    peek LINE
    cmp $0x66660000, %eax
    fail_if ne, 0x29
    # WB/WT# low during the fill makes the line shared
    command 10
    mov LINE+0x40, %eax
    command 11
    movl $0x01010101, LINE+0x40
    peek LINE+0x40
    cmp $0x01010101, %eax
    fail_if ne, 0x2a
    # Modified line, INV snoop: written back and invalid
    mov LINE+0x80, %eax
    movl $0x02020202, LINE+0x84
    snoop LINE+0x80, 2
    cmp $1, %eax
    fail_if ne, 0x2b
    peek LINE+0x84
    cmp $0x02020202, %eax
    fail_if ne, 0x2c
    movl $0x03030303, LINE+0x84
    peek LINE+0x84
    cmp $0x03030303, %eax
    fail_if ne, 0x2d
    # Locked access to a modified line: copied back, then on the bus
    mov LINE+0xc0, %eax
    movl $0x10, LINE+0xc0
    lock incl LINE+0xc0
    peek LINE+0xc0
    cmp $0x11, %eax
    fail_if ne, 0x2e
    # Replacement: five lines of one set, the first modified
    mov LINE+0x100, %eax
    movl $0x77770000, LINE+0x100
    mov LINE+0x1100, %eax
    mov LINE+0x2100, %eax
    mov LINE+0x3100, %eax
    peek LINE+0x100
    cmp $0x77770000, %eax
    fail_if e, 0x2f
    mov LINE+0x4100, %eax
    peek LINE+0x100
    cmp $0x77770000, %eax
    fail_if ne, 0x30
    # WBINVD writes back; INVD drops modified data
    mov LINE+0x200, %eax
    movl $0x0a0a0a0a, LINE+0x200
    in $EVENTS, %eax
    mov %eax, %esi
    wbinvd
    in $EVENTS, %eax
    sub %esi, %eax
    cmp $0x00000011, %eax       # one Write-back and one Flush cycle
    fail_if ne, 0x31
    peek LINE+0x200
    cmp $0x0a0a0a0a, %eax
    fail_if ne, 0x32
    mov LINE+0x200, %eax
    movl $0x0b0b0b0b, LINE+0x200
    in $EVENTS, %eax
    mov %eax, %esi
    invd
    in $EVENTS, %eax
    sub %esi, %eax
    cmp $0x00000010, %eax
    fail_if ne, 0x33
    cmpl $0x0a0a0a0a, LINE+0x200
    fail_if ne, 0x34
    # FLUSH#: two acknowledge cycles after the write-back
    movl $0x0c0c0c0c, LINE+0x200
    in $EVENTS, %eax
    mov %eax, %esi
    command 6
    nop
    in $EVENTS, %eax
    sub %esi, %eax
    cmp $0x00001100, %eax
    fail_if ne, 0x35
    peek LINE+0x200
    cmp $0x0c0c0c0c, %eax
    fail_if ne, 0x36
    jmp smm_tests
wt_mesi:
    cmp $0x22220000, %eax       # every write reaches the bus
    fail_if ne, 0x40
    snoop LINE, 1               # INV ignored: any hit invalidates
    cmp $0, %eax
    fail_if ne, 0x41
    command 13                  # change memory behind the cache
    cmpl $0x5a5a5a5a, LINE
    fail_if ne, 0x42
    in $EVENTS, %eax
    mov %eax, %esi
    command 13
    movl $0, LINE+0x10          # still cached: old value
    cmpl $0x5a5a5a5a, LINE
    fail_if ne, 0x43
    command 6                   # FLUSH# in write-through mode: no cycles
    nop
    in $EVENTS, %eax
    cmp %esi, %eax
    fail_if ne, 0x44
    cmpl $0x5b5b5b5b, LINE
    fail_if ne, 0x45

    # ---- SMM
smm_tests:
    command 12                  # open SMRAM and install the handler
    mov $0x3000, %ax
    mov %ax, %es
    mov $0x8000, %edi
    mov $smi_handler, %si
    mov $smi_handler_end - smi_handler, %cx
    cld
    rep movsb %cs:(%si), %es:(%di)
    wbinvd                      # SMRAM is overlaid
    command 14
    xor %ax, %ax
    mov %ax, %es

    # I/O write trap; the handler changes EAX in the state image
    movl $1, MODE
    mov $0x1234, %ebx
    mov $3, %eax
    out %eax, $CMD
    cmp $0xfeedf00d, %eax
    fail_if ne, 0x50
    cmpl $1, SMICOUNT
    fail_if ne, 0x51
    expect_mem LOG, 0x00e40002, 0x52          # I/O trap word: port E4h, write
    expect_mem LOG+4, 0x00030000, 0x53        # revision identifier
    expect_mem LOG+8, 0x00030000, 0x54        # SMBASE
    expect_mem LOG+12, 0x00003000, 0x55       # CS selector
    expect_mem LOG+16, 0x00000000, 0x56       # restart slots
    expect_mem LOG+20, 0x00000002, 0x57       # EFLAGS in SMM
    expect_mem LOG+24, 0x00001234, 0x58       # EBX passes into SMM

    # I/O read restart: the device answers after the handler wakes it
    movl $2, MODE
    command 20                  # device asleep
    xor %eax, %eax
    in $DEVICE, %eax
    cmp $0x12345678, %eax
    fail_if ne, 0x59
    expect_mem LOG, 0x00f40003, 0x5a

    # REP OUTSB restart: the byte that raised SMI# is sent again
    movl $3, MODE
    movl $0x44434241, 0x7100
    command 18
    mov $0x7100, %si
    mov $4, %cx
    mov $STREAM, %dx
    rep outsb
    test %cx, %cx
    fail_if nz, 0x5b
    cmp $0x7104, %si
    fail_if ne, 0x5c
    in $STREAM, %eax
    cmp $0x42424344, %eax       # last four bytes B B C D
    fail_if ne, 0x5d
    expect_mem LOG, 0x00fc0002, 0x5e

    # SMI# in HALT; the handler keeps the restart slot at 1 the first time
    # (HALT again, NMI ends it) and clears it the second time.
    movl $4, MODE
    movl $0, NMICOUNT
    in $EVENTS, %eax
    mov %eax, %esi
    command 7                   # SMI# after HALT, NMI after the next HALT
    hlt
    cmpl $1, NMICOUNT
    fail_if ne, 0x5f
    expect_mem LOG+16, 0x00010000, 0x60
    in $EVENTS, %eax
    sub %esi, %eax
    cmp $0x00020000, %eax       # two HALT cycles
    fail_if ne, 0x61
    movl $5, MODE
    command 21                  # SMI# after HALT only
    hlt
    cmpl $1, NMICOUNT
    fail_if ne, 0x62

    # NMI during SMM waits for RSM
    movl $6, MODE
    command 3
    nop
    cmpl $2, NMICOUNT
    fail_if ne, 0x63
    expect_mem LOG+28, 1, 0x64  # count seen at the end of the handler

    # A second SMI# during SMM is latched and served after RSM
    movl $0, SMICOUNT
    movl $7, MODE
    command 3
    nop
    nop
    cmpl $2, SMICOUNT
    fail_if ne, 0x65

    # SMBASE relocation to 48000h (section 7.7.6)
    mov $0x4000, %ax
    mov %ax, %es
    mov $0x8000, %di
    mov $smi_handler, %si
    mov $smi_handler_end - smi_handler, %cx
    cld
    rep movsb %cs:(%si), %es:(%di)
    xor %ax, %ax
    mov %ax, %es
    movl $8, MODE
    command 3
    nop
    expect_mem LOG+8, 0x00030000, 0x66
    movl $1, MODE
    command 3
    nop
    expect_mem LOG+8, 0x00040000, 0x67
    expect_mem LOG+12, 0x00003000, 0x68       # CS selector does not follow

    # ---- Stop Grant (section 5)
    in $EVENTS, %eax
    mov %eax, %esi
    command 4                   # STPCLK#, NMI held through its release
    nop
    nop
    nop
    nop
    in $EVENTS, %eax
    sub %esi, %eax
    cmp $0x00100000, %eax
    fail_if ne, 0x70
    cmpl $3, NMICOUNT
    fail_if ne, 0x71
    # STPCLK# in HALT: Stop Grant, a new HALT cycle, then INTR
    in $EVENTS, %eax
    mov %eax, %esi
    command 9
    sti
    hlt
    cli
    in $EVENTS, %eax
    sub %esi, %eax
    cmp $0x00120000, %eax
    fail_if ne, 0x72
    cmpl $1, INTRCOUNT
    fail_if ne, 0x73

    # ---- INTR at every point of x87 memory operands. The unit pops its stack
    # before it hands a store operand over, so the core may not abandon the
    # instruction there (Quake 1.06 stopped at an FSTP). Runs from the cache.
    mov %cs, %ax
    mov %ax, %ds
    mov $x87_loop, %si
    mov $0x9100, %di
    mov $x87_loop_end - x87_loop, %cx
    rep movsb
    xor %ax, %ax
    mov %ax, %ds
    fninit
    fldpi
    fstpt 0x7140
    movl $0, INTRCOUNT
    command 23                  # INTR again and again
    sti
    lcall $0, $0x9100
    cli
    command 24
    test %eax, %eax
    fail_if nz, 0x8b
    fnstsw %ax
    test $0x3841, %ax           # stack balanced, no invalid operation
    fail_if nz, 0x8c
    cmpl $100, INTRCOUNT
    fail_if b, 0x8d
    jmp 1f
    .balign 16
x87_loop:
    mov $600, %cx
2:  fldt 0x7140
    fld %st(0)
    fstpt 0x7150
    fstpl 0x7160
    fildl 0x7140
    fistpll 0x7168
    mov 0x7140, %eax
    xor 0x7150, %eax
    mov 0x7144, %edx
    xor 0x7154, %edx
    or %edx, %eax
    mov 0x7164, %edx
    xor $0x400921fb, %edx
    or %edx, %eax
    mov 0x7168, %edx
    xor 0x7140, %edx
    or %edx, %eax
    jnz 3f
    dec %cx
    jnz 2b
3:  lret
x87_loop_end:
1:
    # ---- SMI# from protected mode, ring 3, paging on
    mov $0x5000, %di
    mov $gdt, %si
    mov $gdt_end - gdt, %cx
    rep movsb %cs:(%si), %es:(%di)
    mov $0x10000 >> 4, %ax
    mov %ax, %es
    xor %di, %di
    movl $0x11007, %es:(%di)    # page directory
    mov $1, %cx
1:  add $4, %di
    movl $0, %es:(%di)
    inc %cx
    cmp $1024, %cx
    jne 1b
    mov $0x7, %eax              # page table: 1 Mbyte identity, user
    mov $0x1000, %di
1:  mov %eax, %es:(%di)
    add $0x1000, %eax
    add $4, %di
    cmp $0x100007, %eax
    jne 1b
    xor %ax, %ax
    mov %ax, %es
    lgdtl %cs:gdt_pointer
    lidtl %cs:idt_pointer
    mov $0x10000, %eax
    mov %eax, %cr3
    mov %cr0, %eax
    or $0x80000001, %eax
    mov %eax, %cr0
    ljmpl $0x08, $protected + 0xf0000
    .code32
protected:
    mov $0x10, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov $0x6000, %esp
    movl $0x5400, 0x5304        # TSS: ESP0, SS0
    movl $0x10, 0x5308
    movw $104, 0x5366
    mov $0x28, %ax
    ltr %ax
    movl $0, 0x5100+0x30*8      # int 30h gate, DPL 3
    movw $ring0_return, 0x5100+0x30*8
    movw $0x08, 0x5100+0x30*8+2
    movw $0xee00, 0x5100+0x30*8+4
    movw $0x000f, 0x5100+0x30*8+6
    movl $1, MODE
    pushl $0x23
    pushl $0x6800
    pushl $0x3202               # IOPL 3, IF
    pushl $0x1b
    pushl $ring3 + 0xf0000
    mov $0x23, %ax
    mov %ax, %ds
    mov %ax, %es
    iretl
ring3:
    movl $0, 0x5018             # wreck the GDT entries of ring 3: only the
    movl $0, 0x5020             # descriptor caches can bring us back
    mov $0x5a5a, %esi
    mov $3, %eax
    out %eax, $CMD              # SMI#
    nop
    cmp $0xfeedf00d, %eax
    jne 1f
    cmp $0x5a5a, %esi
    jne 1f
    mov %cs, %ax
    cmp $0x1b, %ax
    jne 1f
    pushfl
    pop %eax
    and $0x3200, %eax
    cmp $0x3200, %eax
    jne 1f
    movl $0x600d, 0x7110
    int $0x30
1:  mov $0xdead0074, %eax
    out %eax, $RESULT
    jmp .
ring0_return:
    cmpl $0x600d, 0x7110
    je 1f
    mov $0xdead0075, %eax
    out %eax, $RESULT
1:  mov %cr0, %eax              # the saved CR0 had PG and PE
    and $0x80000001, %eax
    cmp $0x80000001, %eax
    je 1f
    mov $0xdead0076, %eax
    out %eax, $RESULT
1:  # ---- SRESET (section 6) from protected mode with a modified line
    fldl %cs:fpu_value + 0xf0000
    mov 0x8300, %eax
    movl $0x0d0d0d0d, 0x8300
    mov $0x200000, %eax
    movl $0x51, 0x7000
    mov $5, %eax
    out %eax, $CMD
    hlt
    .code16

after_sreset:
    mov %cr0, %eax
    cmp $0x00000010, %eax       # CD and NW kept at 0, all else reset
    fail_if ne, 0x80
    mov $1, %eax
    cpuid
    cmp %esi, %eax              # DX after SRESET is the signature
    fail_if ne, 0x81
    pushfl
    pop %eax
    test $0x200000, %eax
    fail_if nz, 0x82
    peek LINE+0x300
    test $1, %edi
    jz 1f
    cmp $0x0d0d0d0d, %eax       # still only in the cache
    fail_if e, 0x83
    snoop LINE+0x300, 1
    cmp $1, %eax
    fail_if ne, 0x84
    peek LINE+0x300
1:  cmp $0x0d0d0d0d, %eax
    fail_if ne, 0x85
    fstpl 0x7120                # x87 registers survive
    expect_mem 0x7124, 0x400921fb, 0x86
    # SMBASE survives; the handler asks for an illegal SMBASE
    movl $0x52, PHASE
    movl $9, MODE
    lidtl %cs:idt_real
    command 22                  # SMI#, then SRESET after the shutdown cycle
    nop
    mov $0x87, %bp
    jmp failed

after_shutdown:
    expect_mem LOG+8, 0x00040000, 0x88
    in $EVENTS, %eax
    shr $24, %eax
    and $15, %eax
    cmp $1, %eax                # one shutdown cycle
    fail_if ne, 0x89
    # Write-back mode: FLUSH# is served before SMI#
    movl $1, MODE
    test $1, %edi
    jz 1f
    movl $0x53, PHASE
    mov LINE+0x400, %eax
    movl $0x0e0e0e0e, LINE+0x400
    command 15                  # FLUSH# and SMI# together
    nop
    in $SNOOP, %eax             # bit 1: flush acknowledged before SMIACT#
    test $2, %eax
    fail_if z, 0x8a
1:  mov $0x600d, %eax
    out %eax, $RESULT
    jmp .

failed:
    movzwl %bp, %eax
    or $0xdead0000, %eax
    out %eax, $RESULT
    jmp .

ud_handler:                     # continue at BX
    incl %cs:0                  # ROM write is ignored
    push %ds
    push $0
    pop %ds
    incl UDCOUNT
    pop %ds
    add $2, %sp
    push %bx
    iret
nmi_handler:
    incl %ss:NMICOUNT
    iret
intr_handler:
    incl %ss:INTRCOUNT
    iret

# ---- SMI handler, position independent, entered at SMBASE+8000h
smi_handler:
    mov %cs:0xff04, %eax
    mov %eax, LOG
    mov %cs:0xfefc, %eax
    mov %eax, LOG+4
    mov %cs:0xfef8, %eax
    mov %eax, LOG+8
    xor %eax, %eax
    mov %cs, %ax
    mov %eax, LOG+12
    mov %cs:0xff00, %eax
    mov %eax, LOG+16
    xor %eax, %eax
    mov %ax, %ss                # SS base 0 already; give it a stack
    mov $0x4f00, %sp
    pushfl
    pop %eax
    and $0xfffff72a, %eax       # not the arithmetic flags
    mov %eax, LOG+20
    mov %ebx, LOG+24
    incl SMICOUNT
    mov MODE, %eax
    cmp $1, %al
    jne 1f
    movl $0xfeedf00d, %cs:0xffd0 # EAX slot
    jmp smi_exit
1:  cmp $2, %al
    jne 1f
    movb $0xff, %cs:0xff00
    xor %eax, %eax
    out %eax, $DEVICE           # wake the device
    jmp smi_exit
1:  cmp $3, %al
    jne 1f
    movb $0xff, %cs:0xff00
    jmp smi_exit
1:  cmp $4, %al                 # leave HALT restart as it is
    je smi_exit
    cmp $5, %al
    jne 1f
    movw $0, %cs:0xff02
    jmp smi_exit
1:  cmp $6, %al
    jne 1f
    mov $8, %eax
    out %eax, $CMD              # NMI now
    nop
    nop
    nop
    mov NMICOUNT, %eax
    mov %eax, LOG+28
    jmp smi_exit
1:  cmp $7, %al
    jne 1f
    movl $1, MODE
    mov $3, %eax
    out %eax, $CMD              # SMI# inside SMM
    nop
    nop
    nop
    cmpl $1, SMICOUNT
    je smi_exit
    movl $0x99, SMICOUNT
    jmp smi_exit
1:  cmp $8, %al
    jne 1f
    movl $0x40000, %cs:0xfef8
    jmp smi_exit
1:  cmp $9, %al
    jne smi_exit
    movl $0x41000, %cs:0xfef8   # not 32-Kbyte aligned
smi_exit:
    .byte 0x0f, 0xaa            # rsm
smi_handler_end:

    .balign 8
gdt:
    .quad 0
    .quad 0x00cf9b000000ffff    # 08 ring 0 code
    .quad 0x00cf93000000ffff    # 10 ring 0 data
    .quad 0x00cffb000000ffff    # 18 ring 3 code
    .quad 0x00cff3000000ffff    # 20 ring 3 data
    .quad 0x0000890053000067    # 28 TSS at 5300h
gdt_end:
gdt_pointer:
    .word gdt_end - gdt - 1
    .long 0x5000
idt_pointer:
    .word 0x31 * 8 - 1
    .long 0x5100
idt_real:
    .word 0x3ff
    .long 0
    .balign 8
fpu_value:
    .double 3.141592653589793

    .org 0xfff0
    ljmp $0xf000, $_start
    .org 0x10000
