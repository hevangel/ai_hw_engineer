# Test Plan — IBM System/360 Model 195

1. **Power-up & Operator Control Panel**: Verify `MANUAL` lamp on reset, panel `STORE`/`DISPLAY`, card `LOAD` IPL (`0x00C`), and `STOP`.
2. **CPU & Channel I/O**: Execute a real System/360 program performing fixed-point arithmetic (`AR`), floating-point arithmetic (`LD`/`ADR`), and channel I/O (`SIO`/`TIO`) to the 1403 printer (`0x00E`), 1052 console (`0x01F`), and 2702/2741 terminal (`0x040`).
3. **Model-Specific Hardware**:
   - Verify 128 KiB core storage.
   - Verify High-Speed Buffer Storage records both hits and misses.
   - 
   - Verify Tomasulo OOO completion (`ADR` before `DDR`) and RAW forwarding via CDB.
