; Hardware entry points: exceptions, interrupts, RESET, INIT, SMI, and the
; real, V86 and protected mode interrupt delivery shared with INT n.

; ---- Exceptions and external interrupts. The core loaded SR_VEC, SR_ERR
; and SR_IST {external, software, error code}.
event:  rdsr T0, VEC
        rdsr T2, IST
        rdsr T1, EIP
        and! -, T2, #4
        jz intr
        act INTA, T0                    ; vector from the interrupt acknowledge cycles
; ---- Delivery: T0 vector, T1 return EIP, T2 flags as SR_IST
intr:   sj PE intr_p
        shl T3, T0, #2                  ; real mode: vector table at the IDT base
        ld.w T5, IDT:[T3]
        ld.w T4, IDT:[T3+2]
; Real mode frame, also used for V86 redirection: T4 CS, T5 IP
intr_r: rdsr T6, EFL
        rdfl T6, T6
        rdsr T7, SEL+CS
        sub.s T13, ESP, #2
        st.w SS:[T13]{s}, T6
        sub.s T13, T13, #2
        st.w SS:[T13]{s}, T7
        sub.s T13, T13, #2
        st.w SS:[T13]{s}, T1
        wrsr EFLC, #0x50300             ; IF TF RF AC
        wrsr RSEG+CS, T4
        wrsr EIP, T5
        wrsr DLV, #0
        mov.s ESP, T13 %end %flush

intr_p: chk.IDTL T0
        shl T3, T0, #3
        ld.d T4, IDT:[T3] %sys
        ld.d T5, IDT:[T3+4] %sys
        and! -, T2, #2
        jz ip_1
        chk.IDTS T5, T0
ip_1:   chk.IDT T5, T0
        shr T6, T5, #8
        and T6, T6, #0x1f
        sub! -, T6, #5
        jz ip_tg
        shr T7, T4, #16
        chk.NUL T7
        ld.d T8, DT:[T7] %sys
        ld.d T9, DT:[T7+4] %sys
        chk.CODEG T9, T7
        call acc
        and! -, T5, #0x800              ; 386 or 286 gate
        jnz ip_32
        osz16
        and T4, T4, #0xffff
        goto ip_2
ip_32:  osz32
        and T4, T4, #0xffff
        and T3, T5, #0xffff0000
        or T4, T4, T3
ip_2:   wrsr DLO+TMP, T8
        wrsr DHI+TMP, T9
        rdsr T3, LIMIT+TMP
        chk.LIM T4, T3
        and! -, T9, #0x400              ; conforming: same privilege
        jnz ip_same
        shr T10, T9, #13
        and T10, T10, #3
        rdsr T3, CPL
        sub! -, T10, T3
        jnz ip_in
; same privilege level (a V86 task cannot stay at CPL 3)
ip_same: sj VM ip_gp
        rdsr T6, EFL
        rdfl T6, T6
        rdsr T3, SEL+CS
        sub.s T13, ESP, #OSB
        st.v SS:[T13]{s}, T6
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T3
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T1
        and! -, T2, #1
        jz ip_s1
        rdsr T3, ERR
        sub.s T13, T13, #OSB
        st.v SS:[T13]{s}, T3
ip_s1:  mov.s ESP, T13
        rdsr T10, CPL
        goto ip_cs
ip_gp:  and T7, T7, #0xfffc
        fault GP, T7
; to an inner level: new stack from the TSS
ip_in:  sj !VM ip_i0
        chk.NZ T10, T7                  ; from V86 mode the handler runs at CPL 0
ip_i0:  call newss                      ; T10 CPL -> T11 SS, T12 ESP, T0/T3 descriptor, S_TMP
        sync
        mov T13, T12
        sj !VM ip_i1
        rdsr T6, SEL+GS
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
        rdsr T6, SEL+FS
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
        rdsr T6, SEL+DS
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
        rdsr T6, SEL+ES
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
ip_i1:  rdsr T6, SEL+SS
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, ESP %sys
        rdsr T6, EFL
        rdfl T6, T6
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
        rdsr T6, SEL+CS
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T1 %sys
        and! -, T2, #1
        jz ip_i2
        rdsr T6, ERR
        sub T13, T13, #OSB
        st.v TMP:[T13]{t}, T6 %sys
