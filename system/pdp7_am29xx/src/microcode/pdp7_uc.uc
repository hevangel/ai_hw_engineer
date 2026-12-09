; PDP-7 Am29xx microcode source.
;
; Assembled by scripts/ucasm.py into src/microcode/pdp7_uc.sv.
; Defaults: seq=CONT, src=DZ (F = D + 0), dest=1 (Y = F, no register write).
; "D to Y" is therefore the default ALU action: a word with only d=X drives
; X onto Y, which is the memory write-data bus.
;
; Register file: AC = 0, MQ = 1, TMP0 = 2, ZERO = 4 (never written).
; Shifts use dest=2 (Y = A-port value, RAM[B] <- F = D = shifted Y).

@org 0x0F8
JZ:         seq=JZ

@org 0x000
RESET:      a=ZERO, b=AC, d=ZERO, dest=3
            a=ZERO, b=MQ, d=ZERO, dest=3, lop=CLR

; ----------------------------------------------------------------- fetch
; F0 is the instruction boundary: due device events first (SIMH processes
; its event queue before the interrupt test), then the interrupt, then the
; fetch. F3 is SIMH's xct_instr: trace, ION delay and the direct address.
F0:         seq=CJP, cc=EVT, next=EV0
            seq=CJP, cc=INT, next=INTR
F1:         ma=PC
            ir_load, pc_inc
F3:         trace, ea_dir
            seq=CJS, cc=IND, next=IND
            seq=JMAP, disp=OP

; ------------------------------------------------------ boundary events
EV0:        seq=CJP, cc=CLKT, next=EVC
            evt_ack, seq=CJP, cc=TRUE, next=F0
EVC:        ma=D, d=IMM, imm=7
            d=MEM, cn=1, mem_we, evt_ack, seq=CJP, cc=TRUE, next=F0

; ------------------------------------------------------------- interrupt
; M[0] <- L'EM'PC (SIMH Jms_word), ION, extend mode and EMIR off, PC <- 1.
INTR:       ma=D, d=ZERO
            d=JMSW, mem_we
            pc_load, d=ONE, int_ack, seq=CJP, cc=TRUE, next=F1

; -------------------------------------------------------- indirect cycle
; One level. Locations 010-017 of a field auto-increment: the pointer + 1
; is written back and used as the address (SIMH Ia).
IND:        ma=EA, seq=CJP, cc=AUTOIDX, next=AUTO
            d=MEM, ea_ind, seq=CRTN, cc=TRUE
AUTO:       d=MEM, cn=1, mem_we, ea_ind, seq=CRTN, cc=TRUE

; ----------------------------------------------------------- subroutines
SKIP:       skip, seq=CJP, cc=TRUE, next=F0
SUB_CLA:    a=ZERO, b=AC, d=ZERO, dest=3, seq=CRTN, cc=TRUE
SUB_CMA:    a=AC, b=AC, d=ONES18, src=DA, fn=XOR, dest=3, seq=CRTN, cc=TRUE
SUB_OAS:    a=AC, b=AC, d=SR, src=DA, fn=OR, dest=3, seq=CRTN, cc=TRUE
SUB_MASK:   a=AC, b=AC, d=ONES18, src=DA, fn=AND, dest=3, seq=CRTN, cc=TRUE
SUB_CLRMQ:  a=ZERO, b=MQ, d=ZERO, dest=3, seq=CRTN, cc=TRUE
SUB_CMQ:    a=MQ, b=MQ, d=ONES18, src=DA, fn=XOR, dest=3, seq=CRTN, cc=TRUE
SUB_LAC17:  lop=AC17, seq=CRTN, cc=TRUE
SUB_ACMQ:   a=MQ, b=AC, src=AB, fn=OR, dest=3, seq=CRTN, cc=TRUE
SUB_ACSC:   a=AC, b=AC, d=NSC, src=DA, fn=OR, dest=3, seq=CRTN, cc=TRUE
; Rotate {L,AC} one place; the direction is IR bit 3 (RAL) or 4 (RAR).
SUB_ROT:    seq=CJP, cc=IR4, next=SUB_RAR
            a=AC, b=AC, dest=2, d=SHF, shf=L, fill=L, lop=SHF, seq=CRTN, cc=TRUE
