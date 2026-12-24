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
| `tb_system.cpp` pci_bus, pci_master, page_modes | Both chips on one bus: configuration and I/O over PCI, DMA into DRAM through the L2, open-page timing |
| ide_pio | Strobes, address, chip selects and data width on the IDE bus; disabled channel |
| ide_dma, isa_dma, udma | Data paths; Ultra DMA against a drive model written from ATA/ATAPI-4 with its own CRC |
| keyboard | Command set, translation, interrupts, A20 and reset |
| usb | Schedules built as a UHCI driver would: control transfer, short packet, NAK, STALL, babble, timeout, isochronous |
| `run_bios.sh` snoop ROM | `tb/snoop_test.S`: ISA DMA writes into a modified cache line and reads data held only in the cache |
| `run_bios.sh` boots | Bochs BIOS and VGA BIOS on the Pentium core: alone to "No bootable device", then after `tb/board_init.S` from an ATA disk (`tb/ata_disk.h`, `tb/boot_disk.S`) |
| `oracle/diff.py` | Register read-back against 86Box (every byte of five functions), 200 random shadow programmings, interrupt steering, scan code translation |

The test bench DRAM, PCI devices and drive are behavioural models written for
these tests. No coverage metrics are collected.
