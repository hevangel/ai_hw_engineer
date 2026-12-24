# Test plan

Expected values are transcribed from the AMD documents into the test bench,
not taken from the RTL.

| Test (`tb/`) | Checks |
|---|---|
| nb_defaults, sb_config | Every configuration byte after reset |
| cfg_mechanism | CF8h/CFCh rules, type 1 cycles |
| enumeration | Bus 0 scan, class codes, BAR sizing and assignment, I/O enables, BIOS-note register settings |
| decode | Banks, shadow codes, VGA, SMM, holes, non-cacheable and BIOS regions |
| dram, refresh, ecc | Aliasing walk for every map type, timing, refresh counts, all 72 single-bit errors, double errors |
| pci, arbiter, l2 | Aborts, retries, grant order and timeout, random cache traffic |
| sb_legacy, sb_irq, sb_dma | Timer, CMOS, DMA pages and addresses, port 61h/92h, interrupt vectors |
| sb_ide, sb_usb_pm | PRD transfers both directions, UDMA CRC, UHCI registers, PM timer, SCI/SMI, sleep |
| `oracle/diff.py` | Register read-back against 86Box (every byte of five functions), 200 random shadow programmings, interrupt steering |

The test bench DRAM, PCI devices and drive are behavioural models written for
these tests. No coverage metrics are collected.