SUB_RAR:    a=AC, b=AC, dest=2, d=SHF, shf=R, fill=L, lop=SHF, seq=CRTN, cc=TRUE
HALT:       halt
HALT_W:     seq=CJP, cc=HALTED, next=HALT_W
            seq=CJP, cc=TRUE, next=F0

; ---------------------------------------------------------- opcode slots
@org 0x100
            seq=CJP, cc=TRUE, next=H_CAL     ; 00 CAL
@org 0x108
            seq=CJP, cc=TRUE, next=H_DAC     ; 04 DAC
@org 0x110
            seq=CJP, cc=TRUE, next=H_JMS     ; 10 JMS
@org 0x118
            seq=CJP, cc=TRUE, next=H_DZM     ; 14 DZM
@org 0x120
            seq=CJP, cc=TRUE, next=H_LAC     ; 20 LAC
@org 0x128
            seq=CJP, cc=TRUE, next=H_XOR     ; 24 XOR
@org 0x130
            seq=CJP, cc=TRUE, next=H_ADD     ; 30 ADD
@org 0x138
            seq=CJP, cc=TRUE, next=H_TAD     ; 34 TAD
@org 0x140
            seq=CJP, cc=TRUE, next=H_XCT     ; 40 XCT
@org 0x148
            seq=CJP, cc=TRUE, next=H_ISZ     ; 44 ISZ
@org 0x150
            seq=CJP, cc=TRUE, next=H_AND     ; 50 AND
@org 0x158
            seq=CJP, cc=TRUE, next=H_SAD     ; 54 SAD
@org 0x160
            seq=CJP, cc=TRUE, next=H_JMP     ; 60 JMP
@org 0x168
            seq=CJP, cc=TRUE, next=H_EAE     ; 64 EAE
@org 0x170
            seq=CJP, cc=TRUE, next=H_IOT     ; 70 IOT
@org 0x178
            seq=CJP, cc=IR13, next=H_LAW     ; 74 OPR / 76 LAW
            seq=CJP, cc=TRUE, next=H_OPR

; ---------------------------------------------------- EAE command slots
@org 0x180
            seq=CJP, cc=TRUE, next=E_SETUP   ; 0 setup / OSC / OMQ / CMQ
@org 0x188
            seq=CJP, cc=TRUE, next=E_MUL     ; 1 multiply
@org 0x190
            seq=CJP, cc=TRUE, next=F0        ; 2 (prefix only)
@org 0x198
            seq=CJP, cc=TRUE, next=E_DIV     ; 3 divide
@org 0x1A0
            seq=CJP, cc=TRUE, next=E_NORM    ; 4 normalize
@org 0x1A8
            seq=CJP, cc=TRUE, next=E_LRS     ; 5 long right shift
@org 0x1B0
            seq=CJP, cc=TRUE, next=E_LLS     ; 6 long left shift
@org 0x1B8
            seq=CJP, cc=TRUE, next=E_ALS     ; 7 accumulator left shift

; ---------------------------------------------------------- handlers
@org 0x200
; CAL: JMS to 20 of the current field (location 20 in extend mode),
; optionally through one indirect level.
H_CAL:      ea_load, d=CAL20
            seq=CJS, cc=IR13, next=IND
H_JMS:      ma=EA
            d=JMSW, mem_we
            pc_load, d=EA1, seq=CJP, cc=TRUE, next=F0

H_DAC:      ma=EA
            a=AC, src=ZA, mem_we, seq=CJP, cc=TRUE, next=F0

H_DZM:      ma=EA
            d=ZERO, mem_we, seq=CJP, cc=TRUE, next=F0

H_LAC:      ma=EA
            b=AC, d=MEM, dest=3, seq=CJP, cc=TRUE, next=F0

H_XOR:      ma=EA
            a=AC, b=AC, d=MEM, src=DA, fn=XOR, dest=3, seq=CJP, cc=TRUE, next=F0

H_AND:      ma=EA
            a=AC, b=AC, d=MEM, src=DA, fn=AND, dest=3, seq=CJP, cc=TRUE, next=F0

; ADD: one's complement with end-around carry; overflow sets the link.
H_ADD:      ma=EA
            mb_load, a=AC, b=TMP0, d=MEM, src=DA, dest=3, cy_cap
            a=TMP0, b=TMP0, d=ONES18, src=DA, fn=AND, dest=3
            a=TMP0, b=TMP0, d=CY, src=DA, dest=3, lop=OVF
            a=TMP0, b=AC, src=ZA, dest=3, seq=CJP, cc=TRUE, next=F0