ip_i2:  sj !VM ip_i3
        wrsr NUL+GS, #0
        wrsr NUL+FS, #0
        wrsr NUL+DS, #0
        wrsr NUL+ES, #0
ip_i3:  mov ESP, T13
        call setss
; code segment T7/T8/T9, EIP T4, CPL T10; T5 bit 8 clear: interrupt gate
ip_cs:  and T7, T7, #0xfffc
        or T7, T7, T10
        wrsr SEL+CS, T7
        wrsr DLO+CS, T8
        wrsr DHI+CS, T9
        wrsr CPL, T10
        wrsr EFLC, #0x34100             ; TF NT RF VM
        and! -, T5, #0x100
        jnz ip_c1
        wrsr EFLC, #0x200
ip_c1:  wrsr EIP, T4
        wrsr DLV, #0
        nop %end %flush
; task gate
ip_tg:  shr T7, T4, #16
        mov T3, #0
        and! -, T2, #1
        jz ip_t1
        rdsr T3, ERR
        or T3, T3, #0x10000             ; push the error code on the new stack
ip_t1:  wrsr TMP1, T3
        mov T3, #1
        wrsr TMP0, T3
        mov T3, #0xfffc                 ; a TSS lives in the GDT
        and! T3, T7, T3
        call tssdesc
        chk.TSS T9, T7
        goto tsw

; Stack of CPL T10 from the TSS: T11 selector, T12 pointer, T0 and T3
; descriptor (S_TMP); errors are #TS
newss:  sj TSS32 nss32
        shl T3, T10, #2
        ld.w T12, TR:[T3+2] %sys %TS
        ld.w T11, TR:[T3+4] %sys %TS
        goto nss1
nss32:  shl T3, T10, #3
        ld.d T12, TR:[T3+4] %sys %TS
        ld.w T11, TR:[T3+8] %sys %TS
nss1:   chk.NUL.TS T11
        ld.d T0, DT:[T11] %sys %TS
        ld.d T3, DT:[T11+4] %sys %TS
        shl T13, T10, #16
        or T13, T13, T11
        chk.SS.TS T3, T13
        and! -, T3, #0x100
        jnz nss2
        ldm.d T3, DT:[T11+4] %sys %flock
        or T3, T3, #0x100
        std.d T3 %sys %flock
nss2:   wrsr SEL+TMP, T11
        wrsr DLO+TMP, T0
        wrsr DHI+TMP, T3
        ret
; SS from T11, T0, T3
setss:  wrsr SEL+SS, T11
        wrsr DLO+SS, T0
        wrsr DHI+SS, T3
        ret
; Set the accessed bit of descriptor T7 (high dword T9)
acc:    and! -, T9, #0x100
        jnz acc_1
        ldm.d T9, DT:[T7+4] %sys %flock
        or T9, T9, #0x100
        std.d T9 %sys %flock
acc_1:  ret

; ---- RESET: general registers; EAX holds the self-test result
reset:  act BIST, EAX
        mov ECX, #0
        mov EBX, #0
        mov ESP, #0
        mov EBP, #0
        mov ESI, #0
        mov EDI, #0
        mov T0, #1
        rdsr EDX, CPUID, T0, 0
        nop %end %flush
init:   wrsr INIT, #0
        mov EAX, #0
        mov ECX, #0
        mov EBX, #0
        mov ESP, #0
        mov EBP, #0
        mov ESI, #0
        mov EDI, #0
        mov T0, #1
        rdsr EDX, CPUID, T0, 0
        nop %end %flush

