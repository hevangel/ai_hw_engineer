; PDP-11/20 (KA11) microcode for four Am2901 slices and an Am2910, with the
; 11/40 build's instructions and memory management (cc=MMU) and its EIS
; and FIS options.
;
; Reference semantics: SIMH pdp11_cpu.c with the 11/20 model (the
; independent oracle), the PDP-11/20 Processor Handbook (1971) and
; MAINDEC-CQKC; see spec/spec.md for the assumption ledger.
;
; Conventions
;   Each line is one microword. A word's ALU fields default to dest=NOP,
;   src=DZ, d=ZERO; the sequencer defaults to CONT. ret / goto=L / call=L
;   / callmap=SRC|DST are shorthands for CRTN, CJP, CJS (cc=TRUE).
;   asel/bsel=IRS|IRD take the A/B register number from instruction bits
;   8-6 (source register) or 2-0 (destination register).
;   bm=IR makes the word byte-wide when the instruction is a byte
;   instruction (bit 15 set, not SUB): byte memory data, byte flags,
;   autoincrement step 1 except for R6/R7, and shifts within the low byte.
;   Q holds the constant 2 (power-up) so a fetch adds 2 to the PC while D
;   carries the instruction word.
;
; Slice registers: R0-R7, SRC, DST, T0-T5.
; Operand convention: SRC is the source operand, DST the destination
; operand and also the result; MAR holds the destination address.
; Condition codes: ccop computes them into the pending register, ccw
; commits them to the PSW, in the same word as the result write.

@org 0
RESET0:  seq=CJP cc=INIT next=FETCH
         goto=INIT1
ABORT:   seq=JZ                          ; bus abort vector (forced by the glue)

; ------------------------------------------------------------ power-up
INIT1:   d=ZERO src=DZ fn=OR dest=RAMF b=R0
         d=ZERO src=DZ fn=OR dest=RAMF b=R1
         d=ZERO src=DZ fn=OR dest=RAMF b=R2
         d=ZERO src=DZ fn=OR dest=RAMF b=R3
         d=ZERO src=DZ fn=OR dest=RAMF b=R4
         d=ZERO src=DZ fn=OR dest=RAMF b=R5
         d=ZERO src=DZ fn=OR dest=RAMF b=R6
         d=ZERO src=DZ fn=OR dest=RAMF b=R7
         d=ZERO src=DZ fn=OR dest=RAMF b=SRC
         d=ZERO src=DZ fn=OR dest=RAMF b=DST
         d=ZERO src=DZ fn=OR dest=RAMF b=T0
         d=ZERO src=DZ fn=OR dest=RAMF b=T1
         d=ZERO src=DZ fn=OR dest=RAMF b=T2
         d=ZERO src=DZ fn=OR dest=RAMF b=T3
         d=ZERO src=DZ fn=OR dest=RAMF b=T4
         d=ZERO src=DZ fn=OR dest=RAMF b=T5
         d=IMM imm=2 src=DZ fn=OR dest=QREG
         d=ZERO src=DZ fn=OR ccop=PSW
         misc=INITDONE goto=IDLE

; ------------------------------------------------------------ console
; Halted: wait for START (load PC, bus INIT, clear PSW) or CONTINUE.
; CONTINUE always runs at least one instruction, so with the HALT switch
; down it single-steps (the halt is seen at the next fetch).
IDLE:    seq=CJP cc=START next=START0
         seq=CJP cc=RUN next=FETCHC
         goto=IDLE
START0:  d=START src=DZ fn=OR dest=RAMF b=PC misc=STARTED
         d=ZERO src=DZ fn=OR ccop=PSW goto=FETCH
HALTED:  misc=HALT goto=IDLE
FETCHC:  a=PC src=ZA fn=OR ma goto=F1

; ------------------------------------------------------------ fetch
; Traps and interrupts are taken between instructions. The fetch adds 2
; to the PC through Q while D carries the word; an odd PC aborts the
; fetch before the PC changes. The dispatch reads the word being loaded.
FETCH:   seq=CJP cc=SERVICE next=SVC a=PC src=ZA fn=OR ma
F1:      d=MEM ir_load a=PC b=PC src=AQ fn=ADD dest=RAMA misc=TBIT trace cnt seq=JMAP disp=OP

; ------------------------------------------------------------ traps and interrupts
; Read the new PC and PSW from the vector (kernel space), load the new PSW
; (its previous mode is the old current mode), push the old PSW and PC on
; the new mode's stack, load the new PC. A trap other than the yellow-zone
; trap itself (and any interrupt) leaving the kernel SP below 400 requests
; a yellow-zone trap (SIMH). A red-zone abort (KJ11-A, A23) first sets the
; kernel SP to 4, so the old PC and PSW land at 0 and 2.
SVC:     seq=CJP cc=TRAPPEND cc_inv next=HALTED
         misc=TRAPACK d=PSW src=DZ fn=OR dest=RAMF b=T0
         d=VEC src=DZ fn=OR dest=RAMF b=T3 ma
         d=MEM space=KERN src=DZ fn=OR dest=RAMF b=T1
         a=T3 d=IMM imm=2 src=DA fn=ADD ma
         d=MEM space=KERN src=DZ fn=OR dest=RAMF b=T2
         a=T2 src=ZA fn=OR ccop=TRAPPSW seq=CJP cc=RED cc_inv next=SVCP
         b=SP d=IMM imm=4 src=DZ fn=OR dest=RAMF
SVCP:    a=SP b=SP d=IMM imm=2 src=DA fn=SUBR cn=ONE dest=RAMF ma
         a=T0 src=ZA fn=OR mem=WRW
         a=SP b=SP d=IMM imm=2 src=DA fn=SUBR cn=ONE dest=RAMF ma
         a=PC src=ZA fn=OR mem=WRW
         a=T1 b=PC src=ZA fn=OR dest=RAMF
         a=SP src=ZA fn=OR misc=YELTRAP goto=FETCH

