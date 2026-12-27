# BIOS boot sector. All supported QEMU profiles expose CPUID.
.code16
.global _start
_start:
    cli
    xor %ax,%ax
    mov %ax,%ds
    mov %ax,%ss
    mov $0x7c00,%sp
    sti
    cld
    mov $3,%ax
    int $0x10
    mov $title,%si
    call puts
    xor %eax,%eax
    cpuid
    mov %ebx,vendor
    mov %edx,vendor+4
    mov %ecx,vendor+8
    mov $vendor,%si
    call puts
    mov $1,%eax
    cpuid
    mov %edx,features
    mov %al,model
    mov %ah,%al
    and $15,%al
    add $48,%al
    call emit
    mov $model_label,%si
    call puts
    mov model,%al
    shr $4,%al
    cmp $10,%al
    jb digit
    add $7,%al
digit:
    add $48,%al
    call emit
    mov $fpu,%si
    call puts
    mov $1,%eax
    call feature
    mov $mmx,%si
    call puts
    mov $0x800000,%eax
    call feature
    mov $prompt,%si
    call puts
input:
    xor %ah,%ah
    int $0x16
    cmp $13,%al
    jne echo
    mov $13,%al
    call emit
    mov $10,%al
echo:
    call emit
    jmp input
feature:
    test %eax,features
    mov $no,%si
    jz puts
    mov $yes,%si
puts:
    lodsb
    test %al,%al
    jz done
    call emit
    jmp puts
emit:
    mov $0xe,%ah
    mov $7,%bx
    int $0x10
done:
    ret
features: .long 0
model: .byte 0
model_label: .asciz "\r\n   Model        0x"
title: .asciz "\r\n   SYSTEM DIAGNOSTICS    /    CPUID leaf 1\r\n   ---------------------------------------\r\n\r\n   Vendor       "
vendor: .space 12
    .asciz "\r\n   Family       "
fpu: .asciz "\r\n   x87 FPU      "
mmx: .asciz "\r\n   MMX          "
yes: .asciz "present"
no: .asciz "absent"
prompt: .asciz "\r\n\r\n   Keyboard test - type below\r\n\r\n   > "
.org 510
.word 0xaa55
