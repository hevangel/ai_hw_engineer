; PDP-10 (KA10) microcode for nine Am2901 slices and an Am2910.
;
; Slice registers: AR (the effective-address word, then scratch), BR (a copy
; of AC loaded at dispatch), MB (the operand), T0-T12 scratch. The Q register
; holds the low word of double-length operations.
;
; Timing rule (see pdp10_am29xx.sv): a word's conditions, flag updates and
; fast-memory/memory writes see the Y of that same word. A word can read the
; Y of the previous word through d=YP or d=SWAP.
;
; Instruction behaviour follows SIMH kx10_cpu.c (KA10 build); the comments
; name the SIMH variable a step mirrors where that helps.

; ------------------------------------------------------------ power-up, idle
@org 0
RESET:  nop
IDLE:   seq=CJP cc=RUN cc_inv next=IDLH

; ------------------------------------------------------------ fetch and EA
FETCH:  ma=PC misc=ISTART
FETCHM: d=MEM b=AR dest=RAMF ir_load eaop=CAP cnt=MEM misc=CLR_BYF5
EALOOP: seq=CJP cc=IDX next=EAX
        src=ZA a=AR eaop=LOAD ma=Y seq=CJP cc=IND next=EAI
; The EA tick is one of SIMH's two event-check points (the other is the
; end-of-instruction tick): a device completion falls due only on a tick
; word, and the interrupt check two words later sees what it raised.
EA2:    cnt=TICK
; The word after a tick waits while the RP10's data channel finishes a
; service that falls due at the tick (it holds core; pdp10_rp10.sv).
EAW:    seq=CJP cc=CHWAIT next=EAW
        seq=CJP cc=PI_RQ next=STPI
DISP:   trace d=FMAC b=BR dest=RAMF misc=DISP disp=MAP seq=JMAP
EAX:    d=IMMR imm=0o777777 fn=AND src=DA a=AR b=AR dest=RAMF
        d=FMX src=DA a=AR b=AR dest=RAMF eaop=LOAD ma=Y seq=CJP cc=IND cc_inv next=EA2
EAI:    d=MEM b=AR dest=RAMF eaop=CAP cnt=MEM
        cnt=TICK
EIW:    seq=CJP cc=CHWAIT next=EIW
        seq=CJP cc=PI_RQ cc_inv next=EALOOP
STPI:   pi=START
        ma=PIVEC seq=CJP cc=TRUE next=FETCHM
; FABORT: the instruction fetch failed (protection or non-existent memory;
; the glue replaced the fetch word). As SIMH's KA10, take a pending
; interrupt, else end the instruction. The flag set by the failed fetch
; reaches the PI request check two words later.
FABORT: nop
        nop
        seq=CJP cc=PI_RQ next=STPI
        seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ instruction end
; LAST: normal end (SIMH f_load_pc = f_inst_fetch = 1).
LAST:   pc=INCNP seq=CJP cc=PI_CYCLE next=LPI
; The end-of-instruction tick is SIMH's loop top: an address stop set
; during the instruction halts the machine here (misc=ASTOP).
LEND:   cnt=TICK misc=ASTOP seq=CJP cc=PI_RESTORE next=LRST
LEW:    seq=CJP cc=CHWAIT cc_inv next=IDLE
        seq=CJP cc=TRUE next=LEW
LRST:   pi=RESTORE seq=CJP cc=CHWAIT cc_inv next=IDLE
        seq=CJP cc=TRUE next=LEW
; LASTX: next instruction comes from MA without loading PC (UUO, XCT).
LASTX:  pc=INCNP seq=CJP cc=PI_CYCLE next=LPI
        cnt=TICK seq=CJP cc=PI_RESTORE next=LXR
LXW:    seq=CJP cc=CHWAIT cc_inv next=FETCHM
        seq=CJP cc=TRUE next=LXW
LXR:    pi=RESTORE seq=CJP cc=CHWAIT cc_inv next=FETCHM
        seq=CJP cc=TRUE next=LXW
; LASTB: byte pointer pass two; AR holds the pointer word.
LASTB:  seq=CJP cc=PI_CYCLE next=LPI
        cnt=TICK misc=ASTOP seq=CJP cc=PI_RESTORE cc_inv next=LB1
        pi=RESTORE
; An address stop after pass one halts with PC at the byte instruction
; and BYTI set, so CONTINUE runs pass two.
LB1:    src=ZA a=AR seq=CJP cc=RUNGO next=LB2
        seq=CJP cc=RUN cc_inv next=IDLE
        seq=CJP cc=TRUE next=LB1
LB2:    d=YP b=AR dest=RAMF eaop=CAP seq=CJP cc=TRUE next=EALOOP

; Interrupt-cycle end (SIMH "last:" with pi_cycle set).
LPI:    seq=CJP cc=IO_BLK next=LPIO
        seq=CJP cc=PI_HOLD cc_inv next=LPI3
        seq=CJP cc=PC_INH next=LPI3
        seq=CJP cc=IOI cc_inv next=LPI2
        pi=REVECT
LPI2:   ma=PIVEC pi=CLR_OVHOLD seq=CJP cc=TRUE next=FETCHM
LPI3:   pi=HOLD_END seq=CJP cc=TRUE next=LEND
LPIO:   pi=HOLD_OV seq=CJP cc=PI_OV next=LPIX
        pi=DISMISS seq=CJP cc=TRUE next=LEND
LPIX:   ma=PIVEC seq=CJP cc=TRUE next=FETCHM

; ------------------------------------------------------------ subroutines
; GETOP: MB <- operand. Mode (IR bits 1-0): 1 is 0,,E; 0, 2 and 3 read E.
GETOP:  seq=CJP cc=IR4 cc_inv next=GOMEM
        seq=CJP cc=IR5 next=GOMEM
        d=E b=MB dest=RAMF seq=CRTN cc=TRUE
GOMEM:  d=MEM cnt=MEM rmw=IR5 b=MB dest=RAMF seq=CRTN cc=TRUE

; PUTRES: store the previous word's Y by mode: 0,1 AC; 2 memory; 3 both.
; Every word passes Y on through d=YP.
PUTRES: d=YP seq=CJP cc=IR5 next=PUTM
        d=YP fm=AC seq=CJP cc=TRUE next=LAST
PUTM:   d=YP mem_we cnt=MEM seq=CJP cc=IR4 cc_inv next=LAST
        d=YP fm=AC seq=CJP cc=TRUE next=LAST

; Store for "self" modes: memory, and AC if AC is not 0.
; DSTORE: AC <- T0, AC+1 <- Q.
DSTORE: src=ZA a=T0 fm=AC
        src=ZQ fm=AC1 seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ UUOs
MUUO:   misc=UUO
LUUO:   ma=IMM imm=0o40
        d=UUOW mem_we cnt=MEM ma=INC pc=INH seq=CJP cc=TRUE next=LASTX
UNASG:  misc=UUO ma=IMM imm=0o60
        d=UUOW mem_we cnt=MEM ma=INC seq=CJP cc=TRUE next=LASTX

; ------------------------------------------------------------ 200 MOVE group
MOVE:   d=MEM cnt=MEM fm=AC seq=CJP cc=TRUE next=LAST
MOVEI:  d=E fm=AC seq=CJP cc=TRUE next=LAST
MOVEM:  d=FMAC mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
MOVES:  d=MEM mem_we cnt=MEM2 rmw=ONE fm=ACNZ seq=CJP cc=TRUE next=LAST
MOVS:   d=MEM cnt=MEM
        d=SWAP fm=AC seq=CJP cc=TRUE next=LAST
MOVSI:  d=E
        d=SWAP fm=AC seq=CJP cc=TRUE next=LAST
MOVSM:  d=FMAC
        d=SWAP mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
MOVSS:  d=MEM cnt=MEM rmw=ONE
        d=SWAP mem_we cnt=MEM fm=ACNZ seq=CJP cc=TRUE next=LAST
MOVN:   d=MEM cnt=MEM fn=SUBR cn=ONE flg=NEG fm=AC seq=CJP cc=TRUE next=LAST
MOVNI:  d=E fn=SUBR cn=ONE flg=NEG fm=AC seq=CJP cc=TRUE next=LAST
MOVNM:  d=FMAC fn=SUBR cn=ONE flg=NEG mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
MOVNS:  d=MEM fn=SUBR cn=ONE flg=NEG mem_we cnt=MEM2 rmw=ONE fm=ACNZ seq=CJP cc=TRUE next=LAST
MOVM:   d=MEM cnt=MEM fm=AC seq=CJP cc=Y_NEG cc_inv next=LAST
        d=YP fn=SUBR cn=ONE flg=NEG fm=AC seq=CJP cc=TRUE next=LAST
