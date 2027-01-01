# DEC CQBIC Implementation Plan

1. Define register addresses, masks, and `DSER` bits in `src/dec_cqbic_pkg.sv`.
2. Implement `src/dec_cqbic.sv` with `SCR`, `DSER`, `QBEAR`, `DEAR`, `QBMBR`, `IPCR`, map-window aliasing to system RAM, Q22 I/O & memory forwarding with `QNXM`, 3-state scatter-gather DMA FSM (`DMA_IDLE`/`DMA_MAP_RD`/`DMA_MEM_ACC`), and `BR7..BR4` priority encoder.
3. Verify with Verilator `-Wall`, SymbiYosys `read_slang` (`cqbic_bmc` depth 8, `cqbic_cover` depth 10), SIMH `/usr/bin/vax` V3.8-1 KA655 differential + directed DMA/Q22/IRQ simulation, and Yosys 0.71 `read_slang`.
