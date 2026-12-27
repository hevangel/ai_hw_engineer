.code16
.arch i8086
.arch .8087
.intel_syntax noprefix
.global _start

_start:
    mov dx, offset msg_banner
    call print_str

    # ------------------------------------------------------------
    # Part A1: 8087 detection & FINIT default CW/SW
    # ------------------------------------------------------------
    fninit
    mov word ptr sw, 0x5A5A
    fnstsw word ptr sw
    fwait
    mov ax, word ptr sw
    test ax, 0x00FF
    jz 1f
    jmp fail_detect
1:

    mov word ptr cw, 0x0000
    fnstcw word ptr cw
    fwait
    cmp word ptr cw, 0x03FF
    je 1f
    jmp fail_detect
1:

    mov dx, offset msg_a1_ok
    call print_str

    # ------------------------------------------------------------
    # Part A2: Projective infinity (IC=0 after FINIT: +inf == -inf)
    # ------------------------------------------------------------
    fld1
    fldz
    fdivp st(1), st(0)       # ST(0) = +inf
    fld st(0)
    fchs                     # ST(0) = -inf, ST(1) = +inf
    fcompp
    fnstsw word ptr sw
    fwait
    mov ax, word ptr sw
    and ax, 0x4500           # C3, C2, C0
    cmp ax, 0x4000           # C3=1, C2=0, C0=0 => projective +inf == -inf
    je 1f
    jmp fail_proj
1:

    mov dx, offset msg_a2_ok
    call print_str

    # ------------------------------------------------------------
    # Part A3: Affine infinity (IC=1: -inf < +inf)
    # ------------------------------------------------------------
    fldcw word ptr cw_affine # 0x13FF
    fld1
    fldz
    fdivp st(1), st(0)       # +inf
    fld st(0)
    fchs                     # -inf
    fcompp
    fnstsw word ptr sw
    fwait
    fldcw word ptr cw_default
    mov ax, word ptr sw
    and ax, 0x4500
    cmp ax, 0x0100           # C3=0, C2=0, C0=1 => -inf < +inf
    je 1f
    jmp fail_aff
1:

    mov dx, offset msg_a3_ok
    call print_str

    # ------------------------------------------------------------
    # Part A4: FNDISI / FNENI (8087 CW bit 7 interrupt enable mask)
    # ------------------------------------------------------------
    fneni
    fnstcw word ptr cw
    fwait
    test word ptr cw, 0x0080
    jz 1f
    jmp fail_disi
1:

    fndisi
    fnstcw word ptr cw
    fwait
    test word ptr cw, 0x0080
    jnz 1f
    jmp fail_disi
1:

    mov dx, offset msg_a4_ok
    call print_str

    # ------------------------------------------------------------
    # Part A5: FNSTENV 14-byte real-mode environment
    # ------------------------------------------------------------
    fnstenv env_buf
    fwait
    cmp word ptr env_buf, 0x03FF
    je 1f
    jmp fail_env
1:

    mov dx, offset msg_a5_ok
    call print_str

    # ------------------------------------------------------------
    # Part B: Bill Savage Benchmark (2,499 iterations: a starts at 1.0)
    # a = tan(atan(exp(ln(sqrt(a*a))))) + 1.0
    # ------------------------------------------------------------
    fninit
    fld1                     # ST(0) = a = 1.0
    mov cx, 2499