; ---- SMI: state save (TRM table 6-2) at SMBASE + FE00h, physical addresses
smi:    act SMION
        rdsr T0, SMBASE
        add T0, T0, #0x10000
        rdsr T1, CR0
        st.d PHYS:[T0-0x4], T1
        rdsr T2, CR3
        st.d PHYS:[T0-0x8], T2
        rdsr T2, EFL
        rdfl T2, T2
        st.d PHYS:[T0-0xc], T2
        rdsr T2, EIP
        st.d PHYS:[T0-0x10], T2
        st.d PHYS:[T0-0x14], EDI
        st.d PHYS:[T0-0x18], ESI
        st.d PHYS:[T0-0x1c], EBP
        st.d PHYS:[T0-0x20], ESP
        st.d PHYS:[T0-0x24], EBX
        st.d PHYS:[T0-0x28], EDX
        st.d PHYS:[T0-0x2c], ECX
        st.d PHYS:[T0-0x30], EAX
        rdsr T2, DR6
        st.d PHYS:[T0-0x34], T2
        rdsr T2, DR7
        st.d PHYS:[T0-0x38], T2
        rdsr T2, SEL+TR
        st.d PHYS:[T0-0x3c], T2
        rdsr T2, SEL+LDT
        st.d PHYS:[T0-0x40], T2
        rdsr T2, SEL+GS
        st.d PHYS:[T0-0x44], T2
        rdsr T2, SEL+FS
        st.d PHYS:[T0-0x48], T2
        rdsr T2, SEL+DS
        st.d PHYS:[T0-0x4c], T2
        rdsr T2, SEL+SS
        st.d PHYS:[T0-0x50], T2
        rdsr T2, SEL+CS
        st.d PHYS:[T0-0x54], T2
        rdsr T2, SEL+ES
        st.d PHYS:[T0-0x58], T2
        rdsr T2, SMINFO
        st.d PHYS:[T0-0x5c], T2
        rdsr T2, IOEIP
        st.d PHYS:[T0-0x64], T2
        rdsr T2, BASE+IDT
        st.d PHYS:[T0-0x70], T2
        rdsr T2, LIMIT+IDT
        st.d PHYS:[T0-0x74], T2
        rdsr T2, BASE+GDT
        st.d PHYS:[T0-0x78], T2
        rdsr T2, LIMIT+GDT
        st.d PHYS:[T0-0x7c], T2
        rdsr T2, ATTR+TR
        st.d PHYS:[T0-0x80], T2
        rdsr T2, BASE+TR
        st.d PHYS:[T0-0x84], T2
        rdsr T2, LIMIT+TR
        st.d PHYS:[T0-0x88], T2
        rdsr T2, ATTR+LDT
        st.d PHYS:[T0-0x8c], T2
        rdsr T2, BASE+LDT
        st.d PHYS:[T0-0x90], T2
        rdsr T2, LIMIT+LDT
        st.d PHYS:[T0-0x94], T2
        rdsr T2, ATTR+GS
        st.d PHYS:[T0-0x98], T2
        rdsr T2, BASE+GS
        st.d PHYS:[T0-0x9c], T2
        rdsr T2, LIMIT+GS
        st.d PHYS:[T0-0xa0], T2
        rdsr T2, ATTR+FS
        st.d PHYS:[T0-0xa4], T2
        rdsr T2, BASE+FS
        st.d PHYS:[T0-0xa8], T2
        rdsr T2, LIMIT+FS
        st.d PHYS:[T0-0xac], T2
        rdsr T2, ATTR+DS
        st.d PHYS:[T0-0xb0], T2
        rdsr T2, BASE+DS
        st.d PHYS:[T0-0xb4], T2
        rdsr T2, LIMIT+DS
        st.d PHYS:[T0-0xb8], T2
        rdsr T2, ATTR+SS
        st.d PHYS:[T0-0xbc], T2
        rdsr T2, BASE+SS
        st.d PHYS:[T0-0xc0], T2
        rdsr T2, LIMIT+SS
        st.d PHYS:[T0-0xc4], T2
        rdsr T2, ATTR+CS
        st.d PHYS:[T0-0xc8], T2
        rdsr T2, BASE+CS
        st.d PHYS:[T0-0xcc], T2
        rdsr T2, LIMIT+CS
        st.d PHYS:[T0-0xd0], T2
        rdsr T2, ATTR+ES
        st.d PHYS:[T0-0xd4], T2
        rdsr T2, BASE+ES
        st.d PHYS:[T0-0xd8], T2
        rdsr T2, LIMIT+ES
        st.d PHYS:[T0-0xdc], T2
        rdsr T2, CR2
        st.d PHYS:[T0-0xec], T2
        rdsr T2, CR4
        st.d PHYS:[T0-0xf0], T2
        rdsr T2, IOESI
        st.d PHYS:[T0-0xf4], T2
        rdsr T2, IOECX
        st.d PHYS:[T0-0xf8], T2
        rdsr T2, IOEDI
        st.d PHYS:[T0-0xfc], T2
        rdsr T2, HALTED
        shl T2, T2, #16                 ; halt restart slot FF02h, I/O restart slot FF00h = 0
        st.d PHYS:[T0-0x100], T2
        mov T2, #0x30000
        st.d PHYS:[T0-0x104], T2
        rdsr T2, SMBASE
        st.d PHYS:[T0-0x108], T2