MOVMI:  d=E fm=AC seq=CJP cc=TRUE next=LAST
MOVMM:  d=FMAC mem_we cnt=MEM seq=CJP cc=Y_NEG cc_inv next=LAST
        d=YP fn=SUBR cn=ONE flg=NEG mem_we seq=CJP cc=TRUE next=LAST
MOVMS:  d=MEM mem_we cnt=MEM2 rmw=ONE fm=ACNZ seq=CJP cc=Y_NEG cc_inv next=LAST
        d=YP fn=SUBR cn=ONE flg=NEG mem_we fm=ACNZ seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 220 IMUL/MUL
; Magnitude multiply: T0 = |operand|, Q = |AC|, T1:Q accumulates the
; 72-bit product, 36 steps of add-and-shift-right with Q[0] steering the
; add (alux=MULQ). F1 = sign of the product (SIMH flag3).
MUL:    seq=CJS cc=TRUE next=GETOP
        src=ZA a=MB f1=YNEG seq=CJP cc=Y_ZERO next=MZERO
        src=ZA a=MB b=T0 dest=RAMF seq=CJP cc=Y_NEG cc_inv next=MU1
        fn=SUBS src=ZA a=MB b=T0 dest=RAMF cn=ONE
MU1:    src=ZA a=BR dest=QREG f1=XYNEG seq=CJP cc=Y_ZERO next=MZERO
        src=ZA a=BR seq=CJP cc=Y_NEG cc_inv next=MU2
        fn=SUBS src=ZA a=BR cn=ONE dest=QREG
MU2:    src=ZA a=BR seq=CJP cc=Y_ISSIGN cc_inv next=MU3
        f1=TGL
MU3:    d=ZERO b=T1 dest=RAMF seq=LDCT next=35
MULLP:  alux=MULQ src=AB a=T0 b=T1 dest=RAMQD rfill=CY qfill=RX seq=RPCT next=MULLP
        ; T1 <- product >> 35, Q <- product & 377777777777
        src=ZB b=T1 dest=RAMQU rfill=QX qfill=ZERO
        src=ZB b=T12 dest=RAMQD rfill=ZERO qfill=ZERO
        seq=CJP cc=IR6 next=MULL
        ; IMUL: overflow when the high part exceeds flag3
        src=ZA a=T1 seq=CJP cc=Y_ZERO next=IMN
        seq=CJP cc=F1 cc_inv next=IMOV
        d=IMMR imm=1 fn=XOR src=DA a=T1 seq=CJP cc=Y_ZERO next=IMN
IMOV:   flg=OVRG
IMN:    src=ZQ b=AR dest=RAMF seq=CJP cc=F1 cc_inv next=MULST
        fn=SUBS src=ZQ cn=ONE b=AR dest=RAMF
        d=SIGN fn=OR src=DA a=AR b=AR dest=RAMF seq=CJP cc=TRUE next=MULST
MULL:   src=ZA a=T1 seq=CJP cc=Y_NEG cc_inv next=ML1
        flg=OVRG
ML1:    seq=CJP cc=F1 cc_inv next=ML3
        fn=SUBS src=ZQ cn=ONE dest=QREG seq=CJP cc=Y_MAGZERO next=ML2
        fn=XNOR src=ZA a=T1 b=T1 dest=RAMF
        d=SIGN fn=NOTRS src=DQ dest=QREG seq=CJP cc=TRUE next=ML3
ML2:    fn=SUBS src=ZA a=T1 b=T1 cn=ONE dest=RAMF
ML3:    d=SIGN fn=NOTRS src=DQ dest=QREG
        src=ZA a=T1 b=AR dest=RAMF seq=CJP cc=Y_NEG cc_inv next=MULST
        d=SIGN fn=OR src=DQ dest=QREG
        src=ZA a=BR seq=CJP cc=Y_ISSIGN cc_inv next=MULST
        flg=OVR seq=CJP cc=TRUE next=MULST
MZERO:  d=ZERO b=AR dest=RAMF
        d=ZERO dest=QREG
; mul_done: AR = result (high), Q = low word.
MULST:  seq=CJP cc=IR5 cc_inv next=MS1
        src=ZA a=AR mem_we cnt=MEM seq=CJP cc=IR4 cc_inv next=LAST
MS1:    seq=CJP cc=IR6 cc_inv next=MS2
        src=ZQ fm=AC1
MS2:    src=ZA a=AR fm=AC seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 230 IDIV/DIV
; The KA10 non-restoring divide (SIMH case 0234), with the signed divisor in
; T2 (F3 = its sign), dividend high word in T1 and low word in Q. IDIV
; enters with the sign-extended single word. alux=DIVQ makes each step add
; or subtract from F3 xor Q[0].
DIV:    seq=CJS cc=TRUE next=GETOP
        src=ZA a=MB b=T2 dest=RAMF f3=YNEG
        seq=CJP cc=IR6 next=DV1
        src=ZA a=BR dest=QREG seq=CJP cc=Y_NEG next=DVN1
        d=ZERO b=T1 dest=RAMF seq=CJP cc=TRUE next=DV2
DVN1:   d=ONES b=T1 dest=RAMF seq=CJP cc=TRUE next=DV2
DV1:    d=FMAC1 dest=QREG
        src=ZA a=BR b=T1 dest=RAMF
DV2:    src=ZA a=T1 f1=YNEG seq=CJP cc=Y_NEG cc_inv next=DV3
        fn=SUBS src=ZQ cn=ONE dest=QREG seq=CJP cc=Y_MAGZERO next=DVN2
        fn=XNOR src=ZA a=T1 b=T1 dest=RAMF seq=CJP cc=TRUE next=DV3
DVN2:   fn=SUBS src=ZA a=T1 b=T1 cn=ONE dest=RAMF
DV3:    seq=CJP cc=F3 next=DV3N
        fn=SUBR src=AB a=T2 b=T1 cn=ONE seq=CJP cc=Y_NEG cc_inv next=DVOV
        seq=CJP cc=TRUE next=DV4
DV3N:   fn=ADD src=AB a=T2 b=T1 seq=CJP cc=Y_NEG cc_inv next=DVOV
DV4:    src=ZB b=T12 dest=RAMQU qfill=ONE seq=LDCT next=34
DVLP:   alux=DIVQ src=AB a=T2 b=T1 dest=RAMQU rfill=QX qfill=NOTY0 seq=RPCT next=DVLP
        alux=DIVQ src=AB a=T2 b=T1 dest=RAMF f2=YNEG
        src=ZB b=T12 dest=RAMQU qfill=NF2
        src=ZA a=T1 seq=CJP cc=Y_NEG cc_inv next=DV5
        seq=CJP cc=F3 next=DV4N
        fn=ADD src=AB a=T2 b=T1 dest=RAMF seq=CJP cc=TRUE next=DV5
DV4N:   fn=SUBR src=AB a=T2 b=T1 cn=ONE dest=RAMF
DV5:    seq=CJP cc=F1 cc_inv next=DV6
        fn=SUBS src=ZA a=T1 b=T1 cn=ONE dest=RAMF
DV6:    seq=CJP cc=F1 next=DV7
        seq=CJP cc=F3 cc_inv next=DV8
        seq=CJP cc=TRUE next=DVNQ
DV7:    seq=CJP cc=F3 next=DV8
DVNQ:   fn=SUBS src=ZQ cn=ONE dest=QREG
DV8:    src=ZQ b=AR dest=RAMF
        seq=CJP cc=IR5 cc_inv next=DV9
        src=ZA a=AR mem_we cnt=MEM seq=CJP cc=IR4 cc_inv next=LAST
DV9:    src=ZA a=AR fm=AC
        src=ZA a=T1 fm=AC1 seq=CJP cc=TRUE next=LAST
DVOV:   flg=DCK seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 240 shifts
ASH:    d=E sc=SHC
        src=ZA a=BR b=T0 dest=RAMF f1=YNEG f2=CLR seq=CJP cc=SC_ZERO next=LAST
        d=E seq=CJP cc=Y_B18 next=ASHR
ASHL:   src=ZB b=T0 dest=RAMU rfill=ZERO f2=ASHOV sc=DEC seq=CJP cc=SC_ONE cc_inv next=ASHL
ASHFIX: d=SIGN fn=NOTRS src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=F1 cc_inv next=ASH2
        d=SIGN fn=OR src=DA a=T0 b=T0 dest=RAMF
ASH2:   seq=CJP cc=F2 cc_inv next=ASH3
        flg=OVR
