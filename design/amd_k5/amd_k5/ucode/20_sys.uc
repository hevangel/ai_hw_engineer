; Segment loads, far transfers, task switches and system instructions

; ---- MOV and POP of segment registers, LxS
.entry 8c
        chk.SEG
        sj MEM movsm
        rdsr T0, SEL+SX
        mov.v RM, T0 %end
movsm:  rdsr T0, SEL+SX
        lea T1, M
        st.w SEG:[T1]{a}, T0 %end
.entry 8e
        chk.SEGW
        sj MEM movs8e
        movzx T7, RM.w
        goto movseg
movs8e: ld.w T7, M
movseg: call loadseg
        sj SXSS movsg1
        nop %end
movsg1: nop %end %flush                 ; the decoder uses SS.B
.entry 000xx110
pushs:  segx op
        rdsr T0, SEL+SX
        st.v SS:[ESP+NOSB]{s}, T0 %atom
        sub.s ESP, ESP, #OSB %atom %end
.entry 0f 1010x000
        goto pushs
.entry 000xx111
pops:   segx op
        ld.w T7, SS:[ESP]{s}
        call loadseg
        sj SXSS pops1
        add.s ESP, ESP, #OSB %end
pops1:  add.s ESP, ESP, #OSB %end %flush
.entry 0f 1010x001
        goto pops
.entry c4 mem
        segx ES
        goto lxs
.entry c5 mem
        segx DS
        goto lxs
.entry 0f b2 mem
        segx SS
        goto lxs
.entry 0f b4 mem
        segx FS
        goto lxs
.entry 0f b5 mem
        segx GS
lxs:    lea T0, M
        ld.v T5, SEG:[T0]{a}
        ld.w T7, SEG:[T0+OSB]{a}
        call loadseg
        sj SXSS lxs1
        mov.v REG, T5 %end
lxs1:   mov.v REG, T5 %end %flush
; Load segment register SX with selector T7
loadseg: sj PM lseg1
        wrsr RSEG+SX, T7
        sj !SXSS lseg0
        wrsr INHIB, #1                  ; also holds off debug traps
lseg0:  ret
lseg1:  sj SXSS lsegss
        and! -, T7, #0xfffc
        jnz lseg2
        wrsr NUL+SX, T7
        ret
lseg2:  ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        chk.DATA T9, T7
lseg3:  call acc
        wrsr SEL+SX, T7
        wrsr DLO+SX, T8
        wrsr DHI+SX, T9
        ret
lsegss: chk.NUL T7
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        rdsr T3, CPL
        shl T3, T3, #16
        or T3, T3, T7
        chk.SS T9, T3
        wrsr INHIB, #1                  ; also holds off debug traps
        goto lseg3

; ---- Far calls and jumps: T7 selector, T4 offset
.entry 9a
        mov T4, #IMM
        mov T7, #IMM2
        goto callf
.entry ff /3 mem
        lea T0, M
        ld.v T4, SEG:[T0]{a}
        ld.w T7, SEG:[T0+OSB]{a}
callf:  sj PM callp
        rdsr T3, LIMIT+CS
        chk.LIM T4, T3
        rdsr T1, SEL+CS
        mov.v T2, #NEIP
        sub.s T13, ESP, #OSB
        st.v SS:[T13]{s}, T1
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T2
        wrsr RSEG+CS, T7
        wrsr EIP, T4
        mov.s ESP, T13 %end %flush
callp:  chk.NUL T7
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        and! -, T9, #0x1000
        jz calls
        chk.CODEJ T9, T7
callp1: wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        chk.LIM T4, T3
        call acc
        rdsr T1, SEL+CS
        mov.v T2, #NEIP
        sub.s T13, ESP, #OSB
        st.v SS:[T13]{s}, T1
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T2
        mov.s ESP, T13
        rdsr T10, CPL
; CS from T7-T9 at CPL T10, EIP T4
setcs:  and T7, T7, #0xfffc
        or T7, T7, T10
        wrsr SEL+CS, T7
        wrsr DLO+CS, T8
        wrsr DHI+CS, T9
        wrsr CPL, T10
        wrsr EIP, T4
        nop %end %flush
