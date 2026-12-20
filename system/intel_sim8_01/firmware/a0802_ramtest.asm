; A0802 RAM Test Program
; Source: Intel MCS-8 User's Manual, Rev 4, Nov 1973, Appendix V D
; (scan page 103/104). Transcribed from the printed listing.
        ORG 0x800

BEGIN   LAI 0
        OUT 10B
        OUT 11B
        OUT 12B
        OUT 13B
        LBI 8
        LCI 0
        LHI 8
        LLI 0
LM1     XRA
LM2     LMA
        INL
        CPL
        JFZ LM2
        INH
        LAI 12
        CPH
        JFZ LM1
        LHI 8
REPT4   LAB
        OUT 10B
REPT3   LLC
        LAC
        OUT 13B
        LAI 255
        LMA
        CPM
        JFZ ERROR
REPT2   LAH
        OUT 10B
REPT5   XRA
        INL
        CPL
        JTZ REPT1
        LAL
        OUT 11B
        XRA
        CPM
        JFZ ERROR
        JMP REPT5
REPT1   INH
        LAI 12
        CPH
        JTZ CONT
        XRA
        CPM
        JFZ ERROR
        JMP REPT2
CONT     LHB
        XRA
        INC
        CPC
        JFZ REPT3
        INB
        LHB
        LAI 12
        CPB
        JFZ REPT4
        JMP BEGIN
ERROR    LAI 240
        ADB
        OUT 10B
        LAL
        OUT 11B
        LAM
        OUT 12B
        LAC
        OUT 13B
        HLT
        END