ASH3:   src=ZA a=T0 fm=AC seq=CJP cc=TRUE next=LAST
ASHR:   src=ZB b=T0 dest=RAMD rfill=SIGN sc=DEC seq=CJP cc=SC_ONE cc_inv next=ASHR
        seq=CJP cc=TRUE next=ASH3

ROT:    d=E sc=SHCR
        src=ZA a=BR b=T0 dest=RAMF seq=CJP cc=SC_ZERO next=LAST
        d=E seq=CJP cc=Y_B18 next=ROTR
ROTL:   src=ZB b=T0 dest=RAMU rfill=ROT sc=DEC seq=CJP cc=SC_ONE cc_inv next=ROTL
        seq=CJP cc=TRUE next=ASH3
ROTR:   src=ZB b=T0 dest=RAMD rfill=ROT sc=DEC seq=CJP cc=SC_ONE cc_inv next=ROTR
        seq=CJP cc=TRUE next=ASH3

LSH:    d=E sc=SHC
        src=ZA a=BR b=T0 dest=RAMF seq=CJP cc=SC_ZERO next=LAST
        d=E seq=CJP cc=Y_B18 next=LSHR
LSHL:   src=ZB b=T0 dest=RAMU rfill=ZERO sc=DEC seq=CJP cc=SC_ONE cc_inv next=LSHL
        seq=CJP cc=TRUE next=ASH3
LSHR:   src=ZB b=T0 dest=RAMD rfill=ZERO sc=DEC seq=CJP cc=SC_ONE cc_inv next=LSHR
        seq=CJP cc=TRUE next=ASH3

JFFO:   src=ZA a=BR b=T0 dest=RAMF sc=IMM imm=0 seq=CJP cc=Y_ZERO next=JF0
        pc=E
JFL:    src=ZA a=T0 seq=CJP cc=Y_NEG next=JFD
        src=ZB b=T0 dest=RAMU rfill=ZERO sc=INC seq=CJP cc=TRUE next=JFL
JFD:    d=SC fm=AC1 seq=CJP cc=TRUE next=LAST
JF0:    d=ZERO fm=AC1 seq=CJP cc=TRUE next=LAST

; Double shifts: T0 = AC, Q = AC+1.
ASHC:   d=E sc=SHC
        src=ZA a=BR b=T0 dest=RAMF f1=YNEG f2=CLR seq=CJP cc=SC_ZERO next=LAST
        d=FMAC1 dest=QREG
        src=ZB b=T12 dest=RAMQU qfill=ZERO
        d=E seq=CJP cc=Y_B18 next=ASHCR
ASHCL:  src=ZB b=T0 dest=RAMQU rfill=QX qfill=ZERO f2=ASHOV sc=DEC seq=CJP cc=SC_ONE cc_inv next=ASHCL
        seq=CJP cc=TRUE next=ASHCE
ASHCR:  src=ZB b=T0 dest=RAMQD rfill=F1 qfill=RX sc=DEC seq=CJP cc=SC_ONE cc_inv next=ASHCR
ASHCE:  src=ZB b=T12 dest=RAMQD qfill=F1
        d=SIGN fn=NOTRS src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=F1 cc_inv next=ASHC2
        d=SIGN fn=OR src=DA a=T0 b=T0 dest=RAMF
ASHC2:  seq=CJP cc=F2 cc_inv next=DSTORE
        flg=OVR seq=CJP cc=TRUE next=DSTORE

ROTC:   d=E sc=SHCR
        src=ZA a=BR b=T0 dest=RAMF seq=CJP cc=SC_ZERO next=LAST
        d=FMAC1 dest=QREG
        d=E seq=CJP cc=Y_B18 next=ROTCR
ROTCL:  src=ZB b=T0 dest=RAMQU rfill=QX qfill=RX sc=DEC seq=CJP cc=SC_ONE cc_inv next=ROTCL
        seq=CJP cc=TRUE next=DSTORE
ROTCR:  src=ZB b=T0 dest=RAMQD rfill=QX qfill=RX sc=DEC seq=CJP cc=SC_ONE cc_inv next=ROTCR
        seq=CJP cc=TRUE next=DSTORE

LSHC:   d=E sc=SHC
        src=ZA a=BR b=T0 dest=RAMF seq=CJP cc=SC_ZERO next=LAST
        d=FMAC1 dest=QREG
        d=E seq=CJP cc=Y_B18 next=LSHCR
LSHCL:  src=ZB b=T0 dest=RAMQU rfill=QX qfill=ZERO sc=DEC seq=CJP cc=SC_ONE cc_inv next=LSHCL
        seq=CJP cc=TRUE next=DSTORE
LSHCR:  src=ZB b=T0 dest=RAMQD rfill=ZERO qfill=RX sc=DEC seq=CJP cc=SC_ONE cc_inv next=LSHCR
        seq=CJP cc=TRUE next=DSTORE

; ------------------------------------------------------------ 250-257
EXCH:   d=MEM cnt=MEM b=MB dest=RAMF
        d=FMAC mem_we cnt=MEM
        src=ZA a=MB fm=AC seq=CJP cc=TRUE next=LAST

BLT:    src=ZA a=BR b=T1 dest=RAMF
BLTLP:  seq=CJP cc=PI_RQ next=BLTINT
        src=ZA a=T1 ma=YL
        d=MEM cnt=MEM b=MB dest=RAMF
        src=ZA a=T1 ma=Y
        src=ZA a=MB mem_we cnt=MEM
        d=IMMR imm=0o777777 fn=AND src=DA a=T1 b=T2 dest=RAMF
        d=E fn=SUBR src=DA a=T2 cn=ONE f2=YNEG
        d=IMMB imm=1 src=DA a=T1 b=T1 dest=RAMF seq=CJP cc=F2 next=BLTLP
        seq=CJP cc=TRUE next=LAST
BLTINT: src=ZA a=T1 fm=AC pc=INH seq=CJP cc=TRUE next=LAST

AOBJP:  d=IMMB imm=1 src=DA a=BR fm=AC seq=CJP cc=Y_NEG next=LAST
        pc=E seq=CJP cc=TRUE next=LAST
AOBJN:  d=IMMB imm=1 src=DA a=BR fm=AC seq=CJP cc=Y_NEG cc_inv next=LAST
        pc=E seq=CJP cc=TRUE next=LAST

JRST:   flg=CLR_USER_UP
        seq=CJP cc=IR3 cc_inv next=JR1
        seq=CJP cc=IO_TRAP next=MUUO
        pi=RESTORE_REQ
JR1:    seq=CJP cc=IR2 cc_inv next=JR2
        seq=CJP cc=IO_TRAP next=MUUO
        misc=HALT
JR2:    pc=E seq=CJP cc=IR1 cc_inv next=JR3
        src=ZA a=AR flg=JRST
JR3:    seq=CJP cc=IR0 cc_inv next=LAST
        flg=SET_USER seq=CJP cc=TRUE next=LAST

JFCL:   seq=CJP cc=JFCL cc_inv next=JF1
        pc=E
JF1:    flg=JFCL seq=CJP cc=TRUE next=LAST

XCT:    ma=E pc=INH seq=CJP cc=TRUE next=LASTX

NOOP:   seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 260 stack, jumps
PUSHJ:  d=IMMB imm=1 src=DA a=BR b=BR dest=RAMF ma=Y seq=CJP cc=CY0 cc_inv next=PJ1
        misc=PUSHOVF
PJ1:    d=PCW mem_we cnt=MEM flg=CLR_BYTI_USER pc=E
        src=ZA a=BR fm=AC seq=CJP cc=TRUE next=LAST
PUSH:   d=MEM cnt=MEM b=MB dest=RAMF
        d=IMMB imm=1 src=DA a=BR b=BR dest=RAMF ma=Y seq=CJP cc=CY0 cc_inv next=PU1
        misc=PUSHOVF
PU1:    src=ZA a=MB mem_we cnt=MEM
        src=ZA a=BR fm=AC seq=CJP cc=TRUE next=LAST
POP:    src=ZA a=BR ma=Y
        d=MEM cnt=MEM b=MB dest=RAMF ma=E
        d=IMMB imm=1 fn=SUBR src=DA cn=ONE a=BR b=BR dest=RAMF fm=AC seq=CJP cc=CY0 next=PO1
        misc=PUSHOVF
PO1:    src=ZA a=MB mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
POPJ:   src=ZA a=BR ma=Y
        d=MEM cnt=MEM pc=Y
        d=IMMB imm=1 fn=SUBR src=DA cn=ONE a=BR fm=AC seq=CJP cc=CY0 next=LAST
        misc=PUSHOVF seq=CJP cc=TRUE next=LAST
