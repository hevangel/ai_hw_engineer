; KT11-D memory management against SIMH's 11/40 (oracle.py --kt11). The
; kernel records results at RES through R4. Covered: the page registers'
; masks and byte writes, MMR0 and MMR2, relocation above 64K, the I/O page
; through a mapping, the W bit, aborts (non-resident, both ACF values,
; read-only, page length upward and downward, combined errors), the MMR0
; freeze, an odd address before relocation, a non-existent physical page,
; MFPI/MTPI/MFPD/MTPD in kernel and to user space, and user mode: its own
; SP, a read-only page, RTI that cannot leave user mode, RESET as a no-op,
; HALT as an illegal instruction, user aborts (non-resident, length,
; read-only, the stack running below a downward page) and an interrupt
; taken from user mode.
; Abort handlers mask the stacked condition codes (A2: SIMH sets them
; before an aborted write) and restart at RESUME on a fresh kernel stack.
KIPDR   = 172300
KIPAR   = 172340
UIPDR   = 177600
UIPAR   = 177640
MMR0    = 177572
MMR2    = 177576
PSW     = 177776
TPS     = 177564
TPB     = 177566
KSTK    = 1000
RW      = 77406                 ; full page, read/write
RO      = 77402                 ; full page, read-only

        . = 4
        .word   T4H, 340
        .word   T10H, 340
        . = 34
        .word   TRPH, 340
        . = 64
        .word   TTOH, 340
        . = 250
        .word   MMH, 340

        . = 1000
START:  MOV     #KSTK, SP
        MOV     #RES, R4
; --- registers with management off
        MOV     #177777, @#KIPAR+14
        MOV     @#KIPAR+14, (R4)+       ; 007777
        MOV     #177777, @#KIPDR+14
        MOV     @#KIPDR+14, (R4)+       ; 077416 (W cleared)
        CLRB    @#KIPDR+15              ; byte write, high byte
        MOV     @#KIPDR+14, (R4)+
        MOVB    #252, @#UIPAR+3         ; byte write, high byte
        MOV     @#UIPAR+2, (R4)+
        MOV     @#MMR0, (R4)+
MM2A:   MOV     @#MMR2, (R4)+           ; its own address
        MOV     #177777, @#UIPDR+16
        MOV     @#UIPDR+16, (R4)+
; --- kernel map: pages 0-5 identity, 7 the I/O page, 6 a window
        MOV     #KIPAR, R0
        MOV     #KIPDR, R1
        CLR     R2
KMAP:   MOV     R2, (R0)+
        MOV     #RW, (R1)+
        ADD     #200, R2
        CMP     R0, #KIPAR+20
        BLO     KMAP
        MOV     #7600, @#KIPAR+16
        MOV     #2000, @#KIPAR+14       ; window on 200000
        MOV     #1, @#MMR0              ; management on
        MOV     @#MMR0, (R4)+
; --- above 64K, the W bit
        MOV     #123456, @#140000       ; physical 200000
        MOV     @#KIPDR+14, (R4)+       ; W set
        MOV     #1777, @#KIPAR+14       ; 140100 is now 200000
        MOV     @#KIPDR+14, (R4)+       ; W cleared by the PAR write
        MOV     @#140100, (R4)+         ; 123456
        MOV     #7600, @#KIPAR+14       ; window on the I/O page
        MOV     @#157572, (R4)+         ; MMR0 through page 6
        MOV     #2000, @#KIPAR+14
        MOVB    #252, @#140003
        MOVB    @#140003, R0
        MOV     R0, (R4)+
        MOV     @#140002, (R4)+
; --- aborts through page 6
        MOV     #77400, R1              ; ACF 0
        MOV     #A1, R2
        JMP     TRYR
A1:     MOV     #77404, R1              ; ACF 2 (non-resident too)
        MOV     #A2, R2
        JMP     TRYR
A2:     MOV     #RO, @#KIPDR+14
        MOV     @#140000, (R4)+         ; reading a read-only page
        MOV     #RO, R1
        MOV     #A3, R2
        JMP     TRYW                    ; writing it
