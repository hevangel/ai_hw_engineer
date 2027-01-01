/* Deterministic BIOS services for the shell fixture. No physical
   timer, keyboard or display is attached to this CPU bench. */
equipment:
    mov ax, 0x21
    iret
/* Advance the BIOS tick count while DOS polls for startup keys.
   Offer VER and Enter only once the first prompt has appeared. */
keyboard:
    push ds
    push ax
    xor ax, ax
    mov ds, ax
    inc dword ptr [0x46c]
    pop ax
    pop ds
    push bp
    mov bp, sp
    push bx
    mov bx, cs:[key_index]
    cmp bx, end_keys - keys
    jae no_key
    test ah, ah
    jz consume
    cmp ah, 1
    jne fail
    jmp available
consume:
    add word ptr cs:[key_index], 2
available:
    and word ptr [bp+6], 0xffbf
    mov ax, cs:[keys+bx]
    pop bx
    pop bp
    iret
no_key:
    cmp ah, 1
    jne fail
    or word ptr [bp+6], 0x40
    pop bx
    pop bp
    iret
key_index: .word 0xffff
keys: .word 0x2f76, 0x1265, 0x1372, 0x1c0d
end_keys:
/* Fixed RTC and a software tick counter. */
time:
    cmp ah, 3
    je rtc_set
    cmp ah, 5
    je rtc_set
    cmp ah, 1
    je set_ticks
    cmp ah, 2
    je rtc_time
    cmp ah, 4
    je rtc_date
    cmp ah, 0
    jne fail
    inc word ptr cs:[ticks]
    mov dx, cs:[ticks]
    xor ax, ax
    xor cx, cx
    iret
set_ticks:
    mov cs:[ticks], dx
    iret
rtc_time:
    mov cx, 0x1200
    xor dx, dx
    retf 2
rtc_date:
    mov cx, 0x1995
    mov dx, 0x1101
    clc
    retf 2
rtc_set:
    clc
    retf 2
ticks: .word 0
count: .byte 0
extended:
    mov ah, 0x86
    stc
    retf 2

video:
    cmp ah, 0x0f
    jne teletype
    mov ax, 0x5003
    xor bh, bh
    iret
teletype:
    cmp ah, 1
    je video_done
    cmp ah, 2
    je video_done
    cmp ah, 3
    jne print_char
    mov cx, 0x0607
    mov dx, 4
    iret
print_char:
    cmp ah, 0x0e
    jne fail
.ifdef PACKAGE
    out 0xe9, al
.endif
    cmp word ptr cs:[cursor], 0xffff
    je video_done
    push bx
    mov bx, cs:[cursor]
    cmp word ptr cs:[key_index], end_keys - keys
    jne prompt
    cmp byte ptr cs:[verified], 0
    jne prompt
    /* Ignore the version printed before the command was entered. */
    cmp al, cs:[bx+version]
    jne mismatch
    inc bx
    cmp bx, version_end - version
    jne advance
    mov byte ptr cs:[verified], 1
    jmp mismatch
prompt:
    cmp al, cs:[bx+drive]
    jne mismatch
    inc bx
    cmp bx, drive_end - drive
    jne advance
    cmp byte ptr cs:[verified], 1
    # The larger L2 can retain all modified lines through the second
    # prompt. Require actual bus writebacks before the success HLT.
.ifdef FLUSH_ON_SUCCESS
    jne first_prompt
    wbinvd
    jmp success
first_prompt:
.else
    je success
.endif
    cmp word ptr cs:[key_index], 0xffff
    jne fail
    mov word ptr cs:[key_index], 0
mismatch:
    xor bx, bx
advance:
    mov cs:[cursor], bx
    pop bx
video_done:
    iret
verified: .byte 0
drive: .ascii "A:\134>"
drive_end:
version: .ascii "FreeCom version 0.85a"
version_end:
