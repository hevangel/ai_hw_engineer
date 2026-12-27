# Test Plan — IBM System/360 Model 20

1. Verify `MANUAL` power-up and 2020 panel byte `STORE`/`DISPLAY`.
2. Execute 16-bit `LH`/`AH`, `BAS`/`BCR` subroutine call, integrated 2203 printer output, 2560 MFCM input, and `LPSW` Wait.
3. Verify `SYSTEM RESET` clears PSW and registers and returns to `MANUAL`.