; TAD: two's complement; the carry out of bit 0 complements the link.
H_TAD:      ma=EA
            a=AC, b=AC, d=MEM, src=DA, dest=3, lop=TGL18
            seq=CJS, cc=TRUE, next=SUB_MASK
            seq=CJP, cc=TRUE, next=F0

H_XCT:      ma=EA
            ir_load, seq=CJP, cc=TRUE, next=F3

H_ISZ:      ma=EA
            d=MEM, cn=1, mem_we, seq=CJP, cc=Y_ZERO, next=SKIP
            seq=CJP, cc=TRUE, next=F0

H_SAD:      ma=EA
            a=AC, d=MEM, src=DA, fn=XOR, seq=CJP, cc=Y_ZERO, cc_inv, next=SKIP
            seq=CJP, cc=TRUE, next=F0

H_JMP:      pc_load, d=EA, seq=CJP, cc=TRUE, next=F0

H_LAW:      b=AC, d=IR, dest=3, seq=CJP, cc=TRUE, next=F0

; OPR: skip test on the original L/AC; CLA/CLL, then CMA/CML; OAS; rotate
; once or twice; skip; HLT.
H_OPR:      skp_cap, lop=OPRL
            seq=CJS, cc=IR12, next=SUB_CLA
            seq=CJS, cc=IR0, next=SUB_CMA
            seq=CJS, cc=IR2, next=SUB_OAS
            seq=CJP, cc=ROT, cc_inv, next=OPR_S
            seq=CJS, cc=TRUE, next=SUB_ROT
            seq=CJS, cc=IR10, next=SUB_ROT
OPR_S:      skp_do
            seq=CJP, cc=IR5, next=HALT
            seq=CJP, cc=TRUE, next=F0

; IOT: IR bit 3 clears AC; the device sees AC and returns AC | data and
; the skip request.
H_IOT:      seq=CJS, cc=IR3, next=SUB_CLA
            io_strobe
            b=AC, d=DEVDATA, dest=3, seq=CJP, cc=IO_SKIP, next=SKIP
            seq=CJP, cc=TRUE, next=F0

; ------------------------------------------------------------------ EAE
; Prefix (SIMH order): 020000 L <- AC0; 010000 MQ <- 0; 004000 take the
; AC sign; 002000 MQ |= AC, else complement a negative AC; 001000 clear AC.
H_EAE:      seq=CJS, cc=IR13, next=SUB_LAC17
            seq=CJS, cc=IR12, next=SUB_CLRMQ
            sgn_cap, seq=CJP, cc=IR10, next=EAE_OR
            seq=CJS, cc=SGN, next=SUB_CMA
            seq=CJP, cc=TRUE, next=EAE_C
EAE_OR:     a=AC, b=MQ, src=AB, fn=OR, dest=3
EAE_C:      seq=CJS, cc=IR9, next=SUB_CLA
            linit_cap, seq=JMAP, disp=EAE

E_SETUP:    seq=CJS, cc=IR2, next=SUB_CMQ
            seq=CJS, cc=IR1, next=SUB_ACMQ
            seq=CJS, cc=IR0, next=SUB_ACSC
            seq=CJP, cc=TRUE, next=F0

; Multiply: operand from the next word. The 37-bit {L,AC,MQ} shifts right
; SC times (SC = 0 means 64), adding the operand when MQ bit 17 (numeric
; bit 0) is one.
E_MUL:      ma=PC
            mb_load, pc_inc, lop=CLR, sc=LOAD
            seq=CJS, cc=SGN, next=SUB_CMQ
MUL_L:      seq=CJP, cc=MQ0, cc_inv, next=MUL_S
            a=AC, b=AC, d=MB, src=DA, dest=3, lop=Y18
MUL_S:      a=MQ, b=MQ, dest=2, d=SHF, shf=R, fill=AC0
            a=AC, b=AC, dest=2, d=SHF, shf=R, fill=L, lop=CLR, sc=DEC, seq=CJP, cc=SC_LAST, cc_inv, next=MUL_L