; system descriptor: call gate, task gate or TSS
calls:  shr T10, T9, #8
        and T10, T10, #0x1f
        and T3, T10, #0x17
        sub! -, T3, #4
        jz callg
        mov T3, #1
        wrsr TMP0, T3
tssgo:  mov T3, #0
        wrsr TMP1, T3
        sub! -, T10, #5
        jz tssg
        chk.TSSD T9, T7
        chk.TSS.GP T9, T7
        goto tsw
tssg:   chk.TSSD T9, T7                 ; task gate
        shr T7, T8, #16
        mov T3, #0xfffc
        and! T3, T7, T3
        call tssdesc
        chk.TSS.GP T9, T7
        goto tsw
; Descriptor of TSS selector T7
tssdesc: chk.NUL T7
        and! -, T7, #4
        jz tssd1
        and T3, T7, #0xfffc
        fault GP, T3
tssd1:  ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        ret
; call gate T8/T9
gate:   chk.GATE T9, T7
        shr T7, T8, #16
        and T4, T8, #0xffff
        and T5, T9, #0x1f               ; parameter count
        and! -, T9, #0x800
        jnz gate1
        osz16
        goto gate2
gate1:  osz32
        and T3, T9, #0xffff0000
        or T4, T4, T3
gate2:  chk.NUL T7
        and T7, T7, #0xfffc
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        ret
callg:  call gate
        chk.CODEG T9, T7
        and! -, T9, #0x400
        jnz callp1
        shr T10, T9, #13
        and T10, T10, #3
        rdsr T3, CPL
        sub! -, T10, T3
        jz callp1
; more privilege: switch stacks and copy T5 parameters
        wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        chk.LIM T4, T3
        call acc
        call newss
        sync
        rdsr T3, SEL+SS
        sub T13, T12, #OSB
        st.v TMP:[T13]{t}, T3 %sys
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, ESP %sys
        mov T2, T5
        sj !OSZ callg16
        shl T2, T2, #1
callg16: shl T2, T2, #1                 ; bytes of parameters
        mov.s T1, ESP
        add.s T1, T1, T2
callg1: or! -, T2, T2
        jz callg2
        sub.s T1, T1, #OSB
        ld.v T3, SS:[T1]{s}
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T3 %sys
        sub T2, T2, #OSB
        goto callg1
callg2: rdsr T1, SEL+CS
        mov T2, #NEIP
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T1 %sys
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T2 %sys
        ld.d T3, DT:[T11+4] %sys %TS
        ld.d T0, DT:[T11] %sys %TS
        mov ESP, T13
        call setss
        goto setcs

.entry ea
        mov T4, #IMM
        mov T7, #IMM2
        goto jmpf
.entry ff /5 mem
        lea T0, M
        ld.v T4, SEG:[T0]{a}
        ld.w T7, SEG:[T0+OSB]{a}
jmpf:   sj PM jmpp
        rdsr T3, LIMIT+CS
        chk.LIM T4, T3
        wrsr RSEG+CS, T7
        wrsr EIP, T4
        nop %end %flush
jmpp:   chk.NUL T7
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        and! -, T9, #0x1000
        jz jmps
jmpp1:  chk.CODEJ T9, T7
        wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        chk.LIM T4, T3
        call acc
        rdsr T10, CPL
        goto setcs
jmps:   shr T10, T9, #8
        and T10, T10, #0x1f
        and T3, T10, #0x17
        sub! -, T3, #4
        jz jmpg
        mov T3, #0
        wrsr TMP0, T3
        goto tssgo
jmpg:   call gate
        goto jmpp1

; ---- Far return
.entry cb
        mov T5, #0
        goto retf
.entry ca
        mov T5, #IMM
