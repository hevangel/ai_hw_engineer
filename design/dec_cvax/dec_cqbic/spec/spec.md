# DEC CQBIC (`DC527` / `78711-GA`) Specification

## Overview

- **Part ID:** `DC527` (`78711-GA`, `21-25972-01` / `21-25972-02`, also cataloged as `DC256`).
- **Modules:** `dec_cqbic_pkg` (`src/dec_cqbic_pkg.sv`), `dec_cqbic` (`src/dec_cqbic.sv`).
- **Independent oracle:** Host SIMH `/usr/bin/vax` V3.8-1 (KA655) probed directly on `20080000..20080010`, `20001F40`, and map window `20088000..2008FFFF`.

## Register Map (SIMH KA655 Verified)

| Physical Address | Name | Reset | Mask / Semantics |
|---:|---|---:|---|
| `0x20080000` | `SCR` | `{16'd0, pwr_ok, 15'd0}` (`0x00008000` when `pwr_ok=1`) | RW mask `32'h0000_400C` (bits `14, 3, 2`); bit 15 (`POK`) reflects `pwr_ok` input |
| `0x20080004` | `DSER` | `32'h0000_0000` | W1C error flags: bit 7 `QNXM` (Q22 NXM), bit 5 `QBM` (`LMEAE=0` or invalid map entry), bit 4 `DMAM` (DMA memory error) |
| `0x20080008` | `QBEAR` | `32'h0000_0000` | Captures faulting Q22 byte address `{10'd0, qaddr[21:0]}` on `QNXM` or `QBM` |
| `0x2008000C` | `DEAR` | `32'h0000_0000` | Captures faulting system memory address `{2'd0, phys_addr[29:0]}` on `DMAM` |
| `0x20080010` | `QBMBR` | `32'h0000_0000` | RW mask `32'h1FFF_8000` (32 KB-aligned Q22 map base in physical RAM) |
| `0x20001F40` | `IPCR` | `16'h0000` | 16-bit RW mask `16'h0161` (bit 5 = `LMEAE` `0x0020`, plus bits `8, 6, 0`) |

## Address Decode & Forwarding

- **Map window alias (`0x20088000..0x2008FFFF`):** CPU reads/writes forward to the system memory port at `{qbmbr[29:15], cpu_addr[14:2], 2'b00}` (verified on SIMH KA655: `QBMBR=0x00080000`, write `0x80005678` at `0x20088008` aliases physical RAM `0x00080008`).
- **Q22 I/O page (`0x20000000..0x20001FFF`, excluding `0x20001F40`):** Forwards to `q22m_*` with `q22m_io = 1`, `q22m_addr = {9'h1FF, cpu_addr[12:0]}`.
- **Q22 memory window (`0x30000000..0x303FFFFF`):** Forwards to `q22m_*` with `q22m_io = 0`, `q22m_addr = cpu_addr[21:0]`.
- On `q22m_nxm`, latches `DSER[7]`, captures `QBEAR`, and asserts `cpu_err`.

## Q22 Scatter-Gather DMA FSM

- States: `DMA_IDLE`, `DMA_MAP_RD`, `DMA_MEM_ACC`.
- Rejects DMA immediately when `IPCR[5]` (`LMEAE`) is 0 (`DSER[5]`, `QBEAR`, `dma_err`).
- When `LMEAE == 1`, fetches 32-bit map entry from `{qbmbr[29:15], dma_qaddr[21:9], 2'b00}`.
- If map fetch returns `mem_err` or `mem_rdata[31] == 0` (invalid PTE), aborts with `DSER[5]`, `QBEAR`, `dma_err`.
- Otherwise translates `phys_addr = {mem_rdata[20:0], dma_qaddr[8:0]}` and performs the system memory access. On `mem_err`, sets `DSER[4]`, `DEAR`, and `dma_err`.
- DMA holds priority over CPU map-window accesses while in `DMA_MAP_RD` or `DMA_MEM_ACC` (CPU stalls via `cpu_ack = 0`).

## Interrupt Priority Encoder

- Encodes Q22 `br_irq[3:0]` (`[3]=BR7 .. [0]=BR4`) strictly `BR7 > BR6 > BR5 > BR4` into CVAX IPL: `5'h17, 5'h16, 5'h15, 5'h14` (`5'h00` when none asserted).

## Assumptions & Limitations

- `ASSUMPTION:` `QBEAR` stores `{10'd0, qaddr[21:0]}` and `DEAR` stores `{2'd0, phys_addr[29:0]}` as full aligned byte addresses rather than shifted page-frame fields, matching a clean system-level debug view.
- `ASSUMPTION:` `DSER` W1C mask covers `QNXM` (bit 7), `QBM` (bit 5), and `DMAM` (bit 4); other silicon-specific Q22 parity/grant-timeout bits are unmodeled in this synchronous interface.
- Electrical Q22-bus strobes (`BSYNC`/`BDIN`/`BDOUT`/`BRPLY`), BDCOK/BPOK analog debouncing, and 4-beat burst buffering are abstracted to synchronous request/ack handshakes.
