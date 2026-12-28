/* Boot stub: configures the 420TX, then hands over to the BIOS, which knows
 * nothing about this chip set. scripts/patch_bios.py puts it in unused space
 * of the pinned Bochs BIOS and points the reset vector at it. It sizes DRAM,
 * shadows the system and VGA BIOS and turns the caches and posting on. */

.equ AT, 0xA400             /* offset in F000h; the link address is FA400h */
.equ BIOS_ENTRY, 0xE05B     /* where the BIOS's own reset vector goes */
.equ SAVED_EDX, 0x7000      /* scratch below the boot sector */
.equ TOP_MB, 0x7004
.equ ROWS, 0x7010
.equ STACK, 0x7C00

.include "fw/chip.inc"

.section .text
.code16
.globl _start
_start:
    cli
    cld
    mov %edx, %ebp          /* the reset signature, for the BIOS */
    mov $0xCF8, %dx         /* open the configuration window */
    mov $0x10, %al
    out %al, %dx
    mov $0xCFA, %dx
    xor %al, %al
    out %al, %dx
    mov $CDC + 0x52, %dx
    in %dx, %al
    test $1, %al
    jz cold
    /* a processor reset with the chip set still set up: only the L1 is off */
    mov %cr0, %eax
    and $0x9FFFFFFF, %eax
    mov %eax, %cr0
    jmp leave
cold:
    lgdtl %cs:(gdt_pointer - _start + AT)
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
    mov $STACK, %esp
    mov %ebp, SAVED_EDX
    size_dram

    /* copy each ROM into the DRAM under it, then read it from there */
    config CDC, 0x59, 0x2F  /* F segment: writes to DRAM */
    mov $0xF0000, %esi
    mov %esi, %edi
    mov $0x4000, %ecx
    rep movsl
    config CDC, 0x59, 0x5F  /* reads from DRAM, write protected */
    config CDC, 0x5A, 0x22  /* C0000-C7FFF, the VGA BIOS */
    mov $0xC0000, %esi
    mov %esi, %edi
    mov $0x2000, %ecx
    rep movsl
    config CDC, 0x5A, 0x55

    enable_caches
    mov SAVED_EDX, %ebp

    mov $0x20, %ax          /* 64 KB data segments, as real mode has */
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    ljmp $0x18, $(back - _start + AT)

.code16
back:
    mov %cr0, %eax
    and $0xFE, %al
    mov %eax, %cr0
    ljmp $0xF000, $(real - _start + AT)
real:
    xor %ax, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
leave:
    mov $0xCF8, %dx         /* close the window */
    xor %al, %al
    out %al, %dx
    mov %ebp, %edx
    ljmp $0xF000, $BIOS_ENTRY

.align 8
gdt:
    .quad 0
    .quad 0x00CF9A000000FFFF    /* 08h: flat 32-bit code */
    .quad 0x00CF92000000FFFF    /* 10h: flat data */
    .quad 0x00009A0F0000FFFF    /* 18h: 16-bit code at F0000h */
    .quad 0x000092000000FFFF    /* 20h: 16-bit data */
gdt_pointer:
    .word 39
    .long gdt
