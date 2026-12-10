; User mode: relocation and protection through DATAO APR, JRST 1 into
; user mode, user ACs in fast memory, an I/O instruction and a MUUO that
; trap to the exec through 40/41.
        LOC 40
        0
        JSR TRAP
        LOC 1000
START GO
GO:     DATAO APR,RELOC
        MOVEI 1,0
        JRST 1,@UPC             ; enter user mode at user 100
TRAP:   0
        MOVE 3,40
        AOS 1
        CAIGE 1,2
        JRST 1,@TRAP            ; back to user
        HALT .
UPC:    100
RELOC:  001000,,000010          ; PL=1 (limit 3777), RL=4 (base 10000)
; The user program, at physical 10100 (user 100).
        LOC 10100
        MOVEI 2,5
        ADDI 2,3
        MOVEM 2,150             ; physical 10150
        MOVE 4,150
        CONO PI,0               ; I/O in user mode: MUUO trap
        UUO 47 0,1              ; MUUO
        HALT .
        LOC 10150
        0