; ------------------------------------------------------------ addressing
; Destination address routines (modes 1-7): leave the address in MAR.
@dstmode 0 DM0
@dstmode 1 DM1
@dstmode 2 DM2
@dstmode 3 DM3
@dstmode 4 DM4
@dstmode 5 DM5
@dstmode 6 DM6
@dstmode 7 DM7
DM0:     ret
DM1:     asel=IRD src=ZA fn=OR ma ret
DM2:     asel=IRD bsel=IRD d=STEP bm=IR src=DA fn=ADD dest=RAMA ma ret
DM3:     asel=IRD bsel=IRD d=IMM imm=2 src=DA fn=ADD dest=RAMA ma
         d=MEM src=DZ fn=OR ma ret
DM4:     asel=IRD bsel=IRD d=STEP bm=IR src=DA fn=SUBR cn=ONE dest=RAMF ma misc=YELD ret
DM5:     asel=IRD bsel=IRD d=IMM imm=2 src=DA fn=SUBR cn=ONE dest=RAMF ma misc=YELD
         d=MEM src=DZ fn=OR ma ret
DM6:     a=PC b=PC src=AQ fn=ADD dest=RAMA ma
         asel=IRD d=MEM src=DA fn=ADD ma ret
DM7:     a=PC b=PC src=AQ fn=ADD dest=RAMA ma
         asel=IRD d=MEM src=DA fn=ADD ma
         d=MEM src=DZ fn=OR ma ret

; Source operand routines (modes 0-7): leave the operand in SRC.
@srcmode 0 SM0
@srcmode 1 SM1
@srcmode 2 SM2
@srcmode 3 SM3
@srcmode 4 SM4
@srcmode 5 SM5
@srcmode 6 SM6
@srcmode 7 SM7
SM0:     asel=IRS src=ZA fn=OR dest=RAMF b=SRC ret
SM1:     asel=IRS src=ZA fn=OR ma
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret
SM2:     asel=IRS bsel=IRS d=STEP bm=IR src=DA fn=ADD dest=RAMA ma
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret
SM3:     asel=IRS bsel=IRS d=IMM imm=2 src=DA fn=ADD dest=RAMA ma
         d=MEM src=DZ fn=OR ma
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret
SM4:     asel=IRS bsel=IRS d=STEP bm=IR src=DA fn=SUBR cn=ONE dest=RAMF ma misc=YELS
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret
SM5:     asel=IRS bsel=IRS d=IMM imm=2 src=DA fn=SUBR cn=ONE dest=RAMF ma misc=YELS
         d=MEM src=DZ fn=OR ma
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret
SM6:     a=PC b=PC src=AQ fn=ADD dest=RAMA ma
         asel=IRS d=MEM src=DA fn=ADD ma
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret
SM7:     a=PC b=PC src=AQ fn=ADD dest=RAMA ma
         asel=IRS d=MEM src=DA fn=ADD ma
         d=MEM src=DZ fn=OR ma
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=SRC ret

; Double-operand prologue, destination read (CMP BIT BIC BIS ADD SUB).
; The 11/20 evaluates "register source, memory destination" in the other
; order: destination address and operand first, then the source register
; (SIMH IS_SDSD), so MOV R0,(R0)+ stores the incremented R0.
DOPR:    seq=CJP cc=SDSD next=DOPR_RM
         callmap=SRC
         seq=CJP cc=DSTREG next=OPR_R
         callmap=DST
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=DST ret
OPR_R:   asel=IRD src=ZA fn=OR dest=RAMF b=DST ret
DOPR_RM: callmap=DST
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=DST
         asel=IRS src=ZA fn=OR dest=RAMF b=SRC ret

; Double-operand prologue, destination written only (MOV).
DOPW:    seq=CJP cc=SDSD next=DOPW_RM
         callmap=SRC
         seq=CJP cc=DSTREG next=RETW
         callmap=DST
RETW:    ret
DOPW_RM: callmap=DST
         asel=IRS src=ZA fn=OR dest=RAMF b=SRC ret

; Single-operand prologue, operand read into DST.
SOPR:    seq=CJP cc=DSTREG next=OPR_R
         callmap=DST
         d=MEMX bm=IR src=DZ fn=OR dest=RAMF b=DST ret

; Write the result in DST back to the destination and commit the codes.
; A byte result into a register replaces only its low byte.
WB:      seq=CJP cc=DSTREG next=WB_R
         a=DST src=ZA fn=OR mem=WRX bm=IR ccw goto=FETCH
WB_R:    seq=CJP cc=BYTE next=WB_RB
         a=DST bsel=IRD src=ZA fn=OR dest=RAMF ccw goto=FETCH
WB_RB:   a=DST b=T0 d=IMM imm=0o377 src=DA fn=AND dest=RAMF
         asel=IRD bsel=IRD d=IMM imm=0o177400 src=DA fn=AND dest=RAMF
         a=T0 bsel=IRD src=AB fn=OR dest=RAMF ccw goto=FETCH

