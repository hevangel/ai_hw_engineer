/* Minimal real-mode BIOS for the FreeDOS 1.3 floppy loader.
   The original boot sector starts at 0000:7c00. The test bench starts
   at 1000:0000 and jumps here before the loader reuses low memory. */
.intel_syntax noprefix
.code16
.section .text
start:
    cli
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
banner: .ascii "FreeDOS kernel 2043"
end_banner:
.endif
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

/* Read one CHS sector from the mapped prefix of the pinned image.
   Geometry is 18 sectors per track, two heads. */
disk:
    cmp ax, 0x0201
    jne fail
    test dl, dl
    jnz fail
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
    cmp ax, 1536
    jae fail
    shl ax, 5
    add ax, 0x4000
    mov ds, ax
    xor si, si
    mov di, bx
    mov cx, 128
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
    mov ax, 0x3000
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