A3:     MOV     #406, @#KIPDR+14        ; length 2 blocks (PLF 1)
        MOV     @#140100, (R4)+         ; block 1 is in
        MOV     #A4, @#RESUME
        TST     @#140200                ; block 2 is not
A4:     MOV     #175*400+16, @#KIPDR+14 ; downward, blocks 175-177
        MOV     @#157700, (R4)+
        MOV     #A5, @#RESUME
        TST     @#157400                ; block 174
A5:     MOV     #400, R1                ; ACF 0, 2 blocks: NR and PL
        MOV     #A6, R2
        MOV     R2, @#RESUME
        MOV     R1, @#KIPDR+14
        TST     @#140200
A6:     MOV     #402, @#KIPDR+14        ; read-only, 2 blocks: RO and PL
        MOV     #A7, @#RESUME
        CLR     @#140200
A7:     MOV     #77400, @#KIPDR+14      ; freeze: page 6 aborts, MMR0 kept
        MOV     #1, @#NOCLR
        MOV     #A8, @#RESUME
F1:     TST     @#140000
A8:     CLR     @#KIPDR+12              ; then page 5 aborts too
        MOV     #A9, @#RESUME
        TST     @#120000
A9:     CLR     @#NOCLR
        MOV     #RW, @#KIPDR+12
        MOV     #1, @#MMR0
        MOV     #A10, @#RESUME
        TST     @#140001                ; odd address first: trap 4
A10:    MOV     #RW, @#KIPDR+14
        MOV     #7000, @#KIPAR+14       ; 700000: no memory there
        MOV     #A11, @#RESUME
        CLR     @#140000                ; trap 4
A11:    MOV     @#KIPDR+14, (R4)+       ; W set all the same (SIMH)
        MOV     #2000, @#KIPAR+14
        MOV     #RW, @#KIPDR+14
; --- MFPI/MTPI with both modes kernel
        MFPI    @#140000
        MOV     (SP)+, (R4)+            ; 123456
        MOV     #765, -(SP)
        MTPI    @#140004
        MOV     @#140004, (R4)+
        MOV     #140004, R0
        MFPD    (R0)+                   ; a word step
        MOV     (SP)+, (R4)+
        MOV     R0, (R4)+
        MOV     #4321, -(SP)
        MTPD    -(R0)
        MOV     @#140004, (R4)+
; --- user space: copy the user program to 200000, map it
        MOV     #UCODE, R0
        MOV     #140000, R1
UCOPY:  MOV     (R0)+, (R1)+
        CMP     R0, #UEND
        BLO     UCOPY
        MOV     #2200, @#KIPAR+14       ; the read-only page's word
        MOV     #54321, @#140000
        MOV     #2000, @#KIPAR+14
        MOV     #2000, @#UIPAR          ; page 0: code and data
        MOV     #RW, @#UIPDR
        MOV     #2200, @#UIPAR+2        ; page 1: read-only
        MOV     #RO, @#UIPDR+2
        CLR     @#UIPDR+4               ; page 2: non-resident
        MOV     #2400, @#UIPAR+6        ; page 3: one block
        MOV     #6, @#UIPDR+6
        MOV     #2600, @#UIPAR+16       ; page 7: stack, blocks 170-177
        MOV     #170*400+16, @#UIPDR+16
        MOV     #30000, @#PSW           ; previous mode user
        MOV     @#PSW, (R4)+
        CLR     -(SP)
        MTPI    SP                      ; user SP = 0
        MFPI    SP
        MOV     (SP)+, (R4)+
        MOV     #11111, -(SP)
        MTPI    @#4000                  ; user 4000 = physical 204000
        MFPI    @#4000
        MOV     (SP)+, (R4)+
        MOV     @#144000, (R4)+
        MOV     SP, (R4)+               ; kernel SP untouched
; --- run the user program from 0
        MOV     #K1, @#RESUME
        CLR     R0
ENTER:  MOV     #170000, -(SP)
        MOV     R0, -(SP)
        RTI
K1:     MOV     #U4-UCODE, R0           ; after the non-resident abort
        MOV     #K2, @#RESUME
        BR      ENTER