savage_loop:
    # 1) sqrt(a * a)
    fmul st(0), st(0)
    fsqrt

    # 2) ln(x) = ln(2) * log2(x)
    fldln2
    fxch st(1)
    fyl2x

    # 3) exp(y) = 2^(y * log2(e)) with F2XM1 strictly in [0, 0.5]
    fldl2e
    fmulp st(1), st(0)       # ST(0) = t = y * log2(e)
    fldcw word ptr cw_floor  # RC = 01 (floor)
    fld st(0)
    frndint                  # ST(0) = n = floor(t), ST(1) = t
    fldcw word ptr cw_default
    fxch st(1)               # ST(0) = t, ST(1) = n
    fsub st(0), st(1)        # ST(0) = f = t - n in [0, 1)
    fmul dword ptr half      # ST(0) = f/2 in [0, 0.5]
    f2xm1                    # ST(0) = 2^(f/2) - 1
    fld1
    faddp st(1), st(0)       # ST(0) = 2^(f/2)
    fmul st(0), st(0)        # ST(0) = 2^f
    fscale                   # ST(0) = 2^f * 2^n = exp(y), ST(1) = n
    fstp st(1)               # pop n -> ST(0) = exp(y)

    # 4) atan(x) with FPATAN strictly in 0 <= ST(1) <= ST(0)
    fld1                     # ST(0) = 1.0, ST(1) = x
    fcom st(1)
    fnstsw word ptr sw
    fwait
    mov ax, word ptr sw
    and ax, 0x4500
    cmp ax, 0x0100           # ST(0) (1.0) < ST(1) (x)?
    jne atan_le_one
    fxch st(1)               # ST(0) = x, ST(1) = 1.0
    fpatan                   # ST(0) = atan(1.0 / x)
    fldpi
    fmul dword ptr half      # ST(0) = pi/2, ST(1) = atan(1/x)
    fsubrp st(1), st(0)      # ST(0) = pi/2 - atan(1/x)
    jmp atan_done
atan_le_one:
    fpatan                   # ST(0) = atan(x / 1.0)
atan_done:

    # 5) tan(theta) with FPTAN strictly in 0 <= theta <= pi/4
    fldpi
    fmul dword ptr quarter   # ST(0) = pi/4, ST(1) = theta
    fcom st(1)
    fnstsw word ptr sw
    fwait
    mov ax, word ptr sw
    and ax, 0x4500
    cmp ax, 0x0100           # ST(0) (pi/4) < ST(1) (theta)?
    jne tan_le_pi4
    fstp st(0)               # pop pi/4 -> ST(0) = theta
    fldpi
    fmul dword ptr half      # ST(0) = pi/2, ST(1) = theta
    fsubrp st(1), st(0)      # ST(0) = phi = pi/2 - theta in (0, pi/4)
    fptan                    # ST(0) = 1.0 (x), ST(1) = tan(phi) (y)
    fdivrp st(1), st(0)      # ST(0) = x / y = tan(theta)
    jmp tan_done
tan_le_pi4:
    fstp st(0)               # pop pi/4 -> ST(0) = theta
    fptan                    # ST(0) = 1.0 (x), ST(1) = tan(theta) (y)
    fdivp st(1), st(0)       # ST(0) = y / x = tan(theta)
tan_done:

    # 6) a = a + 1.0
    fld1
    faddp st(1), st(0)

    dec cx
    jz 1f
    jmp savage_loop
1:

    # Extract integer & 6-digit fractional part of ST(0)
    fldcw word ptr cw_floor
    fld st(0)
    frndint
    fldcw word ptr cw_default
    fistp dword ptr int_part
    fld st(0)
    fisub dword ptr int_part
    fmul dword ptr million
    fistp dword ptr frac_part

    # Handle frac_part == 1000000 carry (e.g. 2499.9999999 -> 2500.000000)
    mov ax, word ptr frac_part
    mov dx, word ptr frac_part + 2
    cmp dx, 0x000F
    jb no_frac_carry
    ja do_frac_carry
    cmp ax, 0x4240           # 1000000 = 0x000F4240
    jb no_frac_carry
do_frac_carry:
    sub ax, 0x4240
    sbb dx, 0x000F
    mov word ptr frac_part, ax
    mov word ptr frac_part + 2, dx
    add word ptr int_part, 1
    adc word ptr int_part + 2, 0