; ------------------------------------------------------------ instruction map
@op 0o0000 OP0
@op 0o0001 JMP
@op 0o0002 OP2
@op 0o0003 SWAB
@op 0o0004-0o0037 BRANCH
@op 0o0040-0o0047 JSR
@op 0o0050 CLR
@op 0o0051 COM
@op 0o0052 INC
@op 0o0053 DEC
@op 0o0054 NEG
@op 0o0055 ADC
@op 0o0056 SBC
@op 0o0057 TST
@op 0o0060 ROR
@op 0o0061 ROL
@op 0o0062 ASR
@op 0o0063 ASL
@op 0o0064 MARK
@op 0o0065 MFPI
@op 0o0066 MTPI
@op 0o0067 SXT
@op 0o0100-0o0177 MOV
@op 0o0200-0o0277 CMP
@op 0o0300-0o0377 BIT
@op 0o0400-0o0477 BIC
@op 0o0500-0o0577 BIS
@op 0o0600-0o0677 ADD
@op 0o0700-0o0707 MUL
@op 0o0710-0o0717 DIV
@op 0o0720-0o0727 ASH
@op 0o0730-0o0737 ASHC
@op 0o0740-0o0747 XOR
@op 0o0750 FIS
@op 0o0770-0o0777 SOB
@op 0o1000-0o1037 BRANCH
@op 0o1040-0o1047 TRAPI
@op 0o1050 CLR
@op 0o1051 COM
@op 0o1052 INC
@op 0o1053 DEC
@op 0o1054 NEG
@op 0o1055 ADC
@op 0o1056 SBC
@op 0o1057 TST
@op 0o1060 ROR
@op 0o1061 ROL
@op 0o1062 ASR
@op 0o1063 ASL
@op 0o1065 MFPI
@op 0o1066 MTPI
@op 0o1100-0o1177 MOV
@op 0o1200-0o1277 CMP
@op 0o1300-0o1377 BIT
@op 0o1400-0o1477 BIC
@op 0o1500-0o1577 BIS
@op 0o1600-0o1677 SUB
; The 11/40 instructions (the build with the KT11-D, cc=MMU): MARK, SXT,
; XOR, SOB, RTT, and MFPI/MTPI (with MFPD/MTPD, the same without D space).
; Each is a reserved instruction on the 11/20. EIS (MUL, DIV, ASH, ASHC)
; needs the KE11-E option on the 11/40 build (cc=EIS), FIS (FADD, FSUB,
; FMUL, FDIV) the KE11-F (cc=FIS). FPP, MTPS, MFPS, SPL and MFPT are
; reserved on both.

@sub 0o000 HALT
@sub 0o001 WAIT
@sub 0o002 RTI
@sub 0o003 TRAPI
@sub 0o004 TRAPI
@sub 0o005 RESET
@sub 0o006 RTT
@sub 0o200-0o207 RTS
@sub 0o240-0o277 SCC
; 000006 RTT on the 11/20, 000007 MFPT, 000010-000077, 000210-000237 (SPL): reserved.

OP0:     seq=JMAP disp=SUB
OP2:     seq=JMAP disp=SUB

ILLOP:   misc=ILL goto=FETCH
PRVTRAP: misc=PRV goto=FETCH

; HALT and RESET outside kernel mode: an illegal instruction and a no-op
; (11/40; the 11/20 is always in kernel mode).
HALT:    seq=CJP cc=KERNEL cc_inv next=ILLOP
         misc=HALT goto=IDLE
