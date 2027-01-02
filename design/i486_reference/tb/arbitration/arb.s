# Shared-memory program for one CPU and one second bus master. Real mode, 0000:8000.
# GEN = 86, 286, 386, 486 or 586 selects the instruction set, N is the number of loops,
# and SMC = 1 also copies code over cached lines and runs it.
    .intel_syntax noprefix
    .code16
.if GEN == 86
    .arch i8086
.elseif GEN == 286
    .arch i286
.else
    .arch pentium
.endif
    .set C1, 0x5000        # LOCK INC word, aligned
    .set C2, 0x5021        # LOCK ADD word, odd address
    .set C3, 0x5101        # LOCK INC dword, odd address, inside one line (386+)
    .set C4, 0x515e        # LOCK INC dword across a 16 and 32-byte line (386+)
    .set C5, 0x5190        # plain INC word: the control, it may lose counts
    .set SPIN, 0x5040      # spin lock byte taken with XCHG
    .set SV, 0x5061        # word changed only by the lock owner
    .set MX, 0x5080        # mailbox from the master: MX is written before MY
    .set MY, 0x50c0
    .set PX, 0x5201        # mailbox to the master
    .set PY, 0x5240
    .set TW, 0x5281        # odd word, both bytes equal
    .set ORDER, 0x5300     # errors seen by the CPU: order, torn word
    .set TORN, 0x5302
    .set COUNT, 0x5304     # the CPU's own count of LOCK INC C1
    .set BUF, 0x6000
    .globl _start
_start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 0x7000
    cld
.if GEN >= 486
    mov eax, cr0
    and eax, 0x9fffffff
    mov cr0, eax
.endif
    mov cx, offset N
next:
    mov ax, word ptr ds:[C1]       # bring the line into the cache
.if GEN == 286                     # the 80286 locks only XCHG, MOVS, INS, OUTS
    call take
.else
    lock inc word ptr ds:[C1]
.endif
    inc word ptr ds:[COUNT]
    inc word ptr ds:[C5]
.if GEN >= 386
    mov eax, dword ptr ds:[C3]
    lock inc dword ptr ds:[C3]
    mov eax, dword ptr ds:[C4]
    lock inc dword ptr ds:[C4]
.endif
.if GEN != 286
    lock add word ptr ds:[C2], 1
.endif
    mov ax, word ptr ds:[MY]
    mov bx, word ptr ds:[MX]
    sub bl, al                     # MX >= MY always holds in memory. Low bytes only: a BS8# word is not read atomically.
    jns 1f
    inc word ptr ds:[ORDER]
1:  mov ax, word ptr ds:[TW]
    cmp al, ah
    je 2f
    inc word ptr ds:[TORN]
2:  mov word ptr ds:[PX], cx       # counts down, so the master must see PX <= PY
    mov word ptr ds:[PY], cx
3:  mov al, 1
.if GEN == 86                      # the 8086 locks XCHG only with a LOCK prefix
    lock xchg byte ptr ds:[SPIN], al
.else
    xchg byte ptr ds:[SPIN], al
.endif
    test al, al
    jnz 3b
    inc word ptr ds:[SV]
    mov byte ptr ds:[SPIN], 0
    mov bx, cx                     # walk through aliases of the shared lines
    and bx, 7
    mov dl, cl
    mov cl, 4
    shl bx, cl
    shl bx, cl
    shl bx, cl
    shl bx, cl
    mov cl, dl
.if GEN >= 486
    mov ax, word ptr [bx + C1 + 0x1000]
    mov ax, word ptr [bx + MX + 0x1000]
    mov ax, word ptr [bx + C3 + 0x1000]
.endif
.if SMC                            # copy code over lines this CPU has read, then run it
    push cx
    mov si, offset tmpl
    mov di, offset BUF
    mov bx, cx
    and bx, 15
    add di, bx
    push di
    mov cx, offset tend - tmpl
4:  mov al, byte ptr [di]          # own the line first
    movsb
    loop 4b
    pop di
    call di
    pop cx
.endif
    dec cx
    jz fin
    jmp next
fin:
.if GEN >= 486
    wbinvd
.endif
    hlt
    jmp fin
.if GEN == 286
take:                              # C1 under its own XCHG lock
    mov al, 1
1:  xchg byte ptr ds:[C2 + 0x10], al
    test al, al
    jnz 1b
    inc word ptr ds:[C1]
    mov byte ptr ds:[C2 + 0x10], 0
    ret
.endif
.if SMC
tmpl:
    .rept 10
    lock inc word ptr ds:[C1]
    nop
    nop
    nop
    lock inc word ptr ds:[C1]
    nop
    nop
    nop
    nop
    nop
    nop
    .endr
    ret
tend:
    .word 0
.endif