JSR:    d=PCW mem_we cnt=MEM flg=CLR_BYTI_USER
        d=E cn=ONE pc=Y seq=CJP cc=TRUE next=LAST
JSP:    d=PCW fm=AC flg=CLR_BYTI_USER pc=E seq=CJP cc=TRUE next=LAST
JSA:    d=E
        d=SWAP b=T0 dest=RAMF
        d=PC1 fn=OR src=DA a=T0 fm=AC flg=CLR_USER_UP
        src=ZA a=BR mem_we cnt=MEM pc=ENI seq=CJP cc=TRUE next=LAST
JRA:    src=ZA a=BR ma=YL
        d=MEM cnt=MEM fm=AC pc=E seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 270 ADD/SUB
ADD:    seq=CJS cc=TRUE next=GETOP
        fn=ADD src=AB a=MB b=BR flg=ADD seq=CJP cc=TRUE next=PUTRES
SUB:    seq=CJS cc=TRUE next=GETOP
        fn=SUBR cn=ONE src=AB a=MB b=BR flg=ADD seq=CJP cc=TRUE next=PUTRES

; ------------------------------------------------------------ 300 compare, jump, skip
CAI:    d=E b=MB dest=RAMF seq=CJP cc=TRUE next=CAX
CAM:    d=MEM cnt=MEM b=MB dest=RAMF
CAX:    fn=SUBR cn=ONE src=AB a=MB b=BR seq=CJP cc=CSKIP cc_inv next=LAST
        pc=INC seq=CJP cc=TRUE next=LAST
JUMP:   src=ZA a=BR seq=CJP cc=SKIP cc_inv next=LAST
        pc=E seq=CJP cc=TRUE next=LAST
SKIP:   d=MEM cnt=MEM fm=ACNZ seq=CJP cc=SKIP cc_inv next=LAST
        pc=INC seq=CJP cc=TRUE next=LAST
AOJ:    d=IMMR imm=1 src=DA a=BR fm=AC flg=AOS seq=CJP cc=SKIP cc_inv next=LAST
        pc=E seq=CJP cc=TRUE next=LAST
SOJ:    d=ONES src=DA a=BR fm=AC flg=AOS seq=CJP cc=SKIP cc_inv next=LAST
        pc=E seq=CJP cc=TRUE next=LAST
AOS:    d=MEM cn=ONE mem_we cnt=MEM2 rmw=ONE fm=ACNZ flg=AOS seq=CJP cc=SKIP cc_inv next=LAST
        pc=INC seq=CJP cc=TRUE next=LAST
SOS:    d=IMMR imm=1 b=T0 dest=RAMF
        d=MEM fn=SUBS src=DA a=T0 cn=ONE mem_we cnt=MEM2 rmw=ONE fm=ACNZ flg=AOS seq=CJP cc=SKIP cc_inv next=LAST
        pc=INC seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 400 boolean
; Operand in MB (GETOP), AC in BR; the result word falls into PUTRES.
SETZ:   d=ZERO seq=CJP cc=TRUE next=PUTRES
SETA:   src=ZA a=BR seq=CJP cc=TRUE next=PUTRES
SETCA:  fn=XNOR src=ZA a=BR seq=CJP cc=TRUE next=PUTRES
SETO:   d=ONES seq=CJP cc=TRUE next=PUTRES
SETM:   seq=CJS cc=TRUE next=GETOP
        src=ZA a=MB seq=CJP cc=TRUE next=PUTRES
AND:    seq=CJS cc=TRUE next=GETOP
        fn=AND src=AB a=MB b=BR seq=CJP cc=TRUE next=PUTRES
ANDCA:  seq=CJS cc=TRUE next=GETOP
        fn=NOTRS src=AB a=BR b=MB seq=CJP cc=TRUE next=PUTRES
ANDCM:  seq=CJS cc=TRUE next=GETOP
        fn=NOTRS src=AB a=MB b=BR seq=CJP cc=TRUE next=PUTRES
XOR:    seq=CJS cc=TRUE next=GETOP
        fn=XOR src=AB a=MB b=BR seq=CJP cc=TRUE next=PUTRES
IOR:    seq=CJS cc=TRUE next=GETOP
        fn=OR src=AB a=MB b=BR seq=CJP cc=TRUE next=PUTRES
ANDCB:  seq=CJS cc=TRUE next=GETOP
        fn=OR src=AB a=MB b=BR dest=RAMF
        fn=XNOR src=ZB b=BR seq=CJP cc=TRUE next=PUTRES
EQV:    seq=CJS cc=TRUE next=GETOP
        fn=XNOR src=AB a=MB b=BR seq=CJP cc=TRUE next=PUTRES
ORCA:   seq=CJS cc=TRUE next=GETOP
        fn=NOTRS src=AB a=MB b=BR dest=RAMF
        fn=XNOR src=ZB b=BR seq=CJP cc=TRUE next=PUTRES
SETCM:  seq=CJS cc=TRUE next=GETOP
        fn=XNOR src=ZA a=MB seq=CJP cc=TRUE next=PUTRES
ORCM:   seq=CJS cc=TRUE next=GETOP
        fn=NOTRS src=AB a=BR b=MB dest=RAMF
        fn=XNOR src=ZB b=MB seq=CJP cc=TRUE next=PUTRES
ORCB:   seq=CJS cc=TRUE next=GETOP
        fn=AND src=AB a=MB b=BR dest=RAMF
        fn=XNOR src=ZB b=BR seq=CJP cc=TRUE next=PUTRES

; ------------------------------------------------------------ 500 halfword
; IR9 = destination right, IR6 = swap the source, IR8/IR7 = extension
; (none, Z, O, E), IR5/IR4 = mode. MB = source, T0 = old destination.
HW:     seq=CJP cc=IR5 next=HWM
        seq=CJP cc=IR4 next=HWI
        d=MEM cnt=MEM b=MB dest=RAMF seq=CJP cc=TRUE next=HWD0
HWI:    d=E b=MB dest=RAMF
HWD0:   src=ZA a=BR b=T0 dest=RAMF seq=CJP cc=TRUE next=HWSW
HWM:    seq=CJP cc=IR4 next=HWS
        src=ZA a=BR b=MB dest=RAMF seq=CJP cc=IR7 next=HWSW
        seq=CJP cc=IR8 next=HWSW
        d=MEM cnt=MEM rmw=ONE b=T0 dest=RAMF seq=CJP cc=TRUE next=HWSW
HWS:    d=MEM cnt=MEM rmw=ONE b=MB dest=RAMF
        src=ZA a=MB b=T0 dest=RAMF
HWSW:   seq=CJP cc=IR6 cc_inv next=HWOP
        src=ZA a=MB
        d=SWAP b=MB dest=RAMF
HWOP:   seq=CJP cc=IR9 next=HWR
        d=IMML imm=0o777777 fn=AND src=DA a=MB b=MB dest=RAMF seq=CJP cc=IR8 next=HWLOE
        seq=CJP cc=IR7 next=HWPUT
        d=IMMR imm=0o777777 fn=AND src=DA a=T0 b=T0 dest=RAMF
        fn=OR src=AB a=T0 b=MB dest=RAMF seq=CJP cc=TRUE next=HWPUT
HWLOE:  seq=CJP cc=IR7 cc_inv next=HWLO
        src=ZA a=MB seq=CJP cc=Y_NEG cc_inv next=HWPUT
HWLO:   d=IMMR imm=0o777777 fn=OR src=DA a=MB b=MB dest=RAMF seq=CJP cc=TRUE next=HWPUT
HWR:    d=IMMR imm=0o777777 fn=AND src=DA a=MB b=MB dest=RAMF seq=CJP cc=IR8 next=HWROE
        seq=CJP cc=IR7 next=HWPUT
        d=IMML imm=0o777777 fn=AND src=DA a=T0 b=T0 dest=RAMF
        fn=OR src=AB a=T0 b=MB dest=RAMF seq=CJP cc=TRUE next=HWPUT
HWROE:  seq=CJP cc=IR7 cc_inv next=HWRO
        src=ZA a=MB seq=CJP cc=Y_B18 cc_inv next=HWPUT
HWRO:   d=IMML imm=0o777777 fn=OR src=DA a=MB b=MB dest=RAMF
HWPUT:  seq=CJP cc=IR5 next=HWPM
        src=ZA a=MB fm=AC seq=CJP cc=TRUE next=LAST
HWPM:   seq=CJP cc=IR4 next=HWPS
        src=ZA a=MB mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