; WAIT idles one count per pass, as SIMH's idle loop decrements its
; interval once per pass. A device completes in the cycle after the count
; that makes it due and its request is visible one cycle later, so the
; service check sits two words after each count (and after the fetch's).
WAIT:    seq=CONT
         seq=CJP cc=SERVICE next=FETCH
         cnt goto=WAIT
RESET:   seq=CJP cc=KERNEL cc_inv next=FETCH
         misc=RESET goto=FETCH
TRAPI:   misc=TRAPIR goto=FETCH
SCC:     ccop=SCC ccw goto=FETCH

; RTI and RTT pop the PC and PSW. On the 11/40 an RTI that sets T traps
; before the next instruction; RTT lets that instruction run first.
RTI:     call=POPPS
         a=T2 src=ZA fn=OR ccop=RTI misc=RTIT goto=FETCH
RTT:     seq=CJP cc=MMU cc_inv next=ILLOP
         call=POPPS
         a=T2 src=ZA fn=OR ccop=RTI goto=FETCH
POPPS:   a=SP src=ZA fn=OR ma
         d=MEM src=DZ fn=OR dest=RAMF b=T1
         a=SP d=IMM imm=2 src=DA fn=ADD ma
         d=MEM src=DZ fn=OR dest=RAMF b=T2
         a=SP b=SP d=IMM imm=4 src=DA fn=ADD dest=RAMF
         a=T1 b=PC src=ZA fn=OR dest=RAMF ret

; RTS R: PC <- R, R <- (SP)+ (no increment when R is SP).
RTS:     asel=IRD b=PC src=ZA fn=OR dest=RAMF
         a=SP src=ZA fn=OR ma
         d=MEM bsel=IRD src=DZ fn=OR dest=RAMF
         seq=CJP cc=DREG6 next=FETCH
         a=SP b=SP d=IMM imm=2 src=DA fn=ADD dest=RAMF goto=FETCH

BRANCH:  seq=CJP cc=BRANCH cc_inv next=FETCH
         a=PC b=PC d=IRBR src=DA fn=ADD dest=RAMF goto=FETCH

; JMP and JSR: register mode traps to 4 on the 11/20 (SIMH HAS_JREG4);
; JMP (R)+ and JSR R,(R)+ use the incremented register (11/20 quirk).
JMP:     seq=CJP cc=DSTREG next=PRVTRAP
         callmap=DST
         seq=CJP cc=DMODE2 next=JMP2
         d=MAR src=DZ fn=OR dest=RAMF b=PC goto=FETCH
JMP2:    asel=IRD b=PC src=ZA fn=OR dest=RAMF goto=FETCH

JSR:     seq=CJP cc=DSTREG next=PRVTRAP
         callmap=DST
         seq=CJP cc=DMODE2 next=JSR2
         d=MAR src=DZ fn=OR dest=RAMF b=T0 goto=JSR3
JSR2:    asel=IRD b=T0 src=ZA fn=OR dest=RAMF
JSR3:    a=SP b=SP d=IMM imm=2 src=DA fn=SUBR cn=ONE dest=RAMF ma misc=YEL
         asel=IRS src=ZA fn=OR mem=WRW
         a=PC bsel=IRS src=ZA fn=OR dest=RAMF
         a=T0 b=PC src=ZA fn=OR dest=RAMF goto=FETCH

; ------------------------------------------------------------ single operand
CLR:     seq=CJP cc=DSTREG next=CLR_R
         callmap=DST
         d=ZERO src=DZ fn=OR mem=WRX bm=IR ccop=NZ00 ccw goto=FETCH
CLR_R:   d=ZERO src=DZ fn=OR dest=RAMF b=DST bm=IR ccop=NZ00 goto=WB_R
COM:     call=SOPR
         a=DST b=DST d=IMM imm=0o177777 src=DA fn=XOR dest=RAMF bm=IR ccop=NZ01 goto=WB
INC:     call=SOPR
         a=DST b=DST d=IMM imm=1 src=DA fn=ADD dest=RAMF bm=IR ccop=NZV goto=WB
DEC:     call=SOPR
         a=DST b=DST d=IMM imm=1 src=DA fn=SUBR cn=ONE dest=RAMF bm=IR ccop=NZV goto=WB
NEG:     call=SOPR
         a=DST b=DST src=ZA fn=SUBS cn=ONE dest=RAMF bm=IR ccop=SUB goto=WB
ADC:     call=SOPR
         a=DST b=DST src=ZA fn=ADD cn=C dest=RAMF bm=IR ccop=ADD goto=WB
SBC:     call=SOPR
         a=DST b=DST src=ZA fn=SUBR cn=NOTC dest=RAMF bm=IR ccop=SUB goto=WB
TST:     call=SOPR
         a=DST src=ZA fn=OR bm=IR ccop=NZ00 ccw goto=FETCH
ROR:     call=SOPR
         a=DST b=DST src=ZA fn=OR dest=RAMD fill=C bm=IR shcap
         a=DST src=ZA fn=OR bm=IR ccop=SHIFT goto=WB
ROL:     call=SOPR
         a=DST b=DST src=ZA fn=OR dest=RAMU fill=C bm=IR shcap
         a=DST src=ZA fn=OR bm=IR ccop=SHIFT goto=WB
ASR:     call=SOPR
         a=DST b=DST src=ZA fn=OR dest=RAMD fill=SIGN bm=IR shcap
         a=DST src=ZA fn=OR bm=IR ccop=SHIFT goto=WB
ASL:     call=SOPR
         a=DST b=DST src=ZA fn=OR dest=RAMU fill=ZERO bm=IR shcap
         a=DST src=ZA fn=OR bm=IR ccop=SHIFT goto=WB
SWAB:    call=SOPR
         a=DST src=ZA fn=OR
         d=YSWAB src=DZ fn=OR dest=RAMF b=DST ccop=SWAB goto=WB

; ------------------------------------------------------------ double operand
MOV:     call=DOPW
         seq=CJP cc=DSTREG next=MOV_R
         a=SRC src=ZA fn=OR mem=WRX bm=IR ccop=NZ0 ccw goto=FETCH
MOV_R:   seq=CJP cc=BYTE next=MOVB_R
         a=SRC bsel=IRD src=ZA fn=OR dest=RAMF ccop=NZ0 ccw goto=FETCH
; MOVB to a register sign-extends the byte.
MOVB_R:  a=SRC src=ZA fn=OR bm=BYTE ccop=NZ0
         d=YSXB bsel=IRD src=DZ fn=OR dest=RAMF ccw goto=FETCH
CMP:     call=DOPR
         a=SRC b=DST src=AB fn=SUBS cn=ONE bm=IR ccop=SUB ccw goto=FETCH
BIT:     call=DOPR
         a=SRC b=DST src=AB fn=AND bm=IR ccop=NZ0 ccw goto=FETCH
BIC:     call=DOPR
         a=SRC b=DST src=AB fn=NOTRS dest=RAMF bm=IR ccop=NZ0 goto=WB
BIS:     call=DOPR
         a=SRC b=DST src=AB fn=OR dest=RAMF bm=IR ccop=NZ0 goto=WB
ADD:     call=DOPR
         a=SRC b=DST src=AB fn=ADD dest=RAMF ccop=ADD goto=WB
SUB:     call=DOPR
         a=SRC b=DST src=AB fn=SUBR cn=ONE dest=RAMF ccop=SUB goto=WB

; ------------------------------------------------------------ KT11-D
; MFPI src: push a word of the previous mode's space (or its register; R6
; is the previous mode's SP). The address is formed with the current
; registers; only the reference uses the previous mode's map. N, Z from
; the word, V cleared, C kept (SIMH), committed before the push.
MFPI:    seq=CJP cc=MMU cc_inv next=ILLOP
         seq=CJP cc=DSTREG next=MFPI_R
         callmap=DST
         d=MEM space=PREV src=DZ fn=OR dest=RAMF b=DST goto=MFPI_P
MFPI_R:  asel=IRD space=PREV src=ZA fn=OR dest=RAMF b=DST
MFPI_P:  a=DST src=ZA fn=OR ccop=NZ0 ccw
         a=SP b=SP d=IMM imm=2 src=DA fn=SUBR cn=ONE dest=RAMF ma misc=YEL
         a=DST src=ZA fn=OR mem=WRW goto=FETCH
; MTPI dst: pop a word and store it in the previous mode's space (or
; register); the pop comes first, so -(SP) and (SP)+ see the new SP.
MTPI:    seq=CJP cc=MMU cc_inv next=ILLOP
         a=SP src=ZA fn=OR ma
         d=MEM src=DZ fn=OR dest=RAMF b=SRC ccop=NZ0 ccw
         a=SP b=SP d=IMM imm=2 src=DA fn=ADD dest=RAMF
         seq=CJP cc=DSTREG next=MTPI_R
         callmap=DST
         a=SRC src=ZA fn=OR mem=WRW space=PREV goto=FETCH
