# AMD-640 system controller specification

Source: data sheet 21090C (section and table numbers below refer to it).

## Interfaces

`amd640_top`: a 64-bit host transaction port (request held until
acknowledge, byte enables, I/O or memory, `host_boff` for a PCI retry
backoff), FPM/EDO/SDRAM pins with check bytes, a PCI initiator with
arbiter, and `serr_n`. `amd640_l2` is a separate module with tag and data
SRAM ports and a refill port.

## Function

| Unit | Module | Behaviour |
|---|---|---|
| Configuration | `amd640_cfg` | Mechanism #1 at CF8h/CFCh; device 0 registers 00h-7Fh with per-bit read/write and write-1-to-clear masks |
| Decode | `amd640_decode` | 1 GB DRAM window, bank ending addresses 5Ah-5Fh, shadow RAM 61h-63h, VGA window, SMM redirection, memory holes, non-cacheable regions 54h-57h, BIOS cacheability and write protect 52h |
| DRAM | `amd640_dram_ctrl`, `amd640_ma_map` | Six banks, MA multiplexing of table 7-6, FPM/EDO/SDRAM cycles with 64h/66h/67h/6Ch timing |
| Refresh | `amd640_refresh` | CAS-before-RAS or auto refresh every 16 x 6Ah HCLKs; 6Bh burst of four |
| ECC | `amd640_ecc` | SEC-DED over 64 bits, status in 6Fh, SERR# enables in 6Eh |
| L2 | `amd640_l2` | Direct mapped, 32-byte lines, 256 KB to 2 MB, write-back or write-through, initialisation modes |
| PCI | `amd640_pci_initiator` | Single data phase, DEVSEL# master abort, target abort, retry limits of 72h |
| Arbiter | `amd640_arbiter` | Four PCI masters, PREQ#, processor; fixed or rotating; bus timeout |

## Assumption ledger

| Id | Assumption | Why |
|---|---|---|
| A1 | Command register resets to 0017h | Bit descriptions; the summary table says 0007h |
| A2 | 50h resets to 20h and 71h to 20h | Bit descriptions; the summary table says 00h |
| A3 | 59h resets to 05h | Table default |
| A4 | Status bits 12 and 13 (07h) are write-1-to-clear | Bit 13 is also described read-only |
| A9 | 64 Mbit SDRAM uses the "Rev D" address map row | Table 7-6 lists more than one |
| A10 | Every DRAM access closes its page | Open-page and idle-close policies are not modelled |
| A11 | The ECC matrix is an extended Hamming code | The data sheet gives no matrix; stored check bytes will not match silicon |

## Data-sheet contradictions and gaps

- "Non-existent registers read FFh" conflicts with reserved registers listed
  as 00h; this model reads 00h.
- The text on cacheability of banks 2-4 with the "10 + modify" tag mode can be
  read two ways; it is **not implemented**.
- The BIOS note writes reserved bits (65h = A4h reads A0h here).
- Which ID, revision and reserved bits real silicon returns is unverified.

## Not modelled

Socket 7 pin protocol, bursts and pipelining; a connection between the L2 and
the top level; PCI-master accesses to DRAM and their snooping; posted write
buffers; open-page DRAM modes; suspend refresh; clock control; electrical
timing.
