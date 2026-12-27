; A0801 Memory Chip Select Decodes and Output Test Program
; Source: Intel MCS-8 User's Manual, Rev 4, Nov 1973, Appendix V C
; (scan page 103). Transcribed from the printed listing; decimal and
; octal (B suffix) operands as printed.
        ORG 0x800

BEGIN   LAI 15
        OUT 10B
        OUT 11B
        OUT 12B
        OUT 13B
        OUT 14B
        OUT 15B
        OUT 16B
        OUT 17B
        CAL DELAY
        CAL DELAY
        CAL DELAY
        CAL DELAY
        XRA
        OUT 10B
        OUT 11B
        OUT 12B
        OUT 13B
        OUT 14B
        OUT 15B
        OUT 16B
        OUT 17B
        LCI 210
        LLI 252B
        LHI 0
CSTEST  LAH
        OUT 10B
        LAL
        OUT 11B
        XRA
        LMA
        CAL DELAY
        CAL DELAY
        INH
        INC
        JFZ CSTEST
        JMP BEGIN

DELAY   LDI 0
D1      IND
        JFZ D1
        RET

        END
