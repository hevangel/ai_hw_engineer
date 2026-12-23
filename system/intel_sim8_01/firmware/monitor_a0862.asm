; Intel SIM8-01 Bootstrap Loader control program
; Tapes A0860 / A0861 / A0862 (Oct 2, 1972) per MCS-8 User's Manual
; Rev 2 section IX, and A0860 / A0861 / A0863 (Nov 16, 1972) per
; Rev 4 Appendix V E. This transcription follows the Rev 4 listing
; (scan pages 103-106), cross-checked against the Rev 2 listing and
; the printed byte columns of the manual. Delay constants match the
; 500 kHz clock (8.7 ms per TTY bit at 110 baud).
;
; The monitor occupies three 256-byte PROMs (addresses 0x000-0x2FF).
; Start procedure (documented): reset, jam RST through the interrupt
; input port (calls the monitor), then jam NOP and interrupt again to
; run. Commands:
;   T tape input (load RAM from paper tape in BNPF format)
;   E execute (run the loaded RAM bank)
;   R read input (re-enter data)
;   C continue (next RAM bank)
;   L list (PROM listing, with MP7-03)
;   P program (PROM programming, with MP7-03)
        ORG 0
        LAI 1
        OUT 12B
        XRA
        OUT 13B
        CAL TAPE
        JMP START

TAPE    LAI 1
        OUT 13B
TTY     HLT
        CAL TTYDI
        LDI 194
ST2     IND
        JFZ ST2
        XRA
        OUT 13B
        OUT 12B
        LEI 248
TTYIN   CAL TTYDI
        INP 0B
        XRI 255
        OUT 12B
        RAR
        LAB
        RAR
        LBA
        INE
        JFZ TTYIN
        LAB
        NDI 127
        LBA
        CAL TTYDI
        LAI 1
        OUT 12B
        RET

TTYDI   LDI 121
ST      IND
        JFZ ST
        RET

; BCD to binary conversion
BCDBIN  LAM
        SUI 48
        LBA
        DCL
        LAM
        SUI 48
        LEA
BB1     JTZ BB2
        LAI 10
        ADB
        LEA
        DCE
        JMP BB1
BB2     DCL
        LAM
        SUI 48
        LEA
BB3     JTZ BB4
        LAI 10
        ADB
        LEA
        DCE
        JMP BB3
BB4     RET

; Binary to BCD conversion
BINBCD  LHI 11
        LLI 241
BNBD    LCI 0
        LAB
BDI     SUI 100
        JTC BD2
        INC
        JMP BDI
BD2     LEI 100
        LBA
        ADB
        LBA
        LAI 48
        ADC
        LMA
        LCI 0
        LAB
BD3     SUI 10
        JTC BD4
        INC
        JMP BD3
BD4     LBI 10
        ADB
        LBA
        LAI 48
        ADC
        INL
        LMA
        LAI 48
        ADB
        INL
        LMA
        RET

; TTY output routine
TTYOUT  LCI 253
TTYO    CAL TTYDI
        INC
        JFZ TTYO
        XRA
        OUT 12B
        LCI 248
TTYI    CAL TTYDI
        LAB
        OUT 12B
        RAR
        LBA
        LAI 0
        RAR
        ADB
        LBA
        INC
        JFZ TTYI
        CAL TTYDI
        LAI 1
        OUT 12B
        RET

; RUBOUT (delete last character)
RUBOUT  LAA
        LAA
        LAA
        LAA
        LAA
        LAA
        LAA
        RET

; FORMAT error routine
FORMAT  LBI 240B
        CAL TTYOUT
        LBI 306B
        CAL TTYOUT
        LBI 305B
        CAL TTYOUT
LISTA   CAL CRLF
PRINTA  LLI 253
        LBM
        CAL BINBCD
        LEI 253
        DCL
        DCL
FM1     LAM
        ADI 128
        LBA
        CAL TTYOUT
        INL
        INE
        JFZ FM1
        LAI 1
        RET

; ENTER address and convert to binary
ENTERA  LHI 11
        LLI 240
ENTERH  CAL ADRESH
ENTERL  CAL ADRESL
        CAL ADI_SUB
        CAL CRLF
        LLI 246
        CAL BCDBIN
        LCB
        DCL
        CAL BCDBIN
        DCL
        LAM
        SUI 48
        ADI 8
        LLI 252
        LMA
        INL
        LMB
        INL
        LMC
        RET

ADRESH  CAL TTY
        SUI 48
        ADI 8
        LHA
        RET

ADRESL  CAL TTY
        SUI 48
        ADI 8
        LLA
        RET

TTY     CAL TTYIN
        NDI 15
        RET

ADI_SUB LAI 0
        RET

; SETMA: set RAM address to the 1101 bank
SETMA   LHI 11
        LLI 252
        LDM
        INL
        LAM
        OUT 10B
        LLA
        LHD
        RET