retf:   mov.s T13, ESP
        ld.v T4, SS:[T13]{s}
        ld.v T7, SS:[T13+OSB]{s}
        and T7, T7, #0xffff
        sj PM retfp
        rdsr T3, LIMIT+CS
        chk.LIM T4, T3
        add.s T13, T13, #OSB
        add.s T13, T13, #OSB
        add.s T13, T13, T5
        wrsr RSEG+CS, T7
        wrsr EIP, T4
        mov.s ESP, T13 %end %flush
retfp:  call retcs
        rdsr T3, CPL
        add.s T13, T13, #OSB
        add.s T13, T13, #OSB
        add.s T13, T13, T5
        sub! -, T10, T3
        jnz retfo
        mov.s ESP, T13
        goto setcs
retfo:  call retss
        call setss
        wrsr CPLO, T10
        sync
        sj SSB retfo1
        add.w T12, T12, T5              ; parameters on the outer stack
        mov.w ESP, T12
        goto setcs
retfo1: add ESP, T12, T5
        goto setcs
; Return CS: checks T7 and loads T8, T9; T10 new CPL
retcs:  chk.NUL T7
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        chk.CODER T9, T7
        wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        chk.LIM T4, T3
        call acc
        and T10, T7, #3
        ret
; Outer stack at SS:T13 for CPL T10: T11 selector, T12 pointer, T0, T3
retss:  ld.v T12, SS:[T13]{s}
        ld.v T11, SS:[T13+OSB]{s}
        and T11, T11, #0xffff
        chk.NUL T11
        ld.d T0, DT:[T11] %sys
        ld.d T3, DT:[T11+4] %sys
        shl T13, T10, #16
        or T13, T13, T11
        chk.SS T3, T13
        and! -, T3, #0x100
        jnz retss1
        ldm.d T3, DT:[T11+4] %sys %flock
        or T3, T3, #0x100
        std.d T3 %sys %flock
retss1: ret

; ---- IRET
.entry cf
iret:   sj !VM iret1
        sj IOPL3 iret1
        sj !VME gp0
        sj OSZ gp0
        ld.w T4, SS:[ESP]{s}
        ld.w T7, SS:[ESP+2]{s}
        ld.w T0, SS:[ESP+4]{s}
        rdsr T3, LIMIT+CS
        chk.LIM T4, T3
        call vmefl
        wrfl^ -, T0
        add.s T13, ESP, #6
        goto iretr
iret1:  sj PM iretp
        mov.s T13, ESP                  ; real mode, V86 with IOPL 3
        ld.v T4, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T7, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T0, SS:[T13]{s}
        add.s T13, T13, #OSB
        rdsr T3, LIMIT+CS
        chk.LIM T4, T3
        call flmask
        sj !OSZ iretr1
        or T3, T3, #0x10000
iretr1: call wrefl
iretr:  wrsr NMIM, #0
        wrsr RSEG+CS, T7
        wrsr EIP, T4
        mov.s ESP, T13 %end %flush
iretp:  sj NT irett
        mov.s T13, ESP
        ld.v T4, SS:[T13]{s}
        add.s T13, T13, #OSB
        ld.v T7, SS:[T13]{s}
        and T7, T7, #0xffff
        add.s T13, T13, #OSB
        ld.v T6, SS:[T13]{s}
        add.s T13, T13, #OSB
        sj !OSZ iretp1
        sj !CPL0 iretp1
        and! -, T6, #0x20000
        jnz iretv
iretp1: call retcs
        rdsr T3, CPL
        sub! -, T10, T3
        jnz ireto
        call iretfl
        mov.s ESP, T13
        wrsr NMIM, #0
        goto setcs
ireto:  call retss
        call setss
        call iretfl
        wrsr CPLO, T10
        sync
        wrsr NMIM, #0
        sj SSB ireto1
        mov.w ESP, T12
        goto setcs
ireto1: mov ESP, T12
        goto setcs
iretfl: call flmask
        sj !OSZ iretf1
        or T3, T3, #0x10000
        sj !CPL0 iretf1
        or T3, T3, #0x180000
iretf1: mov T0, T6
        goto wrefl
