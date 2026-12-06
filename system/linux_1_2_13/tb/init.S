/* PID 1 smoke tests. Use the i386 Linux syscall ABI without a host libc. */
.section .text
.global _start
_start:
    movl $20, %eax                   /* getpid */
    int $0x80
    cmpl $1, %eax
    jne fail

    movl $5, %eax                    /* open root filesystem */
    movl $file_path, %ebx
    xorl %ecx, %ecx
    int $0x80
    testl %eax, %eax
    js fail
    movl %eax, %ebx
    movl $3, %eax                    /* read */
    movl $buffer, %ecx
    movl $4, %edx
    int $0x80
    cmpl $4, %eax
    jne fail
    cmpl $0x0064010b, buffer         /* a.out header of the installed shell. */
    jne fail
    movl $6, %eax
    int $0x80

    movl $45, %eax                   /* brk: allocate and touch two demand pages. */
    xorl %ebx, %ebx
    int $0x80
    movl %eax, %esi
    leal 8192(%eax), %ebx
    movl $45, %eax
    int $0x80
    cmpl %ebx, %eax
    jne fail
    movl $0x12345678, (%esi)
    movl $0x11223344, 4096(%esi)

    movl $2, %eax                    /* fork: verify copy-on-write. */
    int $0x80
    testl %eax, %eax
    js fail
    jz child
    movl %eax, %ebx
    movl $7, %eax                    /* waitpid */
    movl $status, %ecx
    xorl %edx, %edx
    int $0x80
    cmpl %ebx, %eax
    jne fail
    cmpl $0x2a00, status
    jne fail
    cmpl $0x12345678, (%esi)
    jne fail
    cmpl $0x11223344, 4096(%esi)
    jne fail

    movl $11, %eax                   /* exec the original Slackware shell. */
    movl $file_path, %ebx
    movl $shell_args, %ecx
    movl $environment, %edx
    int $0x80
fail:
    movl $4, %eax
    movl $1, %ebx
    movl $error, %ecx
    movl $error_len, %edx
    int $0x80
1:  jmp 1b

child:
    movl $0, (%esi)
    cmpl $0x11223344, 4096(%esi)
    jne fail
    movl $1, %eax
    movl $42, %ebx
    int $0x80
    jmp fail

.section .rodata
file_path: .asciz "/bin/sh"
shell_flag: .asciz "-c"
shell_command: .asciz "/bin/uname -r && /bin/uname -m && echo LINUX BRINGUP OK; while :; do :; done"
error: .ascii "LINUX BRINGUP FAILED\n"
.set error_len, . - error
.balign 4
shell_args: .long file_path, shell_flag, shell_command, 0
environment: .long 0

.section .bss
.balign 4
buffer: .skip 4
status: .skip 4
