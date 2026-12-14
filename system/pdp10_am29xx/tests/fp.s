; Floating point: every opcode and mode, rounding, long forms, scaling,
; normalization of unnormalized operands, exponent overflow/underflow and
; divide check (the flags are compared by the oracle at each step).
        LOC 1000
START GO
GO:     MOVE 1,X1
        FAD 1,X2
        MOVE 2,X1
        FADR 2,X3
        MOVE 3,X2
        FSBR 3,X1
        MOVE 4,X4
        FADL 4,X5
        MOVE 6,X1
        FMP 6,X3
        MOVE 7,X3
        FMPR 7,X4
        MOVE 10,X2
        FDV 10,X3
        MOVE 11,X3
        FDVR 11,X5
        MOVE 12,X1
        MOVE 13,X6
        FDVL 12,X2
        MOVE 1,X1
        FADRI 1,201400
        FMPRI 1,577400          ; times -0.75 (E,,0)
        MOVE 2,X2
        FSC 2,7
        FSC 2,-12.
        MOVE 3,UNN
        FAD 3,ZERO              ; normalizes
        MOVE 4,X1
        UFA 4,X3
        MOVE 5,X4
        DFN 5,X7
        MOVE 1,X1
        FADM 1,M1
        FSBB 1,M2
        FMPM 1,M3
        FDVB 1,M4
        MOVE 1,BIG
        FMP 1,BIG               ; exponent overflow
        JFCL 17,.+1
        MOVE 1,TINY
        FMP 1,TINY              ; underflow
        JFCL 17,.+1
        MOVE 1,X1
        FDV 1,ZERO              ; divide check: AC unchanged
        JFCL 17,.+1
        MOVE 1,X1
        FADR 1,HALF             ; round a tie
        MOVN 2,X1
        FADR 2,NHALF
        HALT .
X1:     FLT 1.5
X2:     FLT -3.25
X3:     FLT 0.1
X4:     FLT 1234.5678
X5:     FLT -0.000123
X6:     FLT 7.0E-9
X7:     FLT 2.0
UNN:    000400000123            ; unnormalized
ZERO:   0
M1:     FLT 10.0
M2:     FLT -2.5
M3:     FLT 3.0
M4:     FLT 0.7
BIG:    FLT 1.0E38
TINY:   FLT 1.0E-38
HALF:   000000000001            ; tiny addend
NHALF:  777777777777