MTPI_R:  a=SRC bsel=IRD space=PREV src=ZA fn=OR dest=RAMF goto=FETCH

; ------------------------------------------------------------ 11/40
; MARK n: SP <- PC + 2n, PC <- R5, R5 <- (SP)+.
MARK:    seq=CJP cc=MMU cc_inv next=ILLOP
         a=PC d=IRX src=DA fn=ADD dest=RAMF b=T0 ma
         a=R5 b=PC src=ZA fn=OR dest=RAMF
         d=MEM src=DZ fn=OR dest=RAMF b=R5
         a=T0 b=SP d=IMM imm=2 src=DA fn=ADD dest=RAMF goto=FETCH
; SXT dst: every bit of the word from N; Z = !N, V cleared. Written only.
SXT:     seq=CJP cc=MMU cc_inv next=ILLOP
         seq=CJP cc=DSTREG next=SXT_R
         callmap=DST
         d=NSXT src=DZ fn=OR mem=WRX ccop=SXT ccw goto=FETCH
SXT_R:   d=NSXT bsel=IRD src=DZ fn=OR dest=RAMF ccop=SXT ccw goto=FETCH
; XOR R,dst: word. With a memory destination the destination is read
; before the register (SIMH IS_SDSD), so XOR R2,(R2)+ uses the new R2.
XOR:     seq=CJP cc=MMU cc_inv next=ILLOP
         call=SOPR
         asel=IRS src=ZA fn=OR dest=RAMF b=SRC
         a=SRC b=DST src=AB fn=XOR dest=RAMF ccop=NZ0 goto=WB
; SOB R,n: R <- R - 1; unless zero, PC <- PC - 2n. Codes unchanged.
SOB:     seq=CJP cc=MMU cc_inv next=ILLOP
         asel=IRS bsel=IRS d=IMM imm=1 src=DA fn=SUBR cn=ONE dest=RAMF seq=CJP cc=Y_ZERO next=FETCH
         a=PC b=PC d=IRX src=DA fn=SUBR cn=ONE dest=RAMF goto=FETCH