HWPS:   src=ZA a=MB mem_we cnt=MEM fm=ACNZ seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 600 test
; IR7 = memory mask, IR4 = swap the mask, IR9/IR8 = modification
; (none, Z, C, O); skip condition from opcode bits 2-1 (tskip).
TEST:   seq=CJP cc=IR7 next=TSTM
        d=E b=MB dest=RAMF seq=CJP cc=TRUE next=TST1
TSTM:   d=MEM cnt=MEM b=MB dest=RAMF
TST1:   seq=CJP cc=IR4 cc_inv next=TST2
        src=ZA a=MB
        d=SWAP b=MB dest=RAMF
TST2:   fn=AND src=AB a=MB b=BR seq=CJP cc=TSKIP cc_inv next=TST3
        pc=INC
TST3:   seq=CJP cc=IR9 next=TSTCO
        seq=CJP cc=IR8 cc_inv next=LAST
        fn=NOTRS src=AB a=MB b=BR fm=AC seq=CJP cc=TRUE next=LAST
TSTCO:  seq=CJP cc=IR8 next=TSTO
        fn=XOR src=AB a=MB b=BR fm=AC seq=CJP cc=TRUE next=LAST
TSTO:   fn=OR src=AB a=MB b=BR fm=AC seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ 133-137 bytes
INCB:   seq=CJP cc=FPD next=LDBX
        d=MEM cnt=MEM rmw=ONE b=AR dest=RAMF misc=BPCAP
        src=ZA a=AR b=AR dest=RAMF cn=WRAP
        d=IMML imm=0o770000 fn=NOTRS src=DA a=AR b=AR dest=RAMF
        d=PNEW fn=OR src=DA a=AR b=AR dest=RAMF mem_we cnt=MEM seq=CJP cc=IR6 next=LDBP
        seq=CJP cc=TRUE next=LAST
LDBX:   seq=CJP cc=FPD cc_inv next=LDBR
        seq=CJP cc=BYF5 next=BYTE2
LDBR:   d=MEM cnt=MEM b=AR dest=RAMF
LDBP:   src=ZA a=AR misc=BPCAP flg=SET_BYTI
        misc=SET_BYF5 pc=INH seq=CJP cc=TRUE next=LASTB
BYTE2:  seq=CJP cc=IR6 cc_inv next=DPB2
        seq=CJP cc=IR5 next=DPB2
        d=MEM cnt=MEM b=T0 dest=RAMF sc=P
        seq=CJP cc=SC_ZERO next=LDB4
LDB3:   src=ZB b=T0 dest=RAMD rfill=ZERO sc=DEC seq=CJP cc=SC_ONE cc_inv next=LDB3
LDB4:   d=MASK fn=AND src=DA a=T0 fm=AC flg=CLR_BYTI misc=CLR_BYF5 seq=CJP cc=TRUE next=LAST
DPB2:   d=MASK fn=AND src=DA a=BR b=T1 dest=RAMF sc=P
        d=MASK dest=QREG
        seq=CJP cc=SC_ZERO next=DPB4
DPB3:   src=ZB b=T1 dest=RAMQU rfill=ZERO qfill=ZERO sc=DEC seq=CJP cc=SC_ONE cc_inv next=DPB3
DPB4:   d=ONES fn=XOR src=DQ b=T2 dest=RAMF
        d=MEM cnt=MEM rmw=ONE fn=AND src=DA a=T2 b=T2 dest=RAMF
        fn=OR src=AB a=T1 b=T2 mem_we cnt=MEM flg=CLR_BYTI misc=CLR_BYF5 seq=CJP cc=TRUE next=LAST

;  Halted: the console READ IN key starts the read-in sequence.
IDLH:   seq=CJP cc=RDIN next=RDIN
        seq=CJP cc=TRUE next=IDLE

; ------------------------------------------------------------ READ IN
; The console READ IN key, as SIMH's ptr_boot loads a paper tape: IR holds
; an I/O instruction for the read-in device (the reader, 104). CONO 60
; starts the reader in binary mode. The first word is a pointer -n,,a-1;
; while its count is not zero the pointer is counted as BLKI counts it and
; the next word stored at its right half (fast memory below 20). The last
; word is stored again at the final address and its right half is the start
; address. Each poll of the reader's DONE flag counts one time unit.
RDIN:   d=IMMR imm=0o60 io=CONO
RDW0:   cnt=TICK d=DEV io=CONI b=T0 dest=RAMF
        d=IMMR imm=0o10 fn=AND src=DA a=T0 seq=CJP cc=Y_ZERO next=RDW0
        d=DEV io=DATAI b=AR dest=RAMF
        src=ZA a=AR b=MB dest=RAMF
RDLP:   src=ZA a=AR seq=CJP cc=Y_LZERO next=RDE
        d=IMMB imm=1 src=DA a=AR b=AR dest=RAMF ma=Y
RDW1:   cnt=TICK d=DEV io=CONI b=T0 dest=RAMF
        d=IMMR imm=0o10 fn=AND src=DA a=T0 seq=CJP cc=Y_ZERO next=RDW1
        d=DEV io=DATAI b=MB dest=RAMF mem_we
        seq=CJP cc=TRUE next=RDLP
RDE:    src=ZA a=AR ma=Y
        src=ZA a=MB mem_we
        src=ZA a=MB pc=YNOINH misc=RDEND seq=CJP cc=TRUE next=IDLE

; ------------------------------------------------------------ 700 I/O
IOT:    seq=CJP cc=IO_TRAP next=MUUO
        seq=CJP cc=IR2 next=IOC
        seq=CJP cc=IR0 next=IODT
        ; BLKI/BLKO: bump the pointer at E, then transfer at its right half
        d=MEM cnt=MEM b=T0 dest=RAMF
        d=IMMB imm=1 src=DA a=T0 b=T0 dest=RAMF mem_we cnt=MEM ma=Y seq=CJP cc=CY0 cc_inv next=BLK1
        pi=SET_OV seq=CJP cc=TRUE next=BLK2
BLK1:   seq=CJP cc=PI_CYCLE next=BLK2
        pc=INC
BLK2:   seq=CJP cc=IR1 next=IODO
IODI:   d=DEV io=DATAI mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
IODT:   seq=CJP cc=IR1 cc_inv next=IODI
IODO:   d=MEM cnt=MEM io=DATAO seq=CJP cc=TRUE next=LAST
IOC:    seq=CJP cc=IR1 next=IOCS
        seq=CJP cc=IR0 next=IOCI
        d=E io=CONO seq=CJP cc=TRUE next=LAST
IOCI:   d=DEV io=CONI mem_we cnt=MEM seq=CJP cc=TRUE next=LAST
IOCS:   d=DEV io=CONI b=T0 dest=RAMF
        seq=CJP cc=IR0 next=IOCSO
        d=E fn=AND src=DA a=T0 seq=CJP cc=Y_ZERO cc_inv next=LAST
        pc=INC seq=CJP cc=TRUE next=LAST
IOCSO:  d=E fn=AND src=DA a=T0 seq=CJP cc=Y_ZERO next=LAST
        pc=INC seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ floating point
; Single-precision KA10 floating point (SIMH kx10_cpu.c, KA build).
;
; FAD/FSB/UFA/FSC/FMP carry SIMH's 64-bit working fraction AR as a pair:
; H (slice register T0) = AR >> 34, sign-extended to 36 bits, and L (the Q
; register) = (AR & (2^34-1)) << 2. So SIMH bit 62 is H bit 28 (cc=FOVB
; compares it with bit 61), the rounding bit 33 is Q[35] and adding 1<<34 is
; H+1. SC holds the 9-bit exponent, F1 is SIMH flag1 (result sign), F2 is
; nrf (already rounded) and F3 is fxu_hold_set.
;
; Modes (IR bits 2-0): 0 AC, 1 long (AC, AC+1), 2 memory, 3 both, 4-7 the
; same with rounding, except 5, which takes E,,0 as the operand.

; FGET: MB <- operand: E,,0 for mode 5, else memory.
FGET:   seq=CJP cc=IR5 next=FGM
        seq=CJP cc=IR6 cc_inv next=FGM
        seq=CJP cc=IR4 cc_inv next=FGM
        d=E
        d=SWAP b=MB dest=RAMF seq=CRTN cc=TRUE
FGM:    d=MEM cnt=MEM rmw=IR5 b=MB dest=RAMF seq=CRTN cc=TRUE

; 130 UFA, 140 FAD: operand in MB, AC in BR. 150 FSB negates the operand.
FAD:    f1=CLR f2=CLR f3=CLR seq=CJS cc=TRUE next=FGET
        seq=CJP cc=TRUE next=FADD
FSB:    f1=CLR f2=CLR f3=CLR seq=CJS cc=TRUE next=FGET
        fn=SUBS src=ZA a=MB b=MB dest=RAMF cn=ONE
