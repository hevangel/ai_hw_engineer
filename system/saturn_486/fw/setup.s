/* Set-up firmware for the saturn_486 board: a 64 KB ROM that configures the
 * 420TX from reset as a board's BIOS would, then checks memory, interrupts and
 * DMA with everything on. Messages go to I/O port 402h. Linked at F0000h.
 * Register use follows the chips' specifications in design/intel_420tx. */

.equ DEBUG, 0x402
.equ DEVICE, 0x0E0          /* the testbench's DMA device */
.equ CDC, 0xC000            /* configuration window: device 0 */
.equ SIO, 0xC200            /* device 2 */

.equ TICKS, 0x7000
.equ TOP_MB, 0x7004
.equ ROWS, 0x7010           /* five row sizes in MB */
.equ IDT, 0x6000
.equ STACK, 0x70000

.macro say text
    jmp 901f
900: .asciz "\text"
901: mov $900b, %esi
    call puts
.endm
.macro config dev, reg, value
    mov $\dev + \reg, %dx
    mov $\value, %al
    out %al, %dx
.endm
.macro check flags, code
    j\flags 902f
    mov $\code, %eax
    jmp fail
902:
.endm

.section .text
.code16
.globl _start
_start:
    cli
    cld
    mov %cs, %ax
    mov %ax, %ds
    lgdtl gdt_pointer - _start
    mov %cr0, %eax
    or $1, %al
    mov %eax, %cr0
    ljmpl $0x08, $protected

.code32
protected:
    mov $0x10, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov $STACK, %esp            /* DRAM row 0 is 2 MB after reset */
    say "SATURN SETUP\n"

/* ---- PCI: open the window, scan bus 0 --------------------------------- */
    mov $0xCF8, %dx
    mov $0x10, %al
    out %al, %dx
    mov $0xCFA, %dx
    xor %al, %al
    out %al, %dx
    xor %ebx, %ebx              /* device */
    xor %edi, %edi              /* devices found */
scan:
    mov %ebx, %edx
    shl $8, %edx
    add $0xC000, %edx
    in %dx, %eax
    cmp $0xFFFFFFFF, %eax
    je 2f
    inc %edi
    say "PCI "
    mov %bl, %al
    call hex2
    say " "
    mov %ebx, %edx
    shl $8, %edx
    add $0xC000, %edx
    in %dx, %eax
    call hex8
    say "\n"
2:  inc %ebx
    cmp $16, %ebx
    jne scan
    cmp $2, %edi
    check e, 0x10
    mov $CDC, %dx
    in %dx, %eax
    cmp $0x04838086, %eax
    check e, 0x11
    mov $SIO, %dx
    in %dx, %eax
    cmp $0x04848086, %eax
    check e, 0x12

/* ---- DRAM: size the five rows ------------------------------------------
 * A row is opened to 32 MB; parts of 9 or 10 address bits repeat every 2 or
 * 8 MB. An empty row reads all ones. */
    xor %ebp, %ebp              /* MB found so far */
    xor %ebx, %ebx              /* row */
row:
    mov %ebx, %ecx              /* rows ebx..4 end 32 MB above the base */
    mov %ebp, %eax
    add $32, %eax
    cmp $255, %eax
    jbe open
    mov $255, %eax
open:
    mov $CDC + 0x60, %edx
    add %ecx, %edx
    out %al, %dx
    inc %ecx
    cmp $5, %ecx
    jne open
    mov %ebp, %esi              /* probe address: base + 4 KB */
    shl $20, %esi
    add $0x1000, %esi
    movl $0x11111111, (%esi)
    xor %eax, %eax
    cmpl $0x11111111, (%esi)
    jne sized
    movl $0x22222222, 0x200000(%esi)
    mov $2, %eax
    cmpl $0x22222222, (%esi)
    je sized
    movl $0x88888888, 0x800000(%esi)
    mov $8, %eax
    cmpl $0x88888888, (%esi)
    je sized
    mov $32, %eax
sized:
    mov %eax, ROWS(,%ebx,4)
    add %eax, %ebp
    mov %ebp, %eax
    mov $CDC + 0x60, %edx
    add %ebx, %edx
    out %al, %dx
    inc %ebx
    cmp $5, %ebx
    jne row
    mov $CDC + 0x60, %edx       /* close the rows not yet written */
    mov %ebp, TOP_MB
    say "DRAM "
    mov %ebp, %eax
    call hex2
    say " MB, rows "
    xor %ebx, %ebx