; ------------------------------------------------------------ KE11-E EIS
; The EIS steps one bit per microcycle through the slices, with a 32-bit
; accumulator:Q pair. Q holds the constant 2 outside these routines and is
; restored at the end. The operand comes from the destination field (read
; first, as SIMH), the register R from the source field; R|1 is IRS1.
;
; MUL src,R: signed 16 x 16. AC (T0) = 0, Q = R; fifteen steps add the
; operand when Q0 is set and shift AC:Q right with the true sign of the sum
; (N xor V) entering AC15; the sixteenth step (Q0 is the multiplier's sign)
; subtracts. R = high, R|1 = low; N, Z of the product, V = 0, C when the
; product needs more than 16 bits.
MUL:     seq=CJP cc=EIS cc_inv next=ILLOP
         call=SOPR
         asel=IRS src=ZA fn=OR dest=QREG
         d=ZERO src=DZ fn=OR dest=RAMF b=T0 seq=LDCT next=14
MULL:    a=DST b=T0 csrc=Q0 fn=ADD dest=RAMQD fill=NXV seq=RPCT next=MULL
         a=DST b=T0 csrc=Q0 fn=SUBR cn=ONE dest=RAMQD fill=NXV
         src=ZQ fn=OR dest=RAMF b=T1 ccop=NZ00
         a=T0 d=YSXW src=DA fn=XOR ccop=MULC
         a=T0 bsel=IRS src=ZA fn=OR dest=RAMF ccop=ZAND ccw
         a=T1 bsel=IRS1 src=ZA fn=OR dest=RAMF
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH

; DIV src,R: R:R|1 / src, signed. Magnitudes first: AC (T0):Q = |dividend|,
; T1 = |divisor|. AC >= T1 means a quotient of 16 bits or more: overflow.
; Restoring division: shift AC:Q left, then for each of 16 bits compare
; (the carry goes to QB) and subtract when it fits, shifting QB into Q0
; with the next shift; the last bit enters through a shift of Q alone.
; Then the quotient's range for its sign and the signs of the results.
; Divide by zero: N0 Z1 V1 C1. Overflow: N = sign of the quotient, V1.
DIV:     seq=CJP cc=EIS cc_inv next=ILLOP
         call=SOPR
         a=DST src=ZA fn=OR seq=CJP cc=Y_ZERO next=DIVZ
         asel=IRS1 src=ZA fn=OR dest=QREG
         asel=IRS src=ZA fn=OR dest=RAMF b=T2
         a=T2 b=T0 src=ZA fn=OR dest=RAMF seq=CJP cc=YNEG cc_inv next=DIVP
         src=ZQ fn=SUBS cn=ONE dest=QREG misc=SETQB
         a=T0 b=T0 src=ZA fn=SUBS cn=QB dest=RAMF
DIVP:    a=DST b=T1 src=ZA fn=OR dest=RAMF seq=CJP cc=YNEG cc_inv next=DIVC
         a=DST b=T1 src=ZA fn=SUBS cn=ONE dest=RAMF
DIVC:    a=T1 b=T0 src=AB fn=SUBR cn=ONE seq=CJP cc=CARRY next=DIVOV
         b=T0 src=ZB fn=OR dest=RAMQU fill=ZERO seq=LDCT next=14
DIVL:    a=T1 b=T0 src=AB fn=SUBR cn=ONE misc=SETQB
         a=T1 b=T0 csrc=QB fn=SUBR cn=ONE dest=RAMQU fill=QB seq=RPCT next=DIVL
         a=T1 b=T0 src=AB fn=SUBR cn=ONE misc=SETQB
         a=T1 b=T0 csrc=QB fn=SUBR cn=ONE dest=RAMF
         b=SRC src=ZB fn=OR dest=RAMQU fill=QB
         a=T2 b=DST src=AB fn=XOR seq=CJP cc=YNEG next=DIVN
         src=ZQ fn=OR seq=CJP cc=YNEG next=DIVOV
DIVR:    a=T2 src=ZA fn=OR seq=CJP cc=YNEG cc_inv next=DIVW
         a=T0 b=T0 src=ZA fn=SUBS cn=ONE dest=RAMF
DIVW:    src=ZQ fn=OR bsel=IRS dest=RAMF ccop=NZ00 ccw
         a=T0 bsel=IRS1 src=ZA fn=OR dest=RAMF
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH
DIVN:    src=ZQ fn=SUBS cn=ONE dest=QREG seq=CJP cc=YNEG next=DIVR
         src=ZQ fn=OR seq=CJP cc=Y_ZERO next=DIVR
DIVOV:   a=T2 b=DST src=AB fn=XOR ccop=NV1 ccw
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH
DIVZ:    ccop=IMM imm=0o7 ccw goto=FETCH

; ASH src,R: count = src<5:0>, 1-31 left, 32-63 right by 64 - count. The
; Am2910 counter takes count - 1 from the ALU (disp=CNT) and the step word
; repeats; each left step ORs a sign change into V, every step keeps the
; bit shifted out for C.
ASH:     seq=CJP cc=EIS cc_inv next=ILLOP
         call=SOPR
         a=DST b=T1 d=IMM imm=0o77 src=DA fn=AND dest=RAMF misc=VCLR seq=CJP cc=Y_ZERO next=ASHE
         a=T1 d=IMM imm=0o40 src=DA fn=AND seq=CJP cc=Y_ZERO cc_inv next=ASHR
         a=T1 d=IMM imm=1 src=DA fn=SUBR cn=ONE seq=LDCT disp=CNT
ASHL:    bsel=IRS src=ZB fn=OR dest=RAMU fill=ZERO misc=VACC shcap seq=RPCT next=ASHL
ASHE:    asel=IRS src=ZA fn=OR ccop=ASH ccw goto=FETCH
ASHR:    a=T1 d=IMM imm=0o77 src=DA fn=XOR seq=LDCT disp=CNT
ASHRL:   bsel=IRS src=ZB fn=OR dest=RAMD fill=SIGN shcap seq=RPCT next=ASHRL
         asel=IRS src=ZA fn=OR ccop=ASH ccw goto=FETCH

; ASHC src,R: the same on R:R|1 (R in place, R|1 in Q). R is written
; (in place), then R|1, so an odd R ends with the low word, as SIMH.
ASHC:    seq=CJP cc=EIS cc_inv next=ILLOP
         call=SOPR
         asel=IRS1 src=ZA fn=OR dest=QREG
         a=DST b=T1 d=IMM imm=0o77 src=DA fn=AND dest=RAMF misc=VCLR seq=CJP cc=Y_ZERO next=ASHCE
         a=T1 d=IMM imm=0o40 src=DA fn=AND seq=CJP cc=Y_ZERO cc_inv next=ASHCR
         a=T1 d=IMM imm=1 src=DA fn=SUBR cn=ONE seq=LDCT disp=CNT
ASHCL:   bsel=IRS src=ZB fn=OR dest=RAMQU fill=ZERO misc=VACC shcap seq=RPCT next=ASHCL
ASHCE:   src=ZQ fn=OR ccop=NZ00
         asel=IRS src=ZA fn=OR ccop=ASHC ccw
         src=ZQ fn=OR bsel=IRS1 dest=RAMF
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH
ASHCR:   a=T1 d=IMM imm=0o77 src=DA fn=XOR seq=LDCT disp=CNT
ASHCRL:  bsel=IRS src=ZB fn=OR dest=RAMQD fill=SIGN shcap seq=RPCT next=ASHCRL
         goto=ASHCE

; ------------------------------------------------------------ KE11-F FIS
; FADD, FSUB, FMUL, FDIV R (07500R-07503R; bit 5 set is reserved): the
; operands are the two-word numbers at (R) (src) and (R)+4 (fac); the
; result replaces fac and R pops by 4. The fraction (hidden bit and 23
; bits) runs with three guard bits as a 27-bit value, high part in a slice
; register and low part in another or in Q, one bit per microcycle; it is
; rounded at the guard point and repacked. Results as SIMH fis11: zero
; when an exponent is 0 (FADD/FSUB keep the other operand), the larger
; operand when the exponents differ by 32 or more; overflow (exponent
; above 377), underflow (exponent 0 or less) and divide by zero store
; nothing, leave R and set the codes (V; N V; N V C), and trap to 244.
;
; Registers: SRC:T0 src (B), DST:T1 fac (A), T2 exponent of A and of the
; result, T3 exponent of B, then the exponent difference or the product's
; low word, T4 the result sign, T5 the sign difference, the product's
; high word or the quotient's high word.
FIS:     seq=CJP cc=FIS cc_inv next=ILLOP
         asel=IRD src=ZA fn=OR ma
         d=MEM src=DZ fn=OR dest=RAMF b=SRC
         asel=IRD d=IMM imm=2 src=DA fn=ADD ma
         d=MEM src=DZ fn=OR dest=RAMF b=T0
         asel=IRD d=IMM imm=4 src=DA fn=ADD ma
         d=MEM src=DZ fn=OR dest=RAMF b=DST
         asel=IRD d=IMM imm=6 src=DA fn=ADD ma
         d=MEM src=DZ fn=OR dest=RAMF b=T1
; Exponents: bits 14-7, through a doubling and a byte swap.
         a=DST b=DST src=AB fn=ADD
         d=YSWAB src=DZ fn=OR
         d=YLO src=DZ fn=OR dest=RAMF b=T2
         a=SRC b=SRC src=AB fn=ADD
         d=YSWAB src=DZ fn=OR
         d=YLO src=DZ fn=OR dest=RAMF b=T3
         seq=CJP cc=IR4 next=FMD
         seq=CJP cc=IR3 cc_inv next=FAD
         a=SRC b=SRC d=IMM imm=0o100000 src=DA fn=XOR dest=RAMF
; FADD (FSUB with the src sign inverted). A zero exponent gives the other
; operand (or 0); otherwise the larger magnitude goes to A.
FAD:     a=T2 src=ZA fn=OR seq=CJP cc=Y_ZERO next=FADZ
         a=T3 src=ZA fn=OR seq=CJP cc=Y_ZERO next=FRESA
         a=DST d=IMM imm=0o77777 src=DA fn=AND dest=QREG
         a=SRC d=IMM imm=0o77777 src=DA fn=AND dest=RAMF b=T5
         a=T0 b=T1 src=AB fn=SUBR cn=ONE misc=SETCY
         a=T5 src=AQ fn=SUBR cn=CY seq=CJP cc=CARRY next=FAD2
         a=DST src=ZA fn=OR dest=QREG
         a=SRC b=DST src=ZA fn=OR dest=RAMF
         src=ZQ fn=OR dest=RAMF b=SRC
         a=T1 src=ZA fn=OR dest=QREG
         a=T0 b=T1 src=ZA fn=OR dest=RAMF
         src=ZQ fn=OR dest=RAMF b=T0
         a=T2 src=ZA fn=OR dest=QREG
         a=T3 b=T2 src=ZA fn=OR dest=RAMF
         src=ZQ fn=OR dest=RAMF b=T3
FAD2:    a=T2 b=T3 src=AB fn=SUBS cn=ONE dest=RAMF
         a=T3 d=IMM imm=0o177740 src=DA fn=AND seq=CJP cc=Y_ZERO cc_inv next=FRESA
         a=DST d=IMM imm=0o100000 src=DA fn=AND dest=RAMF b=T4
         a=DST src=ZA fn=OR dest=RAMF b=T5
         a=SRC b=T5 src=AB fn=XOR dest=RAMF
         call=FGA
         call=FGB
; Align B: shift SRC:Q right by the difference; the bits out of Q0 gather
; in the sticky flip-flop, which borrows from a subtraction (SIMH keeps 64
; bits, so they borrow from the guarded fraction).
         a=T3 src=ZA fn=OR misc=VCLR seq=CJP cc=Y_ZERO next=FAD3
         a=T3 d=IMM imm=1 src=DA fn=SUBR cn=ONE seq=LDCT disp=CNT
FADL:    b=SRC src=ZB fn=OR dest=RAMQD fill=ZERO misc=STKY seq=RPCT next=FADL
FAD3:    a=T5 src=ZA fn=OR seq=CJP cc=YNEG next=FSB
         a=T1 src=AQ fn=ADD dest=QREG misc=SETCY
         a=SRC b=DST src=AB fn=ADD cn=CY dest=RAMF
         a=DST d=IMM imm=0o4000 src=DA fn=AND seq=CJP cc=Y_ZERO next=FNORM
         b=DST src=ZB fn=OR dest=RAMQD fill=ZERO
         a=T2 b=T2 d=IMM imm=1 src=DA fn=ADD dest=RAMF goto=FNORM
FSB:     a=T1 b=T1 src=AQ fn=SUBS cn=NSTK dest=RAMF misc=SETCY
         a=SRC b=DST src=AB fn=SUBR cn=CY dest=RAMF
         a=T1 src=ZA fn=OR dest=QREG
         a=DST src=AQ fn=OR seq=CJP cc=Y_ZERO next=FRESZ
; Normalize (DST:Q, hidden bit at 26), round at the guard point, drop the
; guard bits, check the exponent and pack.
FNORM:   a=DST d=IMM imm=0o2000 src=DA fn=AND seq=CJP cc=Y_ZERO cc_inv next=FRND
         b=DST src=ZB fn=OR dest=RAMQU fill=ZERO
         a=T2 b=T2 d=IMM imm=1 src=DA fn=SUBR cn=ONE dest=RAMF goto=FNORM
FRND:    d=IMM imm=4 src=DQ fn=ADD dest=QREG misc=SETCY
         b=DST src=ZB fn=ADD cn=CY dest=RAMF
         a=DST d=IMM imm=0o4000 src=DA fn=AND seq=CJP cc=Y_ZERO next=FGRD
         b=DST src=ZB fn=OR dest=RAMQD fill=ZERO
         a=T2 b=T2 d=IMM imm=1 src=DA fn=ADD dest=RAMF
FGRD:    b=DST src=ZB fn=OR dest=RAMQD fill=ZERO
         b=DST src=ZB fn=OR dest=RAMQD fill=ZERO
         b=DST src=ZB fn=OR dest=RAMQD fill=ZERO
         a=T2 d=IMM imm=0o400 src=DA fn=SUBR cn=ONE seq=CJP cc=YNEG cc_inv next=FOVF
         a=T2 d=IMM imm=1 src=DA fn=SUBR cn=ONE seq=CJP cc=YNEG next=FUNF
         a=T2 src=ZA fn=OR
         d=YSWAB src=DZ fn=OR dest=RAMD fill=ZERO b=T2
         a=DST b=DST d=IMM imm=0o177 src=DA fn=AND dest=RAMF
         a=T2 b=DST src=AB fn=OR dest=RAMF
         a=T4 b=DST src=AB fn=OR dest=RAMF
; Store DST:Q at (R)+4, codes N Z 0 0 from the high word, R += 4.
FWR:     asel=IRD d=IMM imm=4 src=DA fn=ADD ma
         a=DST src=ZA fn=OR mem=WRW ccop=NZ00
         asel=IRD d=IMM imm=6 src=DA fn=ADD ma
         src=ZQ fn=OR mem=WRW ccw
         asel=IRD bsel=IRD d=IMM imm=4 src=DA fn=ADD dest=RAMF
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH
FRESA:   a=T1 src=ZA fn=OR dest=QREG goto=FWR
FADZ:    a=T3 src=ZA fn=OR seq=CJP cc=Y_ZERO next=FRESZ
         a=SRC b=DST src=ZA fn=OR dest=RAMF
         a=T0 src=ZA fn=OR dest=QREG goto=FWR
FRESZ:   d=ZERO src=DZ fn=OR dest=RAMF b=DST
         d=ZERO src=DZ fn=OR dest=QREG goto=FWR
FOVF:    ccop=IMM imm=0o2 ccw misc=FPE
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH
FUNF:    ccop=IMM imm=0o12 ccw misc=FPE
         d=IMM imm=2 src=DZ fn=OR dest=QREG goto=FETCH
FDVZ:    ccop=IMM imm=0o13 ccw misc=FPE goto=FETCH

; Unpack: hidden bit in, three guard bits below (A in DST:T1, B in SRC:Q).
FGA:     a=DST b=DST d=IMM imm=0o177 src=DA fn=AND dest=RAMF
         a=DST b=DST d=IMM imm=0o200 src=DA fn=OR dest=RAMF
         a=T1 src=ZA fn=OR dest=QREG
         b=DST src=ZB fn=OR dest=RAMQU fill=ZERO
         b=DST src=ZB fn=OR dest=RAMQU fill=ZERO
         b=DST src=ZB fn=OR dest=RAMQU fill=ZERO
         src=ZQ fn=OR dest=RAMF b=T1 ret
FGB:     a=SRC b=SRC d=IMM imm=0o177 src=DA fn=AND dest=RAMF
         a=SRC b=SRC d=IMM imm=0o200 src=DA fn=OR dest=RAMF
         a=T0 src=ZA fn=OR dest=QREG
         b=SRC src=ZB fn=OR dest=RAMQU fill=ZERO
         b=SRC src=ZB fn=OR dest=RAMQU fill=ZERO
         b=SRC src=ZB fn=OR dest=RAMQU fill=ZERO ret
FSGN:    a=DST src=ZA fn=OR dest=RAMF b=T4
         a=SRC b=T4 src=AB fn=XOR dest=RAMF
         a=T4 b=T4 d=IMM imm=0o100000 src=DA fn=AND dest=RAMF ret

; FMUL: exponent EA + EB - 200; 24 shift-add steps of A's fraction (the
; multiplier, through Q: low word, then the high eight bits) on B's
; guarded fraction (SRC:T0), the sum in T5:T3 shifting right into Q.
FMD:     seq=CJP cc=IR3 next=FDV
         a=T2 src=ZA fn=OR seq=CJP cc=Y_ZERO next=FRESZ
         a=T3 src=ZA fn=OR seq=CJP cc=Y_ZERO next=FRESZ
         a=T3 b=T2 src=AB fn=ADD dest=RAMF
         a=T2 b=T2 d=IMM imm=0o200 src=DA fn=SUBR cn=ONE dest=RAMF
         call=FSGN
         a=DST b=DST d=IMM imm=0o177 src=DA fn=AND dest=RAMF
         a=DST b=DST d=IMM imm=0o200 src=DA fn=OR dest=RAMF
         call=FGB
         src=ZQ fn=OR dest=RAMF b=T0
         d=ZERO src=DZ fn=OR dest=RAMF b=T3
         d=ZERO src=DZ fn=OR dest=RAMF b=T5
         a=T1 src=ZA fn=OR dest=QREG seq=LDCT next=15
         call=FMLS
         a=DST src=ZA fn=OR dest=QREG seq=LDCT next=7
         call=FMLS
         a=T5 b=DST src=ZA fn=OR dest=RAMF
         a=T3 src=ZA fn=OR dest=QREG goto=FNORM
