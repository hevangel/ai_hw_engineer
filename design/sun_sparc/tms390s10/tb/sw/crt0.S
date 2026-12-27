! Boot vector table and 7-window spill/fill trap handlers for TI TMS390S10
! (SPARC V8, NWINDOWS=7, TBR=0x00000000)

    .section ".vectors", "ax"
    .globl _start
_start:
    ! tt = 0x00: Reset
    ba reset_entry
    nop
    nop
    nop

    ! tt = 0x01..0x04
    .align 16
trap_01: ba unexpected_trap; nop; nop; nop
trap_02: ba unexpected_trap; nop; nop; nop
trap_03: ba unexpected_trap; nop; nop; nop
trap_04: ba unexpected_trap; nop; nop; nop

    ! tt = 0x05: Window Overflow (7-window spill)
    .align 16
trap_05:
    ba window_overflow_trap
    nop
    nop
    nop

    ! tt = 0x06: Window Underflow (7-window fill)
    .align 16
trap_06:
    ba window_underflow_trap
    nop
    nop
    nop

    ! Reserve space up to 0x0100 for remaining vectors
    .align 256

    .text
reset_entry:
    ! Set PSR: S=1, PS=1, ET=1, CWP=0 (impl/ver RO = 0x41)
    mov 0x0E0, %g1
    wr  %g1, %g0, %psr
    nop
    nop
    nop

    ! Set WIM = 0x02 (window 1 invalid guard window)
    mov 0x02, %g1
    wr  %g1, %g0, %wim
    nop
    nop
    nop

    ! Set TBR = 0x00000000
    wr  %g0, %g0, %tbr
    nop
    nop
    nop

    ! Clear %y
    wr  %g0, %g0, %y

    ! Set initial stack pointer (8-byte aligned inside 256 KiB RAM)
    sethi %hi(0x0003F000), %sp
    or    %sp, %lo(0x0003F000), %sp
    mov   %g0, %fp

    ! Call C workload
    call workload_main
    nop

    .globl halt_loop
halt_loop:
    nop
    ba halt_loop
    nop

unexpected_trap:
    sethi %hi(0x00020020), %g1
    st    %l1, [%g1 + 0x20]
    ta    0
    ba unexpected_trap
    nop

window_overflow_trap:
    rd   %wim, %l0
    mov  %g1, %l7
    srl  %l0, 1, %g1
    sll  %l0, 6, %l3        ! NWINDOWS - 1 = 6
    or   %g1, %l3, %g1
    and  %g1, 0x7F, %g1     ! 7-bit WIM mask
    save
    wr   %g1, %g0, %wim
    nop
    nop
    nop
    std  %l0, [%sp + 0]
    std  %l2, [%sp + 8]
    std  %l4, [%sp + 16]
    std  %l6, [%sp + 24]
    std  %i0, [%sp + 32]
    std  %i2, [%sp + 40]
    std  %i4, [%sp + 48]
    std  %i6, [%sp + 56]
    restore
    mov  %l7, %g1
    jmpl %l1, %g0
    rett %l2

window_underflow_trap:
    rd   %wim, %l0
    sll  %l0, 1, %l3
    srl  %l0, 6, %l4        ! NWINDOWS - 1 = 6
    or   %l3, %l4, %l3
    and  %l3, 0x7F, %l3
    wr   %l3, %g0, %wim
    nop
    nop
    nop
    restore
    restore
    ldd  [%sp + 0],  %l0
    ldd  [%sp + 8],  %l2
    ldd  [%sp + 16], %l4
    ldd  [%sp + 24], %l6
    ldd  [%sp + 32], %i0
    ldd  [%sp + 40], %i2
    ldd  [%sp + 48], %i4
    ldd  [%sp + 56], %i6
    save
    save
    jmpl %l1, %g0
    rett %l2
