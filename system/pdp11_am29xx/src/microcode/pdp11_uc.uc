; PDP-11/20 (KA11) microcode for four Am2901 slices and an Am2910, with the
; 11/40 build's instructions and memory management (cc=MMU).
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
@op 0o0740-0o0747 XOR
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
; Each is a reserved instruction on the 11/20. EIS (the KE11-E option),
; FIS, FPP, MTPS, MFPS, SPL and MFPT are reserved on both.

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