; to a V86 task: EIP T4, CS T7, EFLAGS T6
iretv:  ld.d T12, SS:[T13]{s}
        ld.d T11, SS:[T13+4]{s}
        ld.d T8, SS:[T13+8]{s}
        ld.d T9, SS:[T13+12]{s}
        ld.d T10, SS:[T13+16]{s}
        ld.d T5, SS:[T13+20]{s}
        mov T3, #0xffff
        chk.LIM T4, T3
        mov T3, #3
        wrsr EFL, T6
        wrfl^ -, T6
        wrsr CPL, T3
        wrsr RSEG+SS, T11
        wrsr RSEG+ES, T8
        wrsr RSEG+DS, T9
        wrsr RSEG+FS, T10
        wrsr RSEG+GS, T5
        wrsr RSEG+CS, T7
        wrsr V86SEG, #0
        wrsr NMIM, #0
        wrsr EIP, T4
        mov ESP, T12 %end %flush
; nested task: back link of the current TSS
irett:  ld.w T7, TR:[0] %sys %TS
        mov T3, #2
        wrsr TMP0, T3
        mov T3, #0
        wrsr TMP1, T3
        chk.NUL.TS T7
        ld.d T8, DT:[T7] %sys %TS
        ld.d T9, DT:[T7+4] %sys %TS
        chk.TSSB T9, T7
        goto tsw

; ---- Task switch to TSS T7 (T8, T9). SR_TMP0: 0 JMP, 1 CALL or interrupt,
; 2 IRET. SR_TMP1 bit 16: push the error code in bits 15:0 on the new stack.
; T1 is the EIP to save.
tsw:    wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        mov T2, #0x67
        and! -, T9, #0x800
        jnz tsw1
        mov T2, #0x2b
tsw1:   and T0, T7, #0xfffc
        sub! -, T3, T2
        jnc tsw2
        fault TS, T0
tsw2:   rdsr T0, TMP0
        rdsr T3, IST                    ; events save the interrupted EIP, instructions the next one
        and! -, T3, #8
        jnz tsw3
        mov T1, #NEIP
tsw3:   ld.w T3, TMP:[0] %sys %TS       ; both ends of the new TSS are present
        probe.w TMP:[0] %sys %TS
        ld.w T3, TMP:[0x2a] %sys %TS
; leave the old task
        rdsr T2, EFL
        rdfl T2, T2
        sub! -, T0, #1
        jz tsw5
        rdsr T10, SEL+TR                ; JMP and IRET clear its busy bit
        ldm.d T11, DT:[T10+4] %sys %flock
        and T11, T11, #0xfffffdff
        std.d T11 %sys %flock
        sub! -, T0, #2
        jnz tsw5
        and T2, T2, #0xffffbfff         ; IRET clears NT
tsw5:   sj TSS32 tsw6
        st.w TR:[0xe], T1 %sys %TS
        st.w TR:[0x10], T2 %sys %TS
        st.w TR:[0x12], EAX %sys %TS
        st.w TR:[0x14], ECX %sys %TS
        st.w TR:[0x16], EDX %sys %TS
        st.w TR:[0x18], EBX %sys %TS
        st.w TR:[0x1a], ESP %sys %TS
        st.w TR:[0x1c], EBP %sys %TS
        st.w TR:[0x1e], ESI %sys %TS
        st.w TR:[0x20], EDI %sys %TS
        rdsr T3, SEL+ES
        st.w TR:[0x22], T3 %sys %TS
        rdsr T3, SEL+CS
        st.w TR:[0x24], T3 %sys %TS
        rdsr T3, SEL+SS
        st.w TR:[0x26], T3 %sys %TS
        rdsr T3, SEL+DS
        st.w TR:[0x28], T3 %sys %TS
        goto tsw7