3:  mov ROWS(,%ebx,4), %eax
    call hex2
    say " "
    inc %ebx
    cmp $5, %ebx
    jne 3b
    say "\n"
    test %ebp, %ebp
    check nz, 0x20

/* ---- shadow F0000h: read the ROM, write DRAM, then run from DRAM ------- */
    config CDC, 0x59, 0x2F      /* F segment: writes to DRAM, reads to PCI */
    mov $0xF0000, %esi
    mov %esi, %edi
    mov $0x4000, %ecx
    rep movsl
    config CDC, 0x59, 0x5F      /* reads from DRAM, cacheable, no writes */
    movl $0, 0xF0000            /* must not change */
    cmpl $0, 0xF0000
    check ne, 0x30
    say "SHADOW\n"

/* ---- caches and posting ------------------------------------------------ */
    config CDC, 0x52, 0x02      /* write back, off: flush the random SRAMs */
    wbinvd
    config CDC, 0x52, 0x07      /* on */
    config CDC, 0x50, 0x04      /* L1 allowed */
    mov %cr0, %eax
    and $0x9FFFFFFF, %eax       /* CD and NW off */
    mov %eax, %cr0
    config CDC, 0x0D, 0xF0      /* latency timer: ISA writes are slow */
    config CDC, 0x53, 0x0B      /* CPU posting, read around write */
    config CDC, 0x54, 0x03      /* PCI posting, CPU to PCI bursts */
    config SIO, 0x44, 0x10      /* MEMCS#: ISA DMA reaches DRAM */
    mov $CDC + 0x52, %dx
    in %dx, %al
    cmp $0xE7, %al
    check e, 0x40
    say "CACHE AND POSTING ON\n"

/* ---- memory: dense low block, then every 4 KB up to the top ------------ */
    mov $0x10000, %edi
4:  mov %edi, %eax
    xor $0x5A5A5A5A, %eax
    mov %eax, (%edi)
    add $4, %edi
    cmp $0x60000, %edi
    jne 4b
    mov $0x10000, %edi
5:  mov %edi, %eax
    xor $0x5A5A5A5A, %eax
    cmp (%edi), %eax
    check e, 0x50
    add $4, %edi
    cmp $0x60000, %edi
    jne 5b
    mov TOP_MB, %ebp
    shl $20, %ebp
    mov $0x100000, %edi
6:  mov %edi, %eax
    xor $0xA5A5A5A5, %eax
    mov %eax, 0x123 * 4(%edi)
    add $0x1000, %edi
    cmp %ebp, %edi
    jb 6b
    mov $0x100000, %edi
7:  mov %edi, %eax
    xor $0xA5A5A5A5, %eax
    cmp 0x123 * 4(%edi), %eax
    check e, 0x51
    add $0x1000, %edi
    cmp %ebp, %edi
    jb 7b
    movl $0x44332211, 0x20000   /* bytes into a cached, posted dword */
    movb $0xAA, 0x20001
    movw $0xBBCC, 0x20002
    cmpl $0xBBCCAA11, 0x20000
    check e, 0x52
    say "MEMORY\n"

/* ---- consecutive writes to PCI: posted, and burst to the VGA window ---- */
    mov $0xA0000, %edi
    movl $0x13121110, (%edi)
    movl $0x17161514, 4(%edi)
    movl $0x1B1A1918, 8(%edi)
    movl $0x1F1E1D1C, 12(%edi)
    cmpl $0x13121110, (%edi)
    check e, 0x60
    cmpl $0x1F1E1D1C, 12(%edi)
    check e, 0x61
    say "PCI BURST\n"

/* ---- timer interrupt through the 8259, over PCI ------------------------ */
    mov $IDT, %edi              /* vector 8 = IRQ 0 */
    mov $tick, %eax
    mov %ax, 64(%edi)
    movw $0x08, 66(%edi)
    movw $0x8E00, 68(%edi)
    shr $16, %eax
    mov %ax, 70(%edi)
    lidt idt_pointer
    movl $0, TICKS
    .irp pv, 0x2011, 0x2108, 0x2104, 0x2101, 0xA011, 0xA170, 0xA102, 0xA101, 0x21FE, 0xA1FF, 0x4334, 0x4000, 0x4004
    mov $(\pv >> 8), %dx
    mov $(\pv & 0xFF), %al
    out %al, %dx
    .endr
    sti
    mov $2000000, %ecx
8:  cmpl $3, TICKS
    jae 9f
    loop 8b
9:  cli
    mov $0x21, %dx
    mov $0xFF, %al
    out %al, %dx
    cmpl $3, TICKS
    check ae, 0x70
    say "TIMER\n"