K2:     MOV     #U5-UCODE, R0
        MOV     #K3, @#RESUME
        BR      ENTER
K3:     MOV     #U6-UCODE, R0
        MOV     #K4, @#RESUME
        BR      ENTER
K4:     MOV     #U7-UCODE, R0
        MOV     #K5, @#RESUME
        MOVB    #101, @#TPB             ; output under way, interrupt on
        MOV     #100, @#TPS
        BR      ENTER
K5:     CLR     @#TPS
        MOV     @#MMR0, (R4)+
        RESET                           ; clears MMR0
        MOV     @#MMR0, (R4)+
        MOV     @#PSW, (R4)+
        MOV     #RES, R0                ; end marker
        HALT

; Write the PDR in R1 for page 6, then read (TRYR) or write (TRYW) 140000;
; continue at R2.
TRYR:   MOV     R2, @#RESUME
        MOV     R1, @#KIPDR+14
        TST     @#140000
        JMP     @R2
TRYW:   MOV     R2, @#RESUME
        MOV     R1, @#KIPDR+14
        CLR     @#140000
        JMP     @R2

; Management abort: record MMR0, MMR2, the stacked PC and PSW (codes
; masked), clear the abort bits unless NOCLR, restart at RESUME.
MMH:    MOV     @#MMR0, (R4)+
        MOV     @#MMR2, (R4)+
        MOV     (SP), (R4)+
        MOV     2(SP), R0
        BIC     #17, R0
        MOV     R0, (R4)+
        TST     @#NOCLR
        BNE     MMH1
        MOV     #1, @#MMR0
MMH1:   MOV     #KSTK, SP
        JMP     @RESUME
; Trap 4: as above with a marker.
T4H:    MOV     #4, (R4)+
        MOV     (SP), (R4)+
        MOV     2(SP), R0
        BIC     #17, R0
        MOV     R0, (R4)+
        MOV     #KSTK, SP
        JMP     @RESUME
; Illegal instruction (user HALT): record and return.
T10H:   MOV     #10, (R4)+
        MOV     (SP), (R4)+
        MOV     2(SP), (R4)+
        RTI
; TRAP from user mode: record the stacked PC and PSW, the kernel PSW, the
; user SP and R2, then return.
TRPH:   MOV     (SP), (R4)+
        MOV     2(SP), (R4)+
        MOV     @#PSW, (R4)+
        MFPI    SP
        MOV     (SP)+, (R4)+
        MOV     R2, (R4)+
        MOV     SP, (R4)+
        RTI
; Console output interrupt from user mode: record and finish there.
TTOH:   MOV     (SP), (R4)+
        MOV     2(SP), (R4)+
        MOV     @#PSW, (R4)+
        MFPI    SP
        MOV     (SP)+, (R4)+
        MOV     R3, (R4)+
        MOV     #KSTK, SP
        JMP     @RESUME

; The user program, copied to physical 200000 and run at virtual 0. It
; must not touch R4.
UCODE:  MOV     #100, R0
        MOV     R0, -(SP)               ; user stack at 177776
        MOV     (SP)+, R1
        MOV     @#20000, R2             ; read-only page: 54321
        MOVB    #7, @#4001
        TRAP    1
        MOV     #340, -(SP)             ; RTI to kernel at priority 7:
        MOV     #U1-UCODE, -(SP)        ; the mode stays user, the
        RTI                             ; priority unchanged
U1:     TRAP    2
        RESET                           ; a no-op in user mode
        HALT                            ; an illegal instruction
        MOV     @#4000, R2
        TRAP    3
        TST     @#40000                 ; page 2: non-resident
U4:     TST     @#60000                 ; page 3, block 0: in
        TST     @#60100                 ; block 1: beyond the length
U5:     CLR     @#20000                 ; read-only
U6:     MOV     #177000, SP             ; block 170, the stack's lowest
        TST     -(SP)                   ; block 167: below a downward page
U7:     CLR     R3                      ; wait for the console interrupt
U71:    INC     R3
        BR      U71
UEND:

        . = 30000
RESUME: .word   0
NOCLR:  .word   0
RES:    .blkw   200
        .end    START
