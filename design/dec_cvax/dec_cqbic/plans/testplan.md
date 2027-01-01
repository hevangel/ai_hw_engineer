# DEC CQBIC Test Plan

- Differential checks vs host SIMH `/usr/bin/vax` V3.8-1 (KA655):
  - `SCR` reset (`0x00008000`), write `0xFFFFFFFF` (`0x0000C00C`), write `0x0` (`0x00008000`), individual RW bits `0x0004/0x0008/0x4000`.
  - `DSER`, `QBEAR`, `DEAR` reset values (`0x0`).
  - `QBMBR` reset (`0x0`) and write `0xFFFFFFFF` (`0x1FFF8000`).
  - `IPCR` (`0x20001F40`) 16-bit reset (`0x0000`) and write `0xFFFF` (`0x0161`).
  - `QBMBR` map-window RAM aliasing (`QBMBR=0x00080000`, write `0x80005678` to `0x20088008` reads back identically at `0x00080008` and `0x20088008`).
- Directed RTL checks:
  - Q22 I/O forwarding (`0x20000000..0x20001FFF`) and Q22 memory forwarding (`0x30000000..0x303FFFFF`), plus `q22m_nxm` setting `DSER[7]` and `QBEAR`.
  - DMA scatter-gather read & write through valid map entry, verifying exact physical address translation.
  - DMA faults: `LMEAE=0` abort (`DSER[5]`, `QBEAR`), invalid map entry (`map[31]=0`, `DSER[5]`, `QBEAR`), system memory error (`DSER[4]`, `DEAR`).
  - CPU stall/arbitration while DMA FSM is busy.
  - `DSER` W1C clearing.
  - `BR4`–`BR7` priority encoding across all combinations.