tsw6:   st.d TR:[0x20], T1 %sys %TS
        st.d TR:[0x24], T2 %sys %TS
        st.d TR:[0x28], EAX %sys %TS
        st.d TR:[0x2c], ECX %sys %TS
        st.d TR:[0x30], EDX %sys %TS
        st.d TR:[0x34], EBX %sys %TS
        st.d TR:[0x38], ESP %sys %TS
        st.d TR:[0x3c], EBP %sys %TS
        st.d TR:[0x40], ESI %sys %TS
        st.d TR:[0x44], EDI %sys %TS
        rdsr T3, SEL+ES
        st.w TR:[0x48], T3 %sys %TS
        rdsr T3, SEL+CS
        st.w TR:[0x4c], T3 %sys %TS
        rdsr T3, SEL+SS
        st.w TR:[0x50], T3 %sys %TS
        rdsr T3, SEL+DS
        st.w TR:[0x54], T3 %sys %TS
        rdsr T3, SEL+FS
        st.w TR:[0x58], T3 %sys %TS
        rdsr T3, SEL+GS
        st.w TR:[0x5c], T3 %sys %TS
; enter the new task: busy bit (after the old state is stored), link, TR
tsw7:   sub! -, T0, #2
        jz tsw8
        ldm.d T9, DT:[T7+4] %sys %flock
        or T9, T9, #0x200
        std.d T9 %sys %flock
        sub! -, T0, #1
        jnz tsw8
        rdsr T3, SEL+TR
        st.w TMP:[0], T3 %sys %TS
tsw8:   rdsr T2, TMP1                   ; error code, kept until the new stack is there
        wrsr SEL+TR, T7
        wrsr DLO+TR, T8
        wrsr DHI+TR, T9
        sync
        sj TSS32 tsw10
        ld.w T1, TR:[0xe] %sys
        ld.w T4, TR:[0x10] %sys
        ld.w EAX, TR:[0x12] %sys
        ld.w ECX, TR:[0x14] %sys
        ld.w EDX, TR:[0x16] %sys
        ld.w EBX, TR:[0x18] %sys
        ld.w ESP, TR:[0x1a] %sys
        ld.w EBP, TR:[0x1c] %sys
        ld.w ESI, TR:[0x1e] %sys
        ld.w EDI, TR:[0x20] %sys
        ld.w T5, TR:[0x22] %sys
        ld.w T6, TR:[0x24] %sys
        ld.w T11, TR:[0x26] %sys
        ld.w T12, TR:[0x28] %sys
        mov T13, #0
        mov T10, #0
        ld.w T14, TR:[0x2a] %sys
        goto tsw11
tsw10:  ld.d T3, TR:[0x1c] %sys
        ld.d T1, TR:[0x20] %sys
        ld.d T4, TR:[0x24] %sys
        ld.d EAX, TR:[0x28] %sys
        ld.d ECX, TR:[0x2c] %sys
        ld.d EDX, TR:[0x30] %sys
        ld.d EBX, TR:[0x34] %sys
        ld.d ESP, TR:[0x38] %sys
        ld.d EBP, TR:[0x3c] %sys
        ld.d ESI, TR:[0x40] %sys
        ld.d EDI, TR:[0x44] %sys
        ld.w T5, TR:[0x48] %sys
        ld.w T6, TR:[0x4c] %sys
        ld.w T11, TR:[0x50] %sys
        ld.w T12, TR:[0x54] %sys
        ld.w T13, TR:[0x58] %sys
        ld.w T10, TR:[0x5c] %sys
        ld.w T14, TR:[0x60] %sys
        sj !PG tsw11
        rdsr T15, CR3
        sub! -, T3, T15
        jz tsw11
        wrsr CR3, T3
tsw11:  sub! -, T0, #1
        jnz tsw12
        or T4, T4, #0x4000              ; NT: nested task
