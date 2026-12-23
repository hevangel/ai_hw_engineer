; A0800 Teletype and Tape Reader Control Program
; Source: Intel MCS-8 User's Manual, Rev 4, Nov 1973, Appendix V B
; (scan page 103). Transcribed from the printed listing.
;
; I/O assignments (manual section VII):
;   INP 0  bit 0 = DATA IN (TTY receiver line)
;   OUT 8  port 0 = LED/binary display
;   OUT 9  port 1 = TTY character display
;   OUT 10 port 2 = bit 0 DATA OUT (TTY transmit line)
;   OUT 11 port 3 = bit 0 READER CONTROL (paper tape reader relay)
        ORG 0x800

BEGIN   LAI 1
        OUT 12B
        XRA
        OUT 13B
        CAL TAPE
        JMP BEGIN

TAPE    LAI 1
        OUT 13B
        CAL TTYD1
        HLT
        CAL TTYD2
        XRA
        OUT 13B
        JMP TTYIN
        LCI 255
        XRC
        OUT 12B
        LEI 248
TTYIN   CAL TTYD1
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
        OUT 11B
        SUI 128
        LBA
        CAL TTYD1
        LAI 1
        OUT 12B
        RET

TTYD1   LDI 115
ST      IND
        JFZ ST
        RET

TTYD2   LDI 186
ST2     IND
        JFZ ST2
        RET

        END