; T3/T1 = exponent/H of the operand, T4/T2 of AC. The operand with the
; larger exponent goes to T0, the other to T6, and T3 becomes the distance.
FADD:   src=ZA a=MB
        d=TEXP b=T3 dest=RAMF
        src=ZA a=MB
        d=FRAC b=T1 dest=RAMF
        src=ZA a=BR
        d=TEXP b=T4 dest=RAMF
        src=ZA a=BR
        d=FRAC b=T2 dest=RAMF
        fn=SUBR src=AB a=T4 b=T3 cn=ONE seq=CJP cc=Y_NEG next=FADB
        src=ZA a=T1 b=T0 dest=RAMF
        src=ZA a=T2 b=T6 dest=RAMF
        src=ZA a=T3 b=T8 dest=RAMF
        fn=SUBR src=AB a=T4 b=T3 cn=ONE dest=RAMF seq=CJP cc=TRUE next=FALGN
FADB:   src=ZA a=T2 b=T0 dest=RAMF
        src=ZA a=T1 b=T6 dest=RAMF
        src=ZA a=T4 b=T8 dest=RAMF
        fn=SUBR src=AB a=T3 b=T4 cn=ONE dest=RAMF
        src=ZA a=T4 b=T3 dest=RAMF
; Align: arithmetic right shift of T6:Q by T3; 65 or more gives zero.
FALGN:  d=ZERO dest=QREG
        d=IMMR imm=65 fn=SUBR src=DA a=T3 cn=ONE seq=CJP cc=Y_NEG next=FAL1
        d=ZERO b=T6 dest=RAMF seq=CJP cc=TRUE next=FSUM
FAL1:   src=ZA a=T3 sc=Y seq=CJP cc=Y_ZERO next=FSUM
FALP:   src=ZB b=T6 dest=RAMQD rfill=SIGN qfill=RX sc=DEC seq=CJP cc=SC_ONE cc_inv next=FALP
        d=IMMR imm=3 fn=NOTRS src=DQ dest=QREG
FSUM:   fn=ADD src=AB a=T6 b=T0 dest=RAMF f1=YNEG
        src=ZA a=T8 sc=Y

; FNORM: SIMH fnorm/fnormx on T0:Q with SC.
FNORM:  src=ZB b=T0 seq=CJP cc=FOVB cc_inv next=FN1
        src=ZB b=T0 dest=RAMQD rfill=SIGN qfill=RX sc=INC
FN1:    src=ZB b=T0 seq=CJP cc=Y_ZERO cc_inv next=FNNZ
        src=ZQ seq=CJP cc=Y_ZERO next=FZERO
FNNZ:   d=IMMR imm=0o377 fn=NOTRS src=DQ dest=QREG
        seq=CJP cc=SC_FXU cc_inv next=FN2
        f3=SET
FN2:    src=ZB b=T0 seq=CJP cc=Y_ZERO cc_inv next=FN3
        src=ZQ seq=CJP cc=Y_ZERO next=FNDONE
FN3:    seq=CJP cc=UFA next=FNDONE
; Normalize left. The word tests the unshifted Y, so the exit undoes one
; shift.
FNX:    src=ZB b=T0 dest=RAMQU rfill=QX qfill=ZERO sc=DEC seq=CJP cc=FNORM cc_inv next=FNX
        src=ZB b=T0 dest=RAMQD rfill=SIGN qfill=RX sc=INC
        src=ZB b=T0 seq=CJP cc=FHALF cc_inv next=FN4
        src=ZB b=T0 dest=RAMQD rfill=SIGN qfill=RX sc=INC
        d=IMMR imm=3 fn=NOTRS src=DQ dest=QREG
; Round once (modes 4-7) when bit 33 is set, except a negative exact half.
FN4:    seq=CJP cc=F2 next=FNDONE
        seq=CJP cc=IR6 cc_inv next=FNDONE
        src=ZQ seq=CJP cc=Y_NEG cc_inv next=FNDONE
        src=ZB b=T0 seq=CJP cc=Y_NEG cc_inv next=FRND
        src=ZQ seq=CJP cc=Y_ISSIGN next=FRNX
FRND:   src=ZA a=T0 b=T9 dest=RAMF
        d=IMMR imm=1 src=DA a=T0 b=T0 dest=RAMF
        d=ZERO dest=QREG f2=SET
        fn=XOR src=AB a=T9 b=T0 seq=CJP cc=Y_B9 cc_inv next=FNX
        src=ZB b=T0 dest=RAMQD rfill=SIGN qfill=RX sc=INC seq=CJP cc=TRUE next=FNX
FRNX:   d=ZERO dest=QREG f2=SET seq=CJP cc=TRUE next=FNX
; Exponent overflow/underflow, then pack sign, exponent and fraction.
FNDONE: seq=CJP cc=SC_B8 cc_inv next=FN5
        seq=CJP cc=PI_CYCLE next=FN5
        seq=CJP cc=F3 cc_inv next=FNXU
        flg=FOV seq=CJP cc=TRUE next=FN5
FNXU:   flg=FXU d=ZERO dest=QREG
FN5:    d=FMSK fn=AND src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=Y_ZERO next=FSTORE
        seq=CJP cc=F1 cc_inv next=FN6
        d=SCEXPN fn=OR src=DA a=T0 b=T0 dest=RAMF
        d=SIGN fn=OR src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=TRUE next=FSTORE
FN6:    d=SCEXP fn=OR src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=TRUE next=FSTORE
FZERO:  sc=IMM imm=0
FSTORE: seq=CJP cc=UFA next=FSUFA
        seq=CJP cc=FSC next=FSFSC
        seq=CJP cc=IR4 cc_inv next=FST2
        seq=CJP cc=IR5 next=FST2
        seq=CJP cc=IR6 next=FST2
; Long mode: AC+1 <- (MQ >> 7) with exponent SC-27 (SIMH keeps it positive).
        seq=LDCT next=8
FLSH:   src=ZB b=T12 dest=RAMQD rfill=ZERO qfill=ZERO seq=RPCT next=FLSH
        d=SC b=T5 dest=RAMF
        d=IMMR imm=27 fn=SUBR src=DA a=T5 cn=ONE sc=Y
        seq=CJP cc=SC_B8 cc_inv next=FL2
        d=ZERO dest=QREG
FL2:    src=ZQ seq=CJP cc=Y_ZERO next=FL3
        d=SCEXP fn=OR src=DQ dest=QREG
FL3:    src=ZQ fm=AC1
FST2:   src=ZA a=T0 seq=CJP cc=TRUE next=PUTRES
FSUFA:  src=ZA a=T0 fm=AC1 seq=CJP cc=TRUE next=LAST
FSFSC:  src=ZA a=T0 fm=AC seq=CJP cc=TRUE next=LAST

; 132 FSC: exponent += E (bit 18 and bits 28-35), then normalize.
FSC:    f1=CLR f2=CLR f3=CLR d=E b=T1 dest=RAMF seq=CJP cc=Y_B18 cc_inv next=FSC1
        d=IMMR imm=0o377 fn=AND src=DA a=T1 b=T1 dest=RAMF
        d=IMMR imm=0o400 fn=OR src=DA a=T1 b=T1 dest=RAMF seq=CJP cc=TRUE next=FSC2
FSC1:   d=IMMR imm=0o377 fn=AND src=DA a=T1 b=T1 dest=RAMF
FSC2:   src=ZA a=BR
        d=TEXP src=DA a=T1 sc=Y
        src=ZA a=BR f1=YNEG
        d=FRAC b=T0 dest=RAMF
        d=ZERO dest=QREG seq=CJP cc=TRUE next=FNORM

; 131 DFN: AC <- -AC with a borrow only when the fraction of -(E) is zero;
; (E) <- exponent of (E), fraction of -(E).
DFN:    d=MEM cnt=MEM b=MB dest=RAMF
        fn=SUBS src=ZA a=MB b=T1 dest=RAMF cn=ONE
        d=FMSK fn=AND src=DA a=T1 seq=CJP cc=Y_ZERO next=DFNZ
        fn=XNOR src=ZA a=BR fm=AC seq=CJP cc=TRUE next=DFN2
DFNZ:   fn=SUBS src=ZA a=BR cn=ONE fm=AC
DFN2:   d=FMSK fn=NOTRS src=DA a=MB b=T2 dest=RAMF
        d=FMSK fn=AND src=DA a=T1 b=T1 dest=RAMF
        fn=OR src=AB a=T1 b=T2 mem_we cnt=MEM seq=CJP cc=TRUE next=LAST

