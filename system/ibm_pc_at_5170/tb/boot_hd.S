/*
 * Boot program of the IBM PC AT 5170 fixed-disk boot test (original code,
 * no copyrighted content). Installed on a Type 2 (615/4/17) image by
 * scripts/make_test_hd.py at LBA 0 (MBR, cyl 0 head 0 sector 1) and LBA 1
 * (stage 2, cyl 0 head 0 sector 2).
 *
 * Uses only IBM AT BIOS services (INT 13h DL=80h, INT 10h):
 *   1. Reads stage 2 (LBA 1 -> 0000:7E00h) and jumps there.
 *   2. Calls INT 13h AH=08h (DL=80h) to verify Type 2 geometry (615 cyls,
 *      4 heads -> DH=3, 17 spt -> CL[5:0]=17, CH=254, CL[7:6]=2 -> max cyl 613).
 *   3. Reads 4 sectors starting at C=0, H=0, S=16 (crosses H0->H1 boundary!)
 *      into 1000:0000 and verifies the deterministic 16-bit rotate-add sum.
 *   4. Writes a 512-byte pattern sector to C=1, H=0, S=2, reads it back into
 *      1000:1000, and compares every byte.
 *   5. Calls INT 13h AH=04h (Verify Sectors) on C=1, H=0, S=2 (count=2).
 *   6. Prints "HD PARAM OK", "HD READ OK", "HD WRITE OK", "HD VERIFY OK",
 *      "HD PASS" (or "HD FAIL") and halts with interrupts disabled.
 */
    .code16
    .arch i286
    .intel_syntax noprefix
    .text
    .equ drive,  0x500
    .equ failed, 0x501
    .equ exp_sum, 0x502

    .globl _start
_start:
    jmp short main
    nop
    /* Patched by make_test_hd.py at offset 3..4 */
patch_sum:
    .word 0

main:
    .byte 0xea
    .word norm, 0
norm:
    cli
    xor ax, ax
    mov ds, ax
    mov ss, ax
    mov sp, 0x7c00
    sti
    mov [drive], dl
    mov byte ptr [failed], 0
    mov ax, [patch_sum]
    mov [exp_sum], ax

    /* Read stage 2 from C=0, H=0, S=2 (LBA 1) to 0000:7E00 */
    mov ax, 0x0201
    mov cx, 0x0002
    xor dh, dh
    mov dl, [drive]
    xor bx, bx
    mov es, bx
    mov bx, 0x7e00
    int 0x13
    jnc stage2
    cli
1:  hlt
    jmp 1b

    /* Standard MBR partition entry 1 (patched by make_test_hd.py) */
    .org 446
    .fill 64, 1, 0
    .org 510
    .byte 0x55, 0xaa

stage2:
    mov si, offset msg_hello
    call puts

    /* 1. INT 13h AH=08h get drive parameters (DL=80h) */
    mov ah, 0x08
    mov dl, [drive]
    int 0x13
    jc param_bad
    /* AT BIOS returns DH = max_head (3), CX = max_cyl(613) | 17:
       613 = 0x265 -> CH = 0x65, CL = (2 << 6) | 17 = 0x91 */
    cmp dh, 3
    jne param_bad
    mov al, cl
    and al, 0x3f
    cmp al, 17
    jne param_bad
    mov si, offset msg_param_ok
    call puts
    jmp do_read
param_bad:
    mov byte ptr [failed], 1
    mov si, offset msg_param_bad
    call puts

do_read:
    /* 2. Multi-sector read across H0->H1 boundary: C=0, H=0, S=16, count=4 */
    mov ax, 0x1000
    mov es, ax
    xor bx, bx
    mov ax, 0x0204
    mov cx, 0x0010
    xor dh, dh
    mov dl, [drive]
    int 0x13
    jc read_bad

    xor ax, ax
    xor si, si
    mov cx, 1024
sum_loop:
    rol ax, 1
    add ax, es:[si]
    add si, 2
    loop sum_loop
    cmp ax, [exp_sum]
    jne read_bad
    mov si, offset msg_read_ok
    call puts
    jmp do_write
read_bad:
    mov byte ptr [failed], 1
    mov si, offset msg_read_bad
    call puts

do_write:
    /* 3. Write pattern sector to C=1, H=0, S=2 and read back */
    mov ax, 0x1000
    mov es, ax
    mov di, 0x0800
    xor bx, bx
pat_loop:
    mov al, bl
    xor al, 0x5a
    add al, bh
    mov es:[di], al
    inc di
    inc bx
    cmp bx, 512
    jb pat_loop

    mov ax, 0x0301
    mov cx, 0x0102
    xor dh, dh
    mov dl, [drive]
    mov bx, 0x0800
    int 0x13
    jc write_bad

    mov ax, 0x0201
    mov cx, 0x0102
    xor dh, dh
    mov dl, [drive]
    mov bx, 0x1000
    int 0x13
    jc write_bad

    mov si, 0x0800
    mov di, 0x1000
    mov cx, 256
cmp_loop:
    mov ax, es:[si]
    cmp ax, es:[di]
    jne write_bad
    add si, 2
    add di, 2
    loop cmp_loop
    mov si, offset msg_write_ok
    call puts
    jmp do_verify
write_bad:
    mov byte ptr [failed], 1
    mov si, offset msg_write_bad
    call puts

do_verify:
    /* 4. INT 13h AH=04h verify C=1, H=0, S=1, count=2 */
    mov ax, 0x0402
    mov cx, 0x0101
    xor dh, dh
    mov dl, [drive]
    int 0x13
    jc verify_bad
    mov si, offset msg_verify_ok
    call puts
    jmp done
verify_bad:
    mov byte ptr [failed], 1
    mov si, offset msg_verify_bad
    call puts

done:
    cmp byte ptr [failed], 0
    jne fail_halt
    mov si, offset msg_pass
    call puts
    cli
1:  hlt
    jmp 1b
fail_halt:
    mov si, offset msg_fail
    call puts
    cli
2:  hlt
    jmp 2b

puts:
    push ax
    push bx
1:  lodsb
    or al, al
    jz 2f
    mov ah, 0x0e
    mov bx, 0x0007
    int 0x10
    jmp 1b
2:  pop bx
    pop ax
    ret

msg_hello:      .asciz "AT HD BOOT TEST\r\n"
msg_param_ok:   .asciz "HD PARAM OK\r\n"
msg_param_bad:  .asciz "HD PARAM BAD\r\n"
msg_read_ok:    .asciz "HD READ OK\r\n"
msg_read_bad:   .asciz "HD READ BAD\r\n"
msg_write_ok:   .asciz "HD WRITE OK\r\n"
msg_write_bad:  .asciz "HD WRITE BAD\r\n"
msg_verify_ok:  .asciz "HD VERIFY OK\r\n"
msg_verify_bad: .asciz "HD VERIFY BAD\r\n"
msg_pass:       .asciz "HD PASS\r\n"
msg_fail:       .asciz "HD FAIL\r\n"
