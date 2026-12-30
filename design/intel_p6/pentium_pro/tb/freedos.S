/* Minimal real-mode BIOS for the FreeDOS 1.3 floppy loader.
   The original boot sector starts at 0000:7c00. The test bench starts
   at 1000:0000 and jumps here before the loader reuses low memory. */
.intel_syntax noprefix
.code16
.section .text
start:
    cli
.ifdef PACKAGE
    /* The reset vector is aliased at FFFFFFF0h. Cache main memory
       only after the far jump has reloaded the real-mode CS base. */
    mov ecx, 0x2ff
    xor edx, edx
    mov eax, 0x806
    wrmsr
    mov eax, 0x10
    mov cr0, eax
.endif
    xor ax, ax
    mov ss, ax
    mov sp, 0x7c00
    mov ds, ax
    mov es, ax
    mov word ptr [4], offset check
    mov word ptr [6], cs
    mov word ptr [0x40], offset video
    mov word ptr [0x42], cs
    mov word ptr [0x4c], offset disk
    mov word ptr [0x4e], cs
    mov word ptr [0x64], offset fail
    mov word ptr [0x66], cs
.ifdef KERNEL
    mov word ptr [0x413], 640
    mov word ptr [0x48], offset memory
    mov word ptr [0x4a], cs
.endif
.ifdef SHELL
    mov word ptr [0x410], 0x21
    mov word ptr [0x44], offset equipment
    mov word ptr [0x46], cs
    mov word ptr [0x58], offset keyboard
    mov word ptr [0x5a], cs
    mov word ptr [0x68], offset time
    mov word ptr [0x6a], cs
    mov word ptr [0x54], offset extended
    mov word ptr [0x56], cs
.endif
.ifdef PACKAGE
    /* Read sector zero through the same BIOS service as the guest. */
    mov ax, 0x201
    mov bx, 0x7c00
    mov cx, 1
    xor dx, dx
    int 0x13
    jc fail
.endif
    mov eax, 0x600
    mov dr0, eax
    mov eax, 0x401
    mov dr7, eax
    xor dx, dx
    cld
    ljmp 0, 0x7c00

.ifdef KERNEL
memory:
    mov ax, 640
    iret
/* Ignore loader progress dots until the full kernel has been checked. */
cursor: .word 0xffff
.ifndef SHELL
banner: .ascii "FreeDOS kernel 2043"
end_banner:
.endif
.endif
.ifdef SHELL
.include "tb/freedos_shell.inc"
.else
video:
    cmp ah, 0x0e
    jne fail
.ifdef KERNEL
    cmp word ptr cs:[cursor], 0xffff
    je video_done
    push bx
    mov bx, cs:[cursor]
    cmp al, cs:[bx+banner]
    je match
    test bx, bx
    jnz fail
    pop bx
    iret
match:
    inc bx
    mov cs:[cursor], bx
    pop bx
    cmp word ptr cs:[cursor], end_banner - banner
    je success
video_done:
.endif
    iret

.endif

/* Read CHS sectors from the mapped prefix of the pinned image.
   Geometry is 18 sectors per track, two heads. */
disk:
.ifdef SHELL
    test ah, ah
    jz reset_disk
    test dl, dl
    jnz absent
    cmp ah, 8
    je geometry
    cmp ah, 2
    je read
absent:
    mov ah, 1
    stc
    retf 2
geometry:
    mov bx, 4
    mov cx, 0x4f12
    mov dx, 0x0101
reset_disk:
    xor ah, ah
    retf 2
read:
    mov cs:[count], al
.else
    cmp ax, 0x0201
    jne fail
    test dl, dl
    jnz fail
.endif
    pusha
    push ds
    movzx ax, ch
    imul ax, ax, 36
    movzx si, dh
    imul si, si, 18
    add ax, si
    movzx si, cl
    add ax, si
    dec ax
.ifdef SHELL
    movzx cx, byte ptr cs:[count]
    test cx, cx
    jz fail
    add cx, ax
    cmp cx, 641
.else
    cmp ax, 1536
.endif
    jae fail
    shl ax, 5
.ifdef SHELL
    add ax, 0xa000
.else
    add ax, 0x4000
.endif
    mov ds, ax
    xor si, si
    mov di, bx
.ifdef SHELL
    movzx cx, byte ptr cs:[count]
    shl cx, 7
.else
    mov cx, 128
.endif
    rep movsd
    pop ds
    popa
    push bp
    mov bp, sp
    and word ptr ss:[bp+6], 0xfffe
    pop bp
    xor ah, ah
    iret

/* Stop before the first kernel instruction via an execution breakpoint.
   Compare the whole file against a separate FAT12 extraction. */
check:
.ifdef KERNEL
    push bp
.endif
    mov bp, sp
.ifdef KERNEL
    add bp, 2
    pushad
    push ds
    push es
.endif
    cmp word ptr [bp], 0
    jne fail
    cmp word ptr [bp+2], 0x60
    jne fail
    mov ax, 0x60
    mov ds, ax
.ifdef SHELL
    mov ax, cs
.else
    mov ax, 0x3000
.endif
    mov es, ax
    xor si, si
    mov di, 0x1000
    mov cx, 46485
    cld
    repe cmpsb
    jne fail
.ifdef KERNEL
    mov word ptr cs:[cursor], 0
    xor eax, eax
    mov dr7, eax
    pop es
    pop ds
    popad
    pop bp
    iret
.endif
success:
    hlt
fail:
    cli
    hlt
