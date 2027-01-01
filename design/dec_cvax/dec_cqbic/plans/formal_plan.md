# DEC CQBIC Formal Plan

- `cqbic_bmc` (`mode bmc`, depth 8, `smtbmc yices`):
  - Verify `SCR`, `QBMBR`, and `IPCR` reserved bits remain zero.
  - Verify `SCR[15] == pwr_ok`.
  - Verify `DSER` W1C never spuriously asserts without an error event.
  - Verify map-window translation formula matches `{qbmbr[29:15], cpu_addr[14:2], 2'b00}` when CPU owns `mem_req`.
  - Verify DMA with `LMEAE=0` never issues `mem_req` and returns `dma_err`.
  - Verify `BR7 > BR6 > BR5 > BR4` strict IPL priority encoding.
- `cqbic_cover` (`mode cover`, depth 10, `smtbmc z3`):
  - Cover successful DMA translation (`DMA_MAP_RD -> DMA_MEM_ACC -> dma_ack && !dma_err`), `LMEAE=0` fault, invalid map entry (`!mem_rdata[31]`) fault, `DMAM` fault, Q22 `QNXM` fault, CPU map-window alias access, and `BR7` pre-empting `BR4`.