tsw12:  wrsr EFL, T4
        wrfl^ -, T4
        wrsr EIP, T1                    ; faults from here on belong to the new task
        rdsr T3, CR0
        or T3, T3, #8
        wrsr CR0, T3
        wrsr SEL+ES, T5
        wrsr SEL+CS, T6
        wrsr SEL+SS, T11
        wrsr SEL+DS, T12
        wrsr SEL+FS, T13
        wrsr SEL+GS, T10
        wrsr SEL+LDT, T14
        wrsr VOID, #0                   ; no descriptor is valid yet
        rdsr T3, DR7
        and T3, T3, #0xfffffeaa         ; local breakpoints end with the task
        wrsr DR7, T3
        and T0, T9, #0x800
        shl T0, T0, #6
        or T2, T2, T0                   ; bit 17: 386 TSS, for the error code push
        mov T7, T14
        and! -, T7, #0xfffc
        jz tsw13
        and! -, T7, #4
        jz tsw12a
        and T7, T7, #0xfffc
        fault TS, T7
tsw12a: ld.d T8, DT:[T7] %sys %TS
        ld.d T9, DT:[T7+4] %sys %TS
        chk.LDT.TS T9, T7
        wrsr DLO+LDT, T8
        wrsr DHI+LDT, T9
tsw13:  and! -, T4, #0x20000
        jz tsw14
        mov T3, #3                      ; V86 task
        wrsr CPL, T3
        wrsr RSEG+ES, T5
        wrsr RSEG+CS, T6
        wrsr RSEG+SS, T11
        wrsr RSEG+DS, T12
        wrsr RSEG+FS, T13
        wrsr RSEG+GS, T10
        wrsr V86SEG, #0
        goto tsw20
tsw14:  and T1, T6, #3                  ; CPL of the new task
        wrsr CPL, T1
        shl T1, T1, #16
        mov T7, T11
        chk.NUL.TS T7
        ld.d T8, DT:[T7] %sys %TS
        ld.d T9, DT:[T7+4] %sys %TS
        or T3, T1, T7
        chk.SS.TS T9, T3
        call acc
        wrsr DLO+SS, T8
        wrsr DHI+SS, T9
        segx DS
        mov T7, T12
        call tsseg
        segx ES
        mov T7, T5
        call tsseg
        segx FS
        mov T7, T13
        call tsseg
        segx GS
        mov T7, T10
        call tsseg
        mov T7, T6
        chk.NUL.TS T7
        ld.d T8, DT:[T7] %sys %TS
        ld.d T9, DT:[T7+4] %sys %TS
        or T3, T1, T7
        chk.CODET.TS T9, T3
        call acc
        wrsr DLO+CS, T8
        wrsr DHI+CS, T9
        rdsr T3, EIP
        rdsr T4, LIMIT+CS
        chk.LIM T3, T4
tsw20:  and! -, T2, #0x10000
        jz tsw22
        and T3, T2, #0xffff
        and! -, T2, #0x20000
        sync
        jnz tsw21
        st.w SS:[ESP-2]{s}, T3
        sub.s ESP, ESP, #2
        goto tsw22
tsw21:  st.d SS:[ESP-4]{s}, T3
        sub.s ESP, ESP, #4
tsw22:  wrsr DLV, #0
        sj !TSS32 tsw23
        ld.w T3, TR:[0x64] %sys         ; T bit: debug trap in the new task
        and! -, T3, #1
        jz tsw23
        wrsr DEBUG, #0x8000
tsw23:  nop %end %flush
tsseg:  and! -, T7, #0xfffc
        jz tsseg1
        ld.d T8, DT:[T7] %sys %TS
        ld.d T9, DT:[T7+4] %sys %TS
        chk.DATA.TS T9, T7
        call acc
        wrsr DLO+SX, T8
        wrsr DHI+SX, T9
tsseg1: ret

; ---- 0F 00: SLDT STR LLDT LTR VERR VERW
.entry 0f 00 /0
        chk.PM
        rdsr T0, SEL+LDT
        goto stsel
.entry 0f 00 /1
        chk.PM
        rdsr T0, SEL+TR
stsel:  sj MEM stsel1
        mov.v RM, T0 %end
stsel1: lea T1, M
        st.w SEG:[T1]{a}, T0 %end
.entry 0f 00 /2
        call sel0
        and! -, T7, #0xfffc
        jnz lldt1
        wrsr NUL+LDT, T7 %end %flush
lldt1:  and! -, T7, #4
        jz lldt2
        and T3, T7, #0xfffc
        fault GP, T3
