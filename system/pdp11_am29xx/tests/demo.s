; Front-panel demonstration: a banner, a table of powers of two in octal,
; then a line reverser on the console teletype. The KW11-L clock counts
; ticks into the display register (177570) at priority 6.
        . = 100
        .word   CLKISR, 300
        . = 1000
START:  MOV     #776, SP
        MOV     #100, @#177546          ; clock interrupts on
        MOV     #BANNER, R1
        JSR     PC, PUTS
        MOV     #1, R2                  ; powers of two
        MOV     #16., R3
1$:     MOV     R2, R0
        JSR     PC, PUTOCT
        MOV     #40, R0                 ; space
        JSR     PC, PUTC
        ASL     R2
        DEC     R3
        BNE     1$
        JSR     PC, CRLF
LINE:   MOV     #PROMPT, R1
        JSR     PC, PUTS
        MOV     #BUF, R4
2$:     JSR     PC, GETC
        CMPB    R0, #15
        BEQ     3$
        CMPB    R0, #177                ; rubout: drop the last character
        BNE     4$
        CMP     R4, #BUF
        BEQ     2$
        DEC     R4
        MOV     #'\, R0
        JSR     PC, PUTC
        BR      2$
4$:     CMP     R4, #BUF+72.
        BHIS    2$
        MOVB    R0, (R4)+
        JSR     PC, PUTC
        BR      2$
3$:     JSR     PC, CRLF
        MOV     R4, R5
        SUB     #BUF, R5                ; length
5$:     CMP     R4, #BUF
        BEQ     6$
        MOVB    -(R4), R0
        JSR     PC, PUTC
        BR      5$
6$:     MOV     #LENMSG, R1
        JSR     PC, PUTS
        MOV     R5, R0
        JSR     PC, PUTOCT
        JSR     PC, CRLF
        BR      LINE

; Subroutines (R0 = character or value)
GETC:   TSTB    @#177560
        BPL     GETC
        MOVB    @#177562, R0
        BIC     #177600, R0
        RTS     PC
PUTC:   TSTB    @#177564
        BPL     PUTC
        MOVB    R0, @#177566
        RTS     PC
CRLF:   MOV     #15, R0
        JSR     PC, PUTC
        MOV     #12, R0
        BR      PUTC
PUTS:   MOVB    (R1)+, R0
        BEQ     1$
        JSR     PC, PUTC
        BR      PUTS
1$:     RTS     PC
; Print R0 in octal, no leading zeros.
PUTOCT: MOV     R1, -(SP)
        MOV     R2, -(SP)
        MOV     R0, R1
        CLR     R2                      ; digits pushed
1$:     MOV     R1, R0
        BIC     #177770, R0
        ADD     #'0, R0
        MOV     R0, -(SP)
        INC     R2
        CLC
        ROR     R1
        ASR     R1
        ASR     R1
        BNE     1$
2$:     MOV     (SP)+, R0
        JSR     PC, PUTC
        DEC     R2
        BNE     2$
        MOV     (SP)+, R2
        MOV     (SP)+, R1
        RTS     PC

CLKISR: INC     TICKS
        MOV     TICKS, @#177570
        RTI

TICKS:  .word   0
BANNER: .ascii  "PDP-11/20 ON 4 X AM2901 + AM2910"
        .byte   15, 12
        .ascii  /POWERS OF TWO: /
        .byte   0
PROMPT: .ascii  /* /
        .byte   0
LENMSG: .ascii  /  LENGTH /
        .byte   0
        .even
BUF:    .blkw   40.
        .end    START