; SMM environment (TRM table 6-1)
        and T1, T1, #0x7ffffff2
        wrsr CR0, T1
        wrsr CR4, #0
        wrsr DR7, #0x400
        mov T3, #2
        wrsr EFL, T3
        wrfl^ -, T3
        wrsr CPL, #0
        call smmseg
        wrsr V86SEG, #0
        shr T3, T2, #4
        wrsr SEL+CS, T3                 ; selector 3000h, base SMBASE
        wrsr BASE+CS, T2
        wrsr NMIM, #1
        wrsr EIP, #0x8000
        nop %end %flush
smmseg: mov T3, #0
        wrsr RSEG+ES, T3
        wrsr RSEG+SS, T3
        wrsr RSEG+DS, T3
        wrsr RSEG+FS, T3
        wrsr RSEG+GS, T3
        ret

; ---- RSM
.entry 0f aa
rsm:    sj !SMM ud
        rdsr T0, SMBASE
        add T0, T0, #0x10000
        ld.d T1, PHYS:[T0-0x108]        ; a base that is not 32-Kbyte aligned shuts down
        and! -, T1, #0x7fff
        jz rsm_1
        act SHUT
rsm_1:  ld.d T2, PHYS:[T0-0x4]
        and! -, T2, #1                  ; paging without protection
        jnz rsm_2
        and! -, T2, #0x80000000
        jz rsm_2
        act SHUT