lldt2:  ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        chk.LDT T9, T7
        wrsr SEL+LDT, T7
        wrsr DLO+LDT, T8
        wrsr DHI+LDT, T9 %end %flush
.entry 0f 00 /3
        call sel0
        call tssdesc
        chk.TSS.GP T9, T7
        ldm.d T9, DT:[T7+4] %sys %flock
        or T9, T9, #0x200
        std.d T9 %sys %flock
        wrsr SEL+TR, T7
        wrsr DLO+TR, T8
        wrsr DHI+TR, T9 %end %flush
sel0:   chk.PM
        chk.CPL0
sel:    sj MEM sel1
        movzx T7, RM.w
        ret
sel1:   ld.w T7, M
        ret
.entry 0f 00 /4
        chk.PM
        call sel
        mov T5, #0
        goto verx
.entry 0f 00 /5
        chk.PM
        call sel
        mov T5, #1
verx:   call peek
        jz larf
        and! -, T9, #0x1000
        jz larf
        call visible
        jz larf
        or! -, T5, T5
        jnz verw
        and T3, T9, #0xa00              ; code without read permission
        sub! -, T3, #0x800
        jz larf
        goto lars
verw:   and T3, T9, #0xa00
        sub! -, T3, #0x200              ; writable data
        jz lars
larf:   lahf T5
        and T5, T5, #0xbf
        sahf^ -, T5 %end
lars:   lahf T5
        or T5, T5, #0x40
        sahf^ -, T5 %end
; Descriptor of selector T7 without faults: Z set if null or outside the table
peek:   and! -, T7, #0xfffc
        jz peek9
        and! T8, T7, #4
        jz peek1
        rdsr T3, LIMIT+LDT
        rdsr T8, ATTR+LDT
        and! -, T8, #0x80
        jz peek9
        goto peek2
peek1:  rdsr T3, LIMIT+GDT
peek2:  or T8, T7, #7
        sub! -, T3, T8
        jc peek8
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        or! -, T7, #1
        ret
peek8:  and! -, T7, #0
peek9:  ret
; Z set unless DPL >= max(CPL, RPL) or conforming code
visible: and T3, T9, #0x1c00
        sub! -, T3, #0x1c00
        jz vis1
        shr T3, T9, #13
        and T3, T3, #3
        rdsr T10, CPL
        sub! -, T3, T10
        jc vis0
        and T10, T7, #3
        sub! -, T3, T10
        jc vis0
vis1:   or! -, T9, #1
        ret
vis0:   and! -, T9, #0
        ret
; ---- LAR, LSL, ARPL
.entry 0f 02
        chk.PM
        call sel
        call peek
        jz larf
        call visible
        jz larf
        and! -, T9, #0x1000
        jnz lar1
        shr T3, T9, #8                  ; valid system types: 1-5, 9, B, C
        and T3, T3, #0xf
        mov T10, #0x1a3e
        shr T10, T10, T3
        and! -, T10, #1
        jz larf
lar1:   and T9, T9, #0xffff00
        mov.v REG, T9
        goto lars
.entry 0f 03
        chk.PM
        call sel
        call peek
        jz larf
        call visible
        jz larf
        and! -, T9, #0x1000
        jnz lsl1
        shr T3, T9, #8                  ; types with a limit: 1-3, 9, B
        and T3, T3, #0xf
        mov T10, #0xa0e
        shr T10, T10, T3
        and! -, T10, #1
        jz larf
lsl1:   wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        mov.v REG, T3
        goto lars
.entry 63 mem
        chk.PM
        ldm.w T0, M
        arpl.w^ T1, T0, REG
        std.w T1 %end
.entry 63 reg
        chk.PM
        arpl.w^ RM, RM, REG %end

; ---- 0F 01: SGDT SIDT LGDT LIDT SMSW LMSW INVLPG
.entry 0f 01 /0 mem
        rdsr T0, LIMIT+GDT
        rdsr T1, BASE+GDT
        goto sxdt