; ACHECK: compare current address with final (end of data block)
ACHECK  LHI 11
        LLI 254
        LAM
        DCL
        CPM
        JTZ CHECK
        LCM
        INC
        LMC
CHECK   RET

; PROGRAM BEGINS
START   CAL CRLF
        LBI 252B
        CAL TTYOUT
        CAL TTY
        LAI 124B
        CPB
        JTZ TAPEIN
        LAI 105B
        CPB
        JTZ EXECUT
        LAI 122B
        CPB
        JTZ READIN
        LAI 103B
        CPB
        JTZ CONTIN
        LAI 114B
        CPB
        JTZ LISTIN
        LAI 120B
        CPB
        JTZ PROGRM
        CAL ERROR
        JMP START

; TAPEIN: load data into 1101 RAM
TAPEIN  CAL ENTERA
READIN  CAL DATAIN
EXECUT  RAR
        JTC START
        LLI 250
        LCM
        CAL SETMA
        LAC
        OUT 11B
        LHA
        CAL ACHECK
        JTZ START
        JMP READIN

        LHI 11
        LLI 240
BANKO   EQU 4000B
BANK1   EQU 4400B
BANK2   EQU 5000B
BANK3   EQU 5400B
        CAL ADRESH
        CAL CRLF
        LAM
        SUI 48
        ADI 8
        LHA
        LAI 8
        CPH
        JTZ BANKO
        LAI 9
        CPH
        JTZ BANK1
        LAI 10
        CPH
        JTZ BANK2
        LAI 11
        CPH
        JTZ BANK3
        CAL ERROR
        JMP START

CONTIN  LHI 11
        LLI 252
        LDM
        IND
        LMD
        INL
        XRA
        LMA
        INL
        LAI 255
        LMA
        JMP READIN

; DATA input from tape (BNPF format)
DATAIN  LAI 248
        LMA
        LLI 255
DATA1
DATA2   CAL TAPE
        LLI 250
        LAI 120B
        CPB
        JTZ PDATA
        LAI 116B
        CPB
        JTZ NDATA
        LAI 102B
        CPB
        JTZ DATA1
        LAI 177B
        CPB
        JFZ FMEROR
        CAL RUBOUT
        JMP DATA2
FMEROR  CAL FORMAT
        JMP DATAEN
PDATA   LAI 1
        RAR
        LAM
        RAL
        LMA
        JMP DATA3
NDATA   XRA
        LAM
        RAL
        LMA
DATA3   LLI 255
        LBM
        IND
        LMB
        JFZ DATA2
FDATA   CAL TAPE
        LAI 106B
        CPB
        JTZ DATA4
        LAI 102B
        CPB
        JTZ DATA1
        LAI 177B
        CPB
        JFZ FMEROR
        CAL RUBOUT
        JMP DATA2
DATA4   XRA
DATAEN  RET

; LISTIN / PROGRM: PROM listing and programming routines (MP7-03)
LISTIN  LHI 11
        LLI 240
        CAL ENTERL
        CAL ENTERH
LISTER  CAL CRLF
        LLI 251
        LAI 252
        LMA
LISTI   CAL PRINTA
        LBI 240B
        CAL TTYOUT
        LBI 302B
        CAL TTYOUT
        LLI 253
        LAM
        OUT 10B
        LEI 248
LIST2   RAL
        LLI 249
        LMA
        JTC PRINTP
        LBI 316B
        CAL TTYOUT
        JMP LIST3
PRINTP  LEI 320B
        CAL TTYOUT
LIST3   LAM
        INE
        JFZ LIST2
        LBI 306B
        CAL TTYOUT
        LBI 240B
        CAL TTYOUT
        CAL ACHECK
        JTZ START
        LLI 251
        LCM
        INC
        LMC
        JTZ LISTER
        JMP LISTI

PROGRM  CAL ENTERA
        LHI 11
        LLI 255
        LAI 253
        LMA
        LBI 215
        CAL TTYOUT
        CAL SETMA
PC2     LAI 255
        XRA
        LAM
        OUT 11B
        LAI 4
        OUT 13B
        LEI 197
PC4     CAL TTYDI
        INE
        JFZ PC4
        LAI 0
        OUT 13B
        RST 5
        INP 1B
        CPM
        JTZ PC5
        LEI 244
        CAL TTYOUT
        LHI 11
        LLI 255
        LEM
        INB
        LME
        JFZ PC2
        CAL ERROR
        CAL LISTA
        JMP START
PC5     CAL ACHECK
        JTZ START
        JMP PC2

ERROR   LBI 240B
        CAL TTYOUT
        LBI 306B
        CAL TTYOUT
        LBI 305B
        CAL TTYOUT
        CAL LISTA
        JMP START

CRLF    LAI 252B
        CAL TTYOUT
        LAI 246B
        CAL TTYOUT
        RET

        END
