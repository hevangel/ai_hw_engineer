; Front-panel demonstration: a banner, factorials by IMUL with decimal
; output by IDIV, a floating-point harmonic sum converted to an integer
; with the UFA trick, then a keyboard echo loop on the console teletype.
        LOC 1000
START GO
P=17
GO:     MOVE P,PDL
        CONO TTY,0
        MOVEI 1,BANNER
        PUSHJ P,PUTS
; n! for n = 1..12
        MOVEI 5,1               ; n
        MOVEI 6,1               ; n!
FACT:   IMUL 6,5
        MOVE 1,5
        PUSHJ P,PUTD
        MOVEI 1,BANG
        PUSHJ P,PUTS
        MOVE 1,6
        PUSHJ P,PUTD
        PUSHJ P,CRLF
        CAIGE 5,12.
        AOJA 5,FACT
; H(10) = 1 + 1/2 + ... + 1/10, times 1000
        MOVEI 1,HMSG
        PUSHJ P,PUTS
        SETZ 7,                 ; sum
        MOVEI 5,1
HARM:   MOVE 2,ONE
        MOVE 3,5
        FSC 3,233               ; k as a float (exponent 27+128)
        FDVR 2,3
        FADR 7,2
        CAIGE 5,10.
        AOJA 5,HARM
        FMPR 7,THOU
        UFA 7,FIX               ; integer part into AC 10, exponent 233
        TLZ 10,777000           ; leaves the integer
        MOVE 1,10
        PUSHJ P,PUTD
        PUSHJ P,CRLF
; Echo typed characters; CR gives a new prompt line.
PROMPT: MOVEI 1,STAR
        PUSHJ P,PUTS
ECHO:   CONSO TTY,40
        JRST ECHO
        DATAI TTY,1
        ANDI 1,177
        CAIN 1,15
        JRST NEWL
        PUSHJ P,PUTC
        JRST ECHO
NEWL:   PUSHJ P,CRLF
        JRST PROMPT
; PUTC: type the character in AC1.
PUTC:   DATAO TTY,1
        CONSO TTY,10
        JRST .-1
        POPJ P,
CRLF:   MOVEI 1,15
        PUSHJ P,PUTC
        MOVEI 1,12
        JRST PUTC
; PUTS: type the ASCIZ string at E(AC1).
PUTS:   HRLI 1,440700
PUTS1:  ILDB 2,1
        JUMPE 2,CPOPJ
        EXCH 1,2
        PUSHJ P,PUTC
        EXCH 1,2
        JRST PUTS1
CPOPJ:  POPJ P,
; PUTD: type AC1 in decimal.
PUTD:   IDIVI 1,10.
        PUSH P,2
        SKIPE 1
        PUSHJ P,PUTD
        POP P,1
        ADDI 1,60
        JRST PUTC
ONE:    FLT 1.0
THOU:   FLT 1000.0
FIX:    233000,,0
PDL:    -40,,STACK-1
STACK:  BLOCK 40
BANNER: 502112,,26542
        301011,,340542
        301011,,747100
        472231,,642500
        406326,,234540
        305012,,346222
        416132,,306424
        64240,,0
BANG:   205007,,520000
HMSG:   64251,,24142
        301224,,54100
        305406,,30100
        365000,,0
STAR:   251000,,0