.entry 0f 01 /1 mem
        rdsr T0, LIMIT+IDT
        rdsr T1, BASE+IDT
sxdt:   lea T2, M
        st.w SEG:[T2]{a}, T0
        st.d SEG:[T2+2]{a}, T1 %end
.entry 0f 01 /2 mem
        call lxdt
        wrsr BASE+GDT, T1
        wrsr LIMIT+GDT, T0 %end %flush
.entry 0f 01 /3 mem
        call lxdt
        wrsr BASE+IDT, T1
        wrsr LIMIT+IDT, T0 %end %flush
lxdt:   chk.CPL0
        lea T2, M
        ld.w T0, SEG:[T2]{a}
        ld.d T1, SEG:[T2+2]{a}
        sj OSZ lxdt1
        and T1, T1, #0xffffff
lxdt1:  ret
.entry 0f 01 /4 reg
        rdsr T0, CR0
        mov.v RM, T0 %end
.entry 0f 01 /4 mem
        rdsr T0, CR0
        lea T1, M
        st.w SEG:[T1]{a}, T0 %end
.entry 0f 01 /6
        chk.CPL0
        call sel
        and T7, T7, #0xf
        rdsr T0, CR0
        and T1, T0, #1                  ; LMSW cannot clear PE
        and T0, T0, #0xfffffff0
        or T0, T0, T7
        or T0, T0, T1
        wrsr CR0, T0 %end %flush
.entry 0f 01 /7 mem
        chk.CPL0
        lea T0, M
        rdsr T1, BASE+SEG
        add T0, T0, T1
        act INVLPG, -, T0 %end %flush
.entry 0f 06
        chk.CPL0
        rdsr T0, CR0
        and T0, T0, #0xfffffff7
        wrsr CR0, T0 %end %flush

; ---- Control and debug registers
.entry 0f 20 /0.x
        chk.CPL0
        rdsr RM, CR0 %end
.entry 0f 20 /2.x
        chk.CPL0
        rdsr RM, CR2 %end
.entry 0f 20 /3.x
        chk.CPL0
        rdsr RM, CR3 %end
.entry 0f 20 /4.x
        chk.CPL0
        rdsr RM, CR4 %end
.entry 0f 22 /0.x
        chk.CPL0
        chk.CR RM
        act DRAIN
        wrsr CR0, RM %end %flush
.entry 0f 22 /2.x
        chk.CPL0
        wrsr CR2, RM %end %flush
.entry 0f 22 /3.x
        chk.CPL0
        act DRAIN
        wrsr CR3, RM %end %flush
.entry 0f 22 /4.x
        chk.CPL0
        and T0, RM, #0xffffff20         ; reserved bits
        mov T1, #0
        chk.NZ T0, T1
        act DRAIN
        wrsr CR4, RM %end %flush
.entry 0f 21
        chk.DR
        chk.CPL0
        rdsr RM, DR0+SX %end
.entry 0f 23
        chk.DR
        chk.CPL0
        act DRAIN
        wrsr DR0+SX, RM %end %flush

; ---- Processor control
.entry f4
        chk.CPL0
        act HALT %end %flush
.entry 0f 08
        chk.CPL0
        act INVD %end %flush
.entry 0f 09
        chk.CPL0
        act WBINVD %end %flush
.entry 0f a2
        mov T0, EAX %ser
        rdsr EAX, CPUID, T0, 0
        rdsr EBX, CPUID, T0, 1
        rdsr ECX, CPUID, T0, 2
        rdsr EDX, CPUID, T0, 3 %end %flush
.entry 0f 31
        chk.TSC
        rdsr T0, TSCLO %ser
        rdsr T1, TSCHI
        mov EAX, T0
        mov EDX, T1 %end
.entry 0f 32
        chk.CPL0
        act RDMSR, T0, ECX, EDX
        rdsr T1, MSRHI
        mov EAX, T0
        mov EDX, T1 %end %flush
.entry 0f 30
        chk.CPL0
        wrsr MSRHI, EDX
        act WRMSR, -, ECX, EAX %end %flush