FMLS:    a=T0 b=T3 csrc=Q0 fn=ADD dest=RAMF misc=SETCY
         a=SRC b=T5 csrc=Q0 fn=ADD cn=CY dest=RAMD fill=ZERO shcap
         b=T3 src=ZB fn=OR dest=RAMQD fill=SHC seq=RPCT next=FMLS
         ret

; FDIV: a zero divisor (exponent 0 and sign set or fraction 0) traps; a
; zero dividend gives 0. Exponent EA - EB + 201; 27 restoring steps on
; the guarded fractions: compare (borrow chain through CY, the result to
; QB), subtract when it fits while shifting A left, shift QB into the
; quotient T5:Q.
FDV:     a=T3 src=ZA fn=OR seq=CJP cc=Y_ZERO cc_inv next=FDV1
         a=SRC src=ZA fn=OR seq=CJP cc=YNEG next=FDVZ
         a=SRC b=T0 src=AB fn=OR seq=CJP cc=Y_ZERO next=FDVZ
FDV1:    a=T2 src=ZA fn=OR seq=CJP cc=Y_ZERO next=FRESZ
         a=T3 b=T2 src=AB fn=SUBR cn=ONE dest=RAMF
         a=T2 b=T2 d=IMM imm=0o201 src=DA fn=ADD dest=RAMF
         call=FSGN
         call=FGA
         call=FGB
         src=ZQ fn=OR dest=RAMF b=T0
         d=ZERO src=DZ fn=OR dest=QREG
         d=ZERO src=DZ fn=OR dest=RAMF b=T5 seq=LDCT next=26
FDL:     a=T0 b=T1 src=AB fn=SUBR cn=ONE misc=SETCY
         a=SRC b=DST src=AB fn=SUBR cn=CY misc=SETQB
         a=T0 b=T1 csrc=QB fn=SUBR cn=ONE dest=RAMU fill=ZERO shcap misc=SETCY
         a=SRC b=DST csrc=QB fn=SUBR cn=CY dest=RAMU fill=SHC
         b=T5 src=ZB fn=OR dest=RAMQU fill=QB seq=RPCT next=FDL
         a=T5 b=DST src=ZA fn=OR dest=RAMF goto=FNORM