rsm_2:  wrsr SMBASE, T1
        ld.d EDI, PHYS:[T0-0x14]
        ld.d ESI, PHYS:[T0-0x18]
        ld.d EBP, PHYS:[T0-0x1c]
        ld.d ESP, PHYS:[T0-0x20]
        ld.d EBX, PHYS:[T0-0x24]
        ld.d EDX, PHYS:[T0-0x28]
        ld.d ECX, PHYS:[T0-0x2c]
        ld.d EAX, PHYS:[T0-0x30]
        ld.d T3, PHYS:[T0-0x34]
        wrsr DR6, T3
        ld.d T3, PHYS:[T0-0x38]
        wrsr DR7, T3
        ld.d T3, PHYS:[T0-0x3c]
        wrsr SEL+TR, T3
        ld.d T3, PHYS:[T0-0x40]
        wrsr SEL+LDT, T3
        ld.d T3, PHYS:[T0-0x44]
        wrsr SEL+GS, T3
        ld.d T3, PHYS:[T0-0x48]
        wrsr SEL+FS, T3
        ld.d T3, PHYS:[T0-0x4c]
        wrsr SEL+DS, T3
        ld.d T3, PHYS:[T0-0x50]
        wrsr SEL+SS, T3
        ld.d T3, PHYS:[T0-0x54]
        wrsr SEL+CS, T3
        ld.d T3, PHYS:[T0-0x58]
        wrsr SEL+ES, T3
        ld.d T3, PHYS:[T0-0x70]
        wrsr BASE+IDT, T3
        ld.d T3, PHYS:[T0-0x74]
        wrsr LIMIT+IDT, T3
        ld.d T3, PHYS:[T0-0x78]
        wrsr BASE+GDT, T3
        ld.d T3, PHYS:[T0-0x7c]
        wrsr LIMIT+GDT, T3
        ld.d T3, PHYS:[T0-0x80]
        wrsr ATTR+TR, T3
        ld.d T3, PHYS:[T0-0x84]
        wrsr BASE+TR, T3
        ld.d T3, PHYS:[T0-0x88]
        wrsr LIMIT+TR, T3
        ld.d T3, PHYS:[T0-0x8c]
        wrsr ATTR+LDT, T3
        ld.d T3, PHYS:[T0-0x90]
        wrsr BASE+LDT, T3
        ld.d T3, PHYS:[T0-0x94]
        wrsr LIMIT+LDT, T3
        ld.d T3, PHYS:[T0-0x98]
        wrsr ATTR+GS, T3
        ld.d T3, PHYS:[T0-0x9c]
        wrsr BASE+GS, T3
        ld.d T3, PHYS:[T0-0xa0]
        wrsr LIMIT+GS, T3
        ld.d T3, PHYS:[T0-0xa4]
        wrsr ATTR+FS, T3
        ld.d T3, PHYS:[T0-0xa8]
        wrsr BASE+FS, T3
        ld.d T3, PHYS:[T0-0xac]
        wrsr LIMIT+FS, T3
        ld.d T3, PHYS:[T0-0xb0]
        wrsr ATTR+DS, T3
        ld.d T3, PHYS:[T0-0xb4]
        wrsr BASE+DS, T3
        ld.d T3, PHYS:[T0-0xb8]
        wrsr LIMIT+DS, T3
        ld.d T3, PHYS:[T0-0xbc]
        wrsr ATTR+SS, T3
        ld.d T3, PHYS:[T0-0xc0]
        wrsr BASE+SS, T3
        ld.d T3, PHYS:[T0-0xc4]
        wrsr LIMIT+SS, T3
        ld.d T3, PHYS:[T0-0xc8]
        wrsr ATTR+CS, T3
        ld.d T3, PHYS:[T0-0xcc]
        wrsr BASE+CS, T3
        ld.d T3, PHYS:[T0-0xd0]
        wrsr LIMIT+CS, T3
        ld.d T3, PHYS:[T0-0xd4]
        wrsr ATTR+ES, T3
        ld.d T3, PHYS:[T0-0xd8]
        wrsr BASE+ES, T3
        ld.d T3, PHYS:[T0-0xdc]
        wrsr LIMIT+ES, T3
        ld.d T3, PHYS:[T0-0xf0]
        wrsr CR4, T3
        ld.d T3, PHYS:[T0-0x8]
        wrsr CR3, T3
        ld.d T4, PHYS:[T0-0xc]
        ld.d T5, PHYS:[T0-0x10]
        ld.d T6, PHYS:[T0-0x100]        ; I/O and halt restart slots
        ld.d T7, PHYS:[T0-0x64]
        and T8, T6, #0xff
        sub! -, T8, #0xff
        jnz rsm_3
        mov T5, T7                      ; run the trapped I/O instruction again
        ld.d EDI, PHYS:[T0-0xfc]
        ld.d ESI, PHYS:[T0-0xf4]
        ld.d ECX, PHYS:[T0-0xf8]
rsm_3:  act SMIOFF
        wrsr CR0, T2
        wrsr EFL, T4
        wrfl^ -, T4
        rdsr T3, ATTR+SS                ; CPL is the DPL of SS
        shr T3, T3, #5
        and T3, T3, #3
        and! -, T4, #0x20000
        jz rsm_4
        mov T3, #3
rsm_4:  and! -, T2, #1
        jnz rsm_5
        mov T3, #0
rsm_5:  wrsr CPL, T3
        wrsr NMIM, #0
        wrsr EIP, T5
        and! -, T6, #0x10000
        jz rsm_6
        act HALT %end %flush            ; back to the halt state, with its bus cycle
rsm_6:  nop %end %flush