; 160 FMP: 27 x 27 magnitude multiply; H:L = product << 7 as SIMH has it.
; T3 = exponent sum - 128. A negative operand with a zero fraction is
; taken as 1/2 with the exponent one higher.
FMP:    f1=CLR f2=CLR f3=CLR seq=CJS cc=TRUE next=FGET
        src=ZA a=MB
        d=TEXP b=T3 dest=RAMF
        src=ZA a=BR
        d=TEXP src=DA a=T3 b=T3 dest=RAMF
        d=IMMR imm=0o600 src=DA a=T3 b=T3 dest=RAMF
        src=ZA a=MB seq=CJP cc=Y_NEG cc_inv next=FMP1
        d=FMSK fn=AND src=DA a=MB seq=CJP cc=Y_ZERO next=FMPZ1
        fn=SUBS src=ZA a=MB b=T1 dest=RAMF cn=ONE f1=TGL
        d=FMSK fn=AND src=DA a=T1 b=T1 dest=RAMF seq=CJP cc=TRUE next=FMP2
FMPZ1:  d=IMML imm=0o400 b=T1 dest=RAMF f1=TGL
        d=IMMR imm=1 src=DA a=T3 b=T3 dest=RAMF seq=CJP cc=TRUE next=FMP2
FMP1:   d=FMSK fn=AND src=DA a=MB b=T1 dest=RAMF
FMP2:   src=ZA a=BR seq=CJP cc=Y_NEG cc_inv next=FMP3
        d=FMSK fn=AND src=DA a=BR seq=CJP cc=Y_ZERO next=FMPZ2
        fn=SUBS src=ZA a=BR b=T2 dest=RAMF cn=ONE f1=TGL
        d=FMSK fn=AND src=DA a=T2 b=T2 dest=RAMF seq=CJP cc=TRUE next=FMP4
FMPZ2:  d=IMML imm=0o400 b=T2 dest=RAMF f1=TGL
        d=IMMR imm=1 src=DA a=T3 b=T3 dest=RAMF seq=CJP cc=TRUE next=FMP4
FMP3:   d=FMSK fn=AND src=DA a=BR b=T2 dest=RAMF
FMP4:   src=ZA a=T1 dest=QREG
        d=ZERO b=T0 dest=RAMF seq=LDCT next=26
FMLP:   alux=MULQ src=AB a=T2 b=T0 dest=RAMQD rfill=CY qfill=RX seq=RPCT next=FMLP
        seq=CJP cc=F1 cc_inv next=FMP5
        fn=SUBS src=ZQ cn=ONE dest=QREG
        fn=SUBS src=ZA a=T0 b=T0 dest=RAMF cn=CYQ
FMP5:   src=ZA a=T3 sc=Y seq=CJP cc=TRUE next=FNORM

; 170 FDV: q = (|AC| << 28) / |operand| in 29 non-restoring steps.
FDV:    f1=CLR f2=CLR f3=CLR seq=CJS cc=TRUE next=FGET
        src=ZA a=BR
        d=TEXP b=T3 dest=RAMF
        src=ZA a=MB
        d=TEXP b=T4 dest=RAMF
        src=ZA a=BR
        d=FMSK fn=AND src=DA a=BR seq=CJP cc=Y_ZERO cc_inv next=FDV1
        src=ZA a=BR seq=CJP cc=Y_ISSIGN cc_inv next=LAST
        d=IMML imm=0o400 b=T2 dest=RAMF
        d=ONES src=DA a=T3 b=T3 dest=RAMF seq=CJP cc=TRUE next=FDV2
FDV1:   src=ZA a=BR seq=CJP cc=Y_NEG cc_inv next=FDV1P
        fn=SUBS src=ZA a=BR b=T2 dest=RAMF cn=ONE f1=SET
        d=FMSK fn=AND src=DA a=T2 b=T2 dest=RAMF seq=CJP cc=TRUE next=FDV2
FDV1P:  d=FMSK fn=AND src=DA a=BR b=T2 dest=RAMF
FDV2:   src=ZA a=MB seq=CJP cc=Y_NEG cc_inv next=FDV3P
        d=FMSK fn=AND src=DA a=MB seq=CJP cc=Y_ZERO next=FDVAZ
        fn=SUBS src=ZA a=MB b=T1 dest=RAMF cn=ONE f1=TGL
        d=FMSK fn=AND src=DA a=T1 b=T1 dest=RAMF seq=CJP cc=TRUE next=FDV4
FDVAZ:  d=IMML imm=0o400 b=T1 dest=RAMF f1=TGL
        d=ONES src=DA a=T3 b=T3 dest=RAMF seq=CJP cc=TRUE next=FDV4
FDV3P:  d=FMSK fn=AND src=DA a=MB b=T1 dest=RAMF
FDV4:   fn=SUBR src=AB a=T4 b=T3 cn=ONE dest=RAMF
        d=IMMR imm=0o201 src=DA a=T3 sc=Y
        fn=SUBR src=AB a=T1 b=T2 cn=ONE
        d=YP fn=SUBS src=DA a=T1 cn=ONE seq=CJP cc=Y_NEG cc_inv next=FDVCK
        d=IMMR imm=1 dest=QREG seq=LDCT next=27
FDVLP:  alux=DIVQ src=AB a=T1 b=T2 dest=RAMQU rfill=QX qfill=NOTY0 seq=RPCT next=FDVLP
        alux=DIVQ src=AB a=T1 b=T2 dest=RAMF f2=YNEG
        src=ZB b=T12 dest=RAMQU qfill=NF2
        d=IMML imm=0o004000 fn=NOTRS src=DQ dest=QREG
        src=ZQ b=T0 dest=RAMF seq=CJP cc=Y_ZERO next=FDVQ0
        src=ZB b=T0 seq=CJP cc=Y_B7 cc_inv next=FDV5
        src=ZB b=T0 dest=RAMD rfill=ZERO seq=CJP cc=TRUE next=FDV6
FDV5:   sc=DEC
FDV6:   seq=CJP cc=SC_FXU6 cc_inv next=FDV7
        f3=SET
FDV7:   seq=CJP cc=IR6 cc_inv next=FDV8
        d=IMMR imm=1 src=DA a=T0 b=T0 dest=RAMF
FDV8:   src=ZB b=T0 dest=RAMD rfill=ZERO
FDVN:   src=ZB b=T0 seq=CJP cc=Y_B9 next=FDVF
        src=ZB b=T0 dest=RAMU rfill=ZERO sc=DEC seq=CJP cc=TRUE next=FDVN
FDVQ0:  seq=CJP cc=F1 next=FDVQ1
        sc=IMM imm=0 seq=CJP cc=TRUE next=FDVF
FDVQ1:  d=IMML imm=0o400400 b=T0 dest=RAMF sc=INC f1=CLR
FDVF:   seq=CJP cc=SC_B8 cc_inv next=FDV9
        seq=CJP cc=PI_CYCLE next=FDV9
        seq=CJP cc=F3 cc_inv next=FDVXU
        flg=FOV seq=CJP cc=TRUE next=FDV9
FDVXU:  flg=FXU
FDV9:   seq=CJP cc=F1 cc_inv next=FDV10
        fn=SUBS src=ZA a=T0 b=T0 dest=RAMF cn=ONE
        d=FMSK fn=AND src=DA a=T0 b=T0 dest=RAMF
        d=SIGN fn=OR src=DA a=T0 b=T0 dest=RAMF
FDV10:  src=ZA a=T0 seq=CJP cc=Y_NEG cc_inv next=FDV11
        d=SCEXPN fn=OR src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=TRUE next=FST2
FDV11:  d=SCEXP fn=OR src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=TRUE next=FST2
FDVCK:  flg=FDCKG seq=CJP cc=TRUE next=LAST

; 171 FDVL: (AC,AC+1) / (E). With N = |B|*2^27 + M, halved unless B < A,
; T0 <- N / A (27 bits, normalized after) and T2 <- N mod A, the low word's
; fraction.
; T7 = FE, the low word's exponent.
FDVL:   f1=CLR f2=CLR f3=CLR d=MEM cnt=MEM b=MB dest=RAMF
        d=FMAC1 dest=QREG
        src=ZA a=BR
        d=TEXP b=T3 dest=RAMF
        src=ZA a=MB
        d=TEXP b=T4 dest=RAMF
        d=IMMR imm=26 fn=SUBR src=DA a=T3 b=T7 dest=RAMF cn=ONE
        src=ZA a=BR seq=CJP cc=Y_NEG cc_inv next=FDL1P
        fn=SUBS src=ZQ cn=ONE dest=QREG f1=SET
        d=FMSK fn=AND src=DQ dest=QREG seq=CJP cc=Y_ZERO next=FDLZ
        fn=XNOR src=ZA a=BR b=T2 dest=RAMF seq=CJP cc=TRUE next=FDL1
