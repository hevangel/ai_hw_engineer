# Test Plan — IBM System/360 Model 25

1. **Power-up & Operator Control Panel**: Verify `MANUAL` lamp on reset, panel `STORE`/`DISPLAY`, card `LOAD` IPL (`0x00C`), and `STOP`.
2. **CPU & Channel I/O**: Execute a real System/360 program performing fixed-point arithmetic (`AR`), floating-point arithmetic (`LD`/`ADR`), and channel I/O (`SIO`/`TIO`) to the 1403 printer (`0x00E`), 1052 console (`0x01F`), and configured peripherals.
3. **Model-Specific Hardware**:
   - Verify unmapped storage beyond 48 KiB.
   - Verify direct core storage access.
   - 
   - 