EAE_FIX:    seq=CJP, cc=SGNXLI, cc_inv, next=F0
            seq=CJS, cc=TRUE, next=SUB_CMA
            seq=CJS, cc=TRUE, next=SUB_CMQ
            seq=CJP, cc=TRUE, next=F0

; Divide: {AC,MQ} / operand, non-restoring. Overflow (AC >= operand) sets
; the link and leaves AC - operand.
E_DIV:      ma=PC
            mb_load, pc_inc
            seq=CJS, cc=SGN, next=SUB_CMQ
            a=AC, d=MB, src=DA, fn=SUBR, cn=1, seq=CJP, cc=Y18, next=DIV_GO
            a=AC, b=AC, d=MB, src=DA, fn=SUBR, cn=1, dest=3, lop=SET
            seq=CJS, cc=TRUE, next=SUB_MASK
            seq=CJP, cc=TRUE, next=F0
DIV_GO:     lop=CLR, sc=LOAD
            t_cap
DIV_L:      seq=CJP, cc=T, next=DIV_A
            a=AC, b=AC, d=MB, src=DA, fn=SUBR, cn=1, dest=3, lop=TGL18, seq=CJP, cc=TRUE, next=DIV_M
DIV_A:      a=AC, b=AC, d=MB, src=DA, dest=3, lop=TGL18
DIV_M:      seq=CJS, cc=TRUE, next=SUB_MASK
            t_cap, seq=CJP, cc=SC_GT1, cc_inv, next=DIV_Q
            a=AC, b=AC, dest=2, d=SHF, shf=L, fill=MQ17, lop=SHF
DIV_Q:      a=MQ, b=MQ, dest=2, d=SHF, shf=L, fill=NOT_T, sc=DEC, seq=CJP, cc=SC_LAST, cc_inv, next=DIV_L
            seq=CJP, cc=T, cc_inv, next=DIV_F
            a=AC, b=AC, d=MB, src=DA, dest=3, lop=TGL18
            seq=CJS, cc=TRUE, next=SUB_MASK
DIV_F:      seq=CJS, cc=SGN, next=SUB_CMA
            seq=CJP, cc=SGNXLI, cc_inv, next=F0
            seq=CJS, cc=TRUE, next=SUB_CMQ
            seq=CJP, cc=TRUE, next=F0

; Normalize: shift {AC,MQ} left, MQ filled with the link, until AC bit 0
; differs from bit 1 or SC runs out (SC = 0 means 64).
E_NORM:     sc=LOAD
NRM_L:      seq=CJP, cc=NORM, next=F0
            a=AC, b=AC, dest=2, d=SHF, shf=L, fill=MQ17
            a=MQ, b=MQ, dest=2, d=SHF, shf=L, fill=LINIT, sc=DEC, seq=CJP, cc=SC_LAST, cc_inv, next=NRM_L
            seq=CJP, cc=TRUE, next=F0

; Long right shift: {AC,MQ} right SC places, AC filled with the link.
E_LRS:      sc=LOAD
            seq=CJP, cc=SC_ZERO, next=F0
LRS_L:      a=MQ, b=MQ, dest=2, d=SHF, shf=R, fill=AC0
            a=AC, b=AC, dest=2, d=SHF, shf=R, fill=LINIT, sc=DEC, seq=CJP, cc=SC_LAST, cc_inv, next=LRS_L
            seq=CJP, cc=TRUE, next=F0

; Long left shift: {AC,MQ} left SC places, MQ filled with the link.
E_LLS:      sc=LOAD
            seq=CJP, cc=SC_ZERO, next=F0
LLS_L:      a=AC, b=AC, dest=2, d=SHF, shf=L, fill=MQ17
            a=MQ, b=MQ, dest=2, d=SHF, shf=L, fill=LINIT, sc=DEC, seq=CJP, cc=SC_LAST, cc_inv, next=LLS_L
            seq=CJP, cc=TRUE, next=F0

; Accumulator left shift: AC left SC places, filled with the link.
E_ALS:      sc=LOAD
            seq=CJP, cc=SC_ZERO, next=F0
ALS_L:      a=AC, b=AC, dest=2, d=SHF, shf=L, fill=LINIT, sc=DEC, seq=CJP, cc=SC_LAST, cc_inv, next=ALS_L
            seq=CJP, cc=TRUE, next=F0