FDLZ:   fn=SUBS src=ZA a=BR b=T2 dest=RAMF cn=ONE seq=CJP cc=TRUE next=FDL1
FDL1P:  d=FMSK fn=AND src=DQ dest=QREG
        d=FMSK fn=AND src=DA a=BR b=T2 dest=RAMF seq=CJP cc=TRUE next=FDL2
FDL1:   d=FMSK fn=AND src=DA a=T2 b=T2 dest=RAMF
FDL2:   src=ZA a=MB seq=CJP cc=Y_NEG cc_inv next=FDL3P
        fn=SUBS src=ZA a=MB b=T1 dest=RAMF cn=ONE f1=TGL
        d=FMSK fn=AND src=DA a=T1 b=T1 dest=RAMF seq=CJP cc=TRUE next=FDL4
FDL3P:  d=FMSK fn=AND src=DA a=MB b=T1 dest=RAMF
FDL4:   fn=SUBR src=AB a=T1 b=T2 cn=ONE
        d=YP fn=SUBS src=DA a=T1 cn=ONE seq=CJP cc=Y_NEG cc_inv next=FDVCK
        fn=SUBR src=AB a=T4 b=T3 cn=ONE dest=RAMF
        d=IMMR imm=0o201 src=DA a=T3 b=T3 dest=RAMF seq=LDCT next=8
FDLS:   src=ZB b=T12 dest=RAMQU rfill=ZERO qfill=ZERO seq=RPCT next=FDLS
        fn=SUBR src=AB a=T1 b=T2 cn=ONE seq=CJP cc=Y_NEG cc_inv next=FDL5
        src=ZB b=T2 dest=RAMQU rfill=QX qfill=ZERO
        d=ONES src=DA a=T3 b=T3 dest=RAMF
        d=ONES src=DA a=T7 b=T7 dest=RAMF seq=CJP cc=TRUE next=FDL6
FDL5:   d=IMMR imm=0o1000 fn=NOTRS src=DQ dest=QREG
FDL6:   d=IMMR imm=1 fn=OR src=DQ dest=QREG seq=LDCT next=25
FDLLP:  alux=DIVQ src=AB a=T1 b=T2 dest=RAMQU rfill=QX qfill=NOTY0 seq=RPCT next=FDLLP
        alux=DIVQ src=AB a=T1 b=T2 dest=RAMF f2=YNEG
        src=ZB b=T12 dest=RAMQU qfill=NF2
        seq=CJP cc=F2 cc_inv next=FDL7
        fn=ADD src=AB a=T1 b=T2 dest=RAMF
FDL7:   d=IMML imm=0o001000 fn=NOTRS src=DQ b=T0 dest=RAMF
        src=ZA a=T3 sc=Y
        src=ZB b=T0 seq=CJP cc=Y_ZERO next=FDLQ0
FDLN:   src=ZB b=T0 seq=CJP cc=Y_B9 next=FDLN2
        src=ZB b=T0 dest=RAMU rfill=ZERO sc=DEC seq=CJP cc=TRUE next=FDLN
FDLQ0:  sc=IMM imm=0 d=ZERO b=T7 dest=RAMF seq=CJP cc=TRUE next=FDL9
FDLN2:  seq=CJP cc=SC_FXU cc_inv next=FDL8
        f3=SET
FDL8:   seq=CJP cc=F1 cc_inv next=FDL9
        fn=SUBS src=ZA a=T0 b=T0 dest=RAMF cn=ONE
        d=FMSK fn=AND src=DA a=T0 b=T0 dest=RAMF
        d=SIGN fn=OR src=DA a=T0 b=T0 dest=RAMF
FDL9:   seq=CJP cc=SC_B8 cc_inv next=FDL10
        seq=CJP cc=PI_CYCLE next=FDL10
        seq=CJP cc=F3 cc_inv next=FDLXU
        flg=FOV seq=CJP cc=TRUE next=FDL10
FDLXU:  flg=FXU
FDL10:  src=ZA a=T0 seq=CJP cc=Y_NEG cc_inv next=FDL11
        d=SCEXPN fn=OR src=DA a=T0 b=T0 dest=RAMF seq=CJP cc=TRUE next=FDL12
FDL11:  d=SCEXP fn=OR src=DA a=T0 b=T0 dest=RAMF
FDL12:  src=ZA a=T2 seq=CJP cc=Y_ZERO next=FDL15
        src=ZA a=BR seq=CJP cc=Y_NEG cc_inv next=FDL13
        fn=SUBS src=ZA a=T2 b=T2 dest=RAMF cn=ONE
        d=FMSK fn=AND src=DA a=T2 b=T2 dest=RAMF
        d=SIGN fn=OR src=DA a=T2 b=T2 dest=RAMF
FDL13:  src=ZA a=T7 sc=Y seq=CJP cc=Y_NEG cc_inv next=FDL14
        d=ZERO b=T2 dest=RAMF seq=CJP cc=TRUE next=FDL15
FDL14:  src=ZA a=BR seq=CJP cc=Y_NEG cc_inv next=FDL16
        d=SCEXPN fn=OR src=DA a=T2 b=T2 dest=RAMF seq=CJP cc=TRUE next=FDL15
FDL16:  d=SCEXP fn=OR src=DA a=T2 b=T2 dest=RAMF
FDL15:  src=ZA a=T2 fm=AC1
        src=ZA a=T0 fm=AC seq=CJP cc=TRUE next=LAST

; ------------------------------------------------------------ opcode map
@map 0o000 MUUO
@map 0o001-0o037 LUUO
@map 0o040-0o077 MUUO
@map 0o100-0o127 UNASG
@map 0o130 FAD
@map 0o131 DFN
@map 0o132 FSC
@map 0o133-0o134 INCB
@map 0o135 LDBX
@map 0o136 INCB
@map 0o137 LDBX
@map 0o140-0o147 FAD
@map 0o150-0o157 FSB
@map 0o160-0o167 FMP
@map 0o170 FDV
@map 0o171 FDVL
@map 0o172-0o177 FDV
@map 0o200 MOVE
@map 0o201 MOVEI
@map 0o202 MOVEM
@map 0o203 MOVES
@map 0o204 MOVS
@map 0o205 MOVSI
@map 0o206 MOVSM
@map 0o207 MOVSS
@map 0o210 MOVN
@map 0o211 MOVNI
@map 0o212 MOVNM
@map 0o213 MOVNS
@map 0o214 MOVM
@map 0o215 MOVMI
@map 0o216 MOVMM
@map 0o217 MOVMS
@map 0o220-0o227 MUL
@map 0o230-0o237 DIV
@map 0o240 ASH
@map 0o241 ROT
@map 0o242 LSH
@map 0o243 JFFO
@map 0o244 ASHC
@map 0o245 ROTC
@map 0o246 LSHC
@map 0o247 UNASG
@map 0o250 EXCH
@map 0o251 BLT
@map 0o252 AOBJP
@map 0o253 AOBJN
@map 0o254 JRST
@map 0o255 JFCL
@map 0o256 XCT
@map 0o257 NOOP
@map 0o260 PUSHJ
@map 0o261 PUSH
@map 0o262 POP
@map 0o263 POPJ
@map 0o264 JSR
@map 0o265 JSP
@map 0o266 JSA
@map 0o267 JRA
@map 0o270-0o273 ADD
@map 0o274-0o277 SUB
@map 0o300-0o307 CAI
@map 0o310-0o317 CAM
@map 0o320-0o327 JUMP
@map 0o330-0o337 SKIP
@map 0o340-0o347 AOJ
@map 0o350-0o357 AOS
@map 0o360-0o367 SOJ
@map 0o370-0o377 SOS
@map 0o400-0o403 SETZ
@map 0o404-0o407 AND
@map 0o410-0o413 ANDCA
@map 0o414-0o416 SETM
@map 0o417 MOVE
@map 0o420-0o423 ANDCM
@map 0o424-0o427 SETA
@map 0o430-0o433 XOR
@map 0o434-0o437 IOR
@map 0o440-0o443 ANDCB
@map 0o444-0o447 EQV
@map 0o450-0o453 SETCA
@map 0o454-0o457 ORCA
@map 0o460-0o463 SETCM
@map 0o464-0o467 ORCM
@map 0o470-0o473 ORCB
@map 0o474-0o477 SETO
@map 0o500-0o577 HW
@map 0o600-0o677 TEST
@map 0o700-0o777 IOT