no_frac_carry:

    # Compute |a - 2500.0| * 1e9 and compare < 1e-3
    fsub dword ptr c2500
    fabs
    fld st(0)
    fcomp dword ptr tol_1e3
    fnstsw word ptr sw
    fwait
    fmul dword ptr billion
    fistp dword ptr err_ppb

    # Print "SAVAGE a=" + int_part + "." + frac_part + " err_ppb=" + err_ppb
    mov dx, offset msg_sav_pre
    call print_str
    mov ax, word ptr int_part
    mov dx, word ptr int_part + 2
    xor cx, cx
    call print_u32
    mov dl, '.'
    mov ah, 2
    int 0x21
    mov ax, word ptr frac_part
    mov dx, word ptr frac_part + 2
    mov cx, 6
    call print_u32
    mov dx, offset msg_sav_err
    call print_str
    mov ax, word ptr err_ppb
    mov dx, word ptr err_ppb + 2
    xor cx, cx
    call print_u32
    mov dx, offset msg_crlf
    call print_str

    mov ax, word ptr sw
    and ax, 0x4500
    cmp ax, 0x0100           # C0=1 => |a - 2500.0| < 1e-3
    jne fail_savage

    mov dx, offset msg_pass
    call print_str
    mov ax, 0x4C00
    int 0x21

fail_detect:
    mov dx, offset msg_f_det
    jmp die
fail_proj:
    mov dx, offset msg_f_proj
    jmp die
fail_aff:
    mov dx, offset msg_f_aff
    jmp die
fail_disi:
    mov dx, offset msg_f_disi
    jmp die
fail_env:
    mov dx, offset msg_f_env
    jmp die
fail_savage:
    mov dx, offset msg_f_sav
die:
    call print_str
    mov ax, 0x4C01
    int 0x21

# Print $-terminated string at DS:DX
print_str:
    mov ah, 0x09
    int 0x21
    ret

# Print unsigned 32-bit DX:AX; CX = min digits (0 = natural)
print_u32:
    push ax
    push bx
    push cx
    push dx
    push si
    xor si, si               # digit count
pu_loop:
    call div10_32            # DX:AX /= 10, remainder in BX
    add bl, '0'
    push bx
    inc si
    mov bx, ax
    or bx, dx
    jnz pu_loop
pu_pad:
    cmp si, cx
    jge pu_emit
    mov bx, '0'
    push bx
    inc si
    jmp pu_pad
pu_emit:
    pop dx
    mov ah, 0x02
    int 0x21
    dec si
    jnz pu_emit
    pop si
    pop dx
    pop cx
    pop bx
    pop ax
    ret

# Divide unsigned 32-bit DX:AX by 10 -> quotient DX:AX, remainder BX
div10_32:
    push cx
    mov cx, 10
    mov bx, ax
    mov ax, dx
    xor dx, dx
    div cx
    xchg ax, bx
    div cx
    mov cx, dx
    mov dx, bx
    mov bx, cx
    pop cx
    ret

.align 2
cw:         .word 0
sw:         .word 0
cw_default: .word 0x03FF
cw_floor:   .word 0x07FF
cw_affine:  .word 0x13FF
half:       .float 0.5
quarter:    .float 0.25
million:    .float 1000000.0
billion:    .float 1000000000.0
c2500:      .float 2500.0
tol_1e3:    .float 0.001
int_part:   .long 0
frac_part:  .long 0
err_ppb:    .long 0
env_buf:    .space 14, 0

msg_banner:  .ascii "8087 DETECT + SAVAGE (2500 ITERS)\r\n$"
msg_a1_ok:   .ascii "A1 DETECT/FINIT PASS\r\n$"
msg_a2_ok:   .ascii "A2 PROJ INF PASS\r\n$"
msg_a3_ok:   .ascii "A3 AFFINE INF PASS\r\n$"
msg_a4_ok:   .ascii "A4 FNDISI/FNENI PASS\r\n$"
msg_a5_ok:   .ascii "A5 FNSTENV PASS\r\n$"
msg_sav_pre: .ascii "SAVAGE a=$"
msg_sav_err: .ascii " err_ppb=$"
msg_crlf:    .ascii "\r\n$"
msg_pass:    .ascii "SAVAGE87 PASS\r\n$"
msg_f_det:   .ascii "FAIL A1 DETECT\r\n$"
msg_f_proj:  .ascii "FAIL A2 PROJ INF\r\n$"
msg_f_aff:   .ascii "FAIL A3 AFFINE INF\r\n$"
msg_f_disi:  .ascii "FAIL A4 FNDISI/FNENI\r\n$"
msg_f_env:   .ascii "FAIL A5 FNSTENV\r\n$"
msg_f_sav:   .ascii "FAIL SAVAGE\r\n$"