/* ---- ISA DMA with the caches on ----------------------------------------
 * The buffer is cached, then written by DMA: L1 must be invalidated and L2
 * updated. Then the processor changes it and DMA reads the dirty lines. */
.equ BUFFER, 0x30000
    mov $BUFFER, %edi
    mov $0xEEEEEEEE, %eax
    mov $16, %ecx
    rep stosl
    mov $BUFFER, %esi
    mov $16, %ecx
    rep lodsl
    mov $0x46, %bl              /* single, write to memory, channel 2 */
    call dma
    mov $BUFFER, %esi
    xor %ecx, %ecx
1:  mov %cl, %al
    xor $0x5C, %al
    cmpb (%esi,%ecx), %al
    check e, 0x80
    inc %ecx
    cmp $64, %ecx
    jne 1b
    say "DMA WRITE\n"
    xor %ecx, %ecx
2:  mov %cl, %al
    add $7, %al
    mov %al, BUFFER(%ecx)
    inc %ecx
    cmp $64, %ecx
    jne 2b
    mov $0x4A, %bl              /* single, read from memory, channel 2 */
    call dma
    mov $DEVICE + 1, %dx        /* the device's sum of what it got */
    in %dx, %al
    cmp $((63 * 64 / 2 + 7 * 64) & 0xFF), %al
    check e, 0x81
    say "DMA READ\n"

/* ---- write everything back and look again with the L2 off -------------- */
    wbinvd
    config CDC, 0x52, 0x02
    cmpl $0xBBCCAA11, 0x20000
    check e, 0x90
    cmpl $(0x10000 ^ 0x5A5A5A5A), 0x10000
    check e, 0x91
    say "SETUP PASS\n"
    jmp halt

fail:
    push %eax
    say "SETUP FAIL "
    pop %eax
    call hex2
    say "\n"
halt:
    cli
    hlt
    jmp halt

/* Program channel 2 for 64 bytes at BUFFER in mode BL, run it, wait for the
 * 8237's terminal count. */
dma:
    .irp pv, 0x0D00, 0xD6C0, 0xD400, 0x0C00
    mov $(\pv >> 8), %dx
    mov $(\pv & 0xFF), %al
    out %al, %dx
    .endr
    mov $0x04, %dx
    mov $(BUFFER & 0xFF), %al
    out %al, %dx
    mov $((BUFFER >> 8) & 0xFF), %al
    out %al, %dx
    mov $0x05, %dx
    mov $63, %al
    out %al, %dx
    xor %al, %al
    out %al, %dx
    mov $0x81, %dx
    mov $(BUFFER >> 16), %al
    out %al, %dx
    mov $0x481, %dx
    xor %al, %al
    out %al, %dx
    mov $0x0B, %dx
    mov %bl, %al
    out %al, %dx
    mov $0x0A, %dx
    mov $2, %al
    out %al, %dx
    mov $DEVICE, %dx            /* request */
    out %al, %dx
    mov $100000, %ecx
1:  mov $0x08, %dx
    in %dx, %al
    test $0x04, %al
    jnz 2f
    loop 1b
    mov $0x82, %eax
    jmp fail
2:  ret

tick:
    push %eax
    incl TICKS
    mov $0x20, %al
    out %al, $0x20
    pop %eax
    iret

puts:
    push %eax
    push %edx
    mov $DEBUG, %dx
1:  lodsb
    test %al, %al
    jz 2f
    out %al, %dx
    jmp 1b
2:  pop %edx
    pop %eax
    ret
hex8:
    push %eax
    shr $16, %eax
    call hex4
    pop %eax
hex4:
    push %eax
    shr $8, %eax
    call hex2
    pop %eax
hex2:
    push %eax
    shr $4, %al
    call hex1
    pop %eax
hex1:
    push %eax
    push %edx
    and $0x0F, %al
    add $'0', %al
    cmp $'9', %al
    jbe 1f
    add $7, %al
1:  mov $DEBUG, %dx
    out %al, %dx
    pop %edx
    pop %eax
    ret

.align 8
gdt:
    .quad 0
    .quad 0x00CF9A000000FFFF    /* 08h: flat 32-bit code */
    .quad 0x00CF92000000FFFF    /* 10h: flat data */
gdt_pointer:
    .word 23
    .long gdt
idt_pointer:
    .word 9 * 8 - 1
    .long IDT

.org 0xFFF0
.code16
    ljmp $0xF000, $0
.org 0x10000
