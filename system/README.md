# Systems

Functional reconstructions of complete historical *systems*, built from the
chip designs in [`design/`](../design/). Where a chip design is a component,
a system wires real chips together, runs authentic firmware/peripherals, and
exposes a human interface: hardware in RTL simulation, a web front panel,
and a host bridge for external storage, media and user input.

| System | Year | Chips used | Folder |
|---|---|---|---|
| DEC PDP-11/20 (Am29xx bit-slice reconstruction; boots First Edition UNIX and compiles C) | 1970 | 4× Am2901, Am2910, up to 28K×16 memory, KL11 console, KW11-L clock, PC11 paper tape, LP11 line printer, KE11-A EAE, RF11 and RK11 disks with NPR, DC11 with terminals on its lines, TC11 DECtape; an optional PDP-11/40 build with KT11-D memory management, the KJ11-A stack limit, and the KE11-E EIS and KE11-F FIS in stepping microcode | [pdp11_am29xx/](pdp11_am29xx/) |
| DEC PDP-10 KA10 (Am29xx bit-slice reconstruction; runs DEC's KA10 diagnostics) | 1967 | 9× Am2901, Am2910, 16K-256K×36 core, 16 fast-memory ACs, KA10 floating point, PI, relocation, console TTY | [pdp10_am29xx/](pdp10_am29xx/) |
| DEC PDP-8 (Am29xx bit-slice reconstruction; runs DEC's MAINDEC-8E diagnostics and FOCAL, 1969) | 1965 | 3× Am2901, Am2910, 4K×12 core, ASR-33 console, paper tape, line printer, clock, RX8E, RK8E, TM8E, TC08 DECtape | [pdp8_am29xx/](pdp8_am29xx/) |
| DEC PDP-7 (Am29xx bit-slice reconstruction) | 1964 | 5× Am2901, Am2910, 32K×18 core, Type 177 EAE, teleprinter, paper tape, clock, Type 24 drum, Type 647 printer, Type 550 DECtape with eight drives, Type 340 display; runs DEC's MAINDEC 701 and CONTEST II tapes | [pdp7_am29xx/](pdp7_am29xx/) |
| DEC PDP-1 (Am29xx bit-slice reconstruction; runs Spacewar! 3.1) | 1959 | 5× Am2901, Am2910, 4K-64K×18 core, Type 30 display with light pen and control boxes, paper tape, typewriter, 16-channel sequence break, line printer, clock, Type 23 and 24 drums, Type 550 DECtape | [pdp1_am29xx/](pdp1_am29xx/) |
| MITS Altair 8800 | 1975 | Intel 8080, 88-SIO, front panel, 16 KiB RAM | [altair_8800/](altair_8800/) |
| Space Invaders arcade | 1978 | Intel 8080, hardware shift register, 8 KiB ROM, 1 KiB RAM + 7 KiB VRAM | [space_invaders/](space_invaders/) |
| Apple IIe functional virtual platform | 1983 | NMOS 6502, IIe MMU, IOU, timing PAL, 128 KiB RAM | [apple_iie/](apple_iie/) |
| Apple II revision-0 (functional; fidelity validation ongoing) | 1977 | MOS 6502 plus 82 support IC packages | [apple_ii/](apple_ii/) |
| BUSICOM 141-PF printing calculator | 1971 | 4004, 5×4001, 2×4002, 3×4003 | [busicom_141pf/](busicom_141pf/) |
| Datapoint 2200 Version I (discrete-TTL serial processor from the original drawings; boots CTOS 3.2 and Datapoint's diagnostics from cassette) | 1970 | No CPU chip: 74xx registers and control, 1405-type recirculating memory, display, keyboard and cassette logic | [datapoint_2200/](datapoint_2200/) |
| Micral N | 1973 | Intel 8008, 16 KiB memory, I/O bus | [micral_n/](micral_n/) |
| Intel SIM8-01 | 1972 | Intel 8008-1, PROM sockets (1702), 1101 RAM, ASR-33 TTY, input/output ports | [intel_sim8_01/](intel_sim8_01/) |
| Mark-8 (Radio-Electronics "Personal Minicomputer") | 1974 | Intel 8008, address/manual-control board, 4 KiB 1101 RAM, input multiplexer, 7 output latches, LED display, front panel | [mark_8/](mark_8/) |
| SCELBI 8B (SCELBAL BASIC + Shooting Stars) | 1975 | Intel 8008, 16 KiB RAM, bit-banger serial console | [scelbi_8b/](scelbi_8b/) |
| SCELBI 8H (manual diagnostic + light flasher; 4 KiB profile of the shared SCELBI board) | 1974 | Intel 8008, 4 KiB RAM (no memory-expansion card), bit-banger serial console | [scelbi_8h/](scelbi_8h/) |
| IBM PC 5150 | 1981 | 8088 bus adapter/shared 8086 EU, 8259, 8253, 8255, 8237, 8272, CGA | [ibm_pc/](ibm_pc/) |
| IBM PC XT 5160 | 1983 | 8088, 8087, 256 KiB RAM, CGA, IBM/Xebec 10 MB fixed disk | [ibm_pc_xt_5160/](ibm_pc_xt_5160/) |
| IBM PC AT 5170 (partial machine; the VGA machine with AT keyboard, diskette adapter and DMA boots IBM PC DOS 3.00 from diskette (`DIR`, file write, warm reboot and readback) and runs the IBM PC's PC DOS 1.00 and 2.00 diskette workloads with the same results as the 8088 machines; no fixed disk yet) | 1984 | Intel 80286, 8254, 2× 8259, 2× 8237 (DMA), 74LS612 page registers, 8042 with IBM firmware, MC146818, IBM EGA or VGA, 8272 on the IBM diskette adapter | [ibm_pc_at_5170/](ibm_pc_at_5170/) |
| Commodore 64 (PAL cycle-exact vs VICE; NTSC functional) | 1982 | MOS 6510, 6569/6567 VIC-II, 6581 SID, 2×6526 CIA, 906114-01 PLA, 64 KiB DRAM | [commodore_64/](commodore_64/) |
| IBM PS/2 Model 30 | 1987 | Native 8086, planar gate arrays, 8259, 8253, 8237, 8272, MM58167-compatible RTC, MCGA, integrated DBA fixed-disk controller | [ibm_ps2_model30/](ibm_ps2_model30/) |
| Nintendo Entertainment System (NTSC/PAL) | 1983 | Ricoh 2A03/2A07 CPU+APU, 2C02/2C07 PPU, 2 KiB RAM, CIRAM, NROM/MMC1/UxROM/CNROM cartridges, two pads | [nes/](nes/) |
| Sega SG-1000 (NTSC) | 1983 | Z80, TMS9918A with 16 KiB VRAM, SN76489AN, 1 KiB RAM, cartridge slot, two joypads | [sega_sg_1000/](sega_sg_1000/) |
| Super Nintendo Entertainment System (NTSC/PAL) | 1990 | Ricoh 5A22 (65C816) CPU, 5C77/5C78 PPUs, Sony S-SMP (SPC700) and S-DSP, 128 KiB work RAM, 64 KiB VRAM and audio RAM, LoROM/HiROM cartridges, two pads | [snes/](snes/) |
| IBM System/360 Model 20 (2020 16-bit functional RTL system) | 1966 | Authentic 16-bit Model 20 CPU (`R8..R15`, 32-bit PSW, `BAS`/`BASR`), 16 KiB core, 2020 control panel, integrated 2560 MFCM & 2203 printer | [ibm_s360_model20/](ibm_s360_model20/) |
| IBM System/360 Model 22 (2022E functional RTL system) | 1971 | Shared S/360 CPU + Channel Subsystem, 32 KiB core storage, Ch 0 Mux + Ch 1 Sel (2540, 1403, 1052, 2311) | [ibm_s360_model22/](ibm_s360_model22/) |
| IBM System/360 Model 25 (2025E functional RTL system) | 1968 | Shared S/360 CPU + Channel Subsystem, 48 KiB core storage, integrated attachments + dual 2311 disks | [ibm_s360_model25/](ibm_s360_model25/) |
| IBM System/360 Model 30 (2030F functional RTL system) | 1965 | Shared S/360 CPU + Channel Subsystem (140 ops), 64 KiB core storage, 2030 control panel, 2540 reader/punch, 1403 printer, 1052 console, 2400 tape, 2311 disk | [ibm_s360_model30/](ibm_s360_model30/) |
| IBM System/360 Model 40 (2040G functional RTL system) | 1965 | Shared S/360 CPU + 3-Channel Subsystem, 128 KiB core storage, 2540, 1403, 1052, 2702/2741, 2× 2311 disks, 2× 2400 tapes | [ibm_s360_model40/](ibm_s360_model40/) |
| IBM System/360 Model 44 (2044G scientific functional RTL system) | 1966 | Shared S/360 CPU + scientific FP, 128 KiB core storage, Ch 0 Mux + dual 2311 disks + 2400 tape | [ibm_s360_model44/](ibm_s360_model44/) |
| IBM System/360 Model 50 (2050G functional RTL system) | 1965 | Shared S/360 CPU + 3-Channel Subsystem (Ch 0 Mux + Ch 1/2 Selectors), 128 KiB core storage, 2050 control panel, 2540 reader/punch, 1403 printer, 1052 console, 2× 2311 disks, 2× 2400 tapes | [ibm_s360_model50/](ibm_s360_model50/) |
| IBM System/360 Model 65 (2065 functional RTL system) | 1965 | Shared S/360 CPU + 3-Channel Subsystem, 128 KiB sim core, 2540, 1403, 1052, 2702/2741, 2× 2311 disks, 2× 2400 tapes | [ibm_s360_model65/](ibm_s360_model65/) |
| IBM System/360 Model 67 (2067 virtual-memory functional RTL system) | 1966 | Shared S/360 CPU + 24-bit DAT & 8-entry TLB (`ibm_s360_dat`), 128 KiB sim core, 3 channels, 2702/2741 timesharing | [ibm_s360_model67/](ibm_s360_model67/) |
| IBM System/360 Model 75 (2075 scientific functional RTL system) | 1966 | Shared S/360 CPU + 3-Channel Subsystem, 128 KiB sim core, scientific FP, 2540, 1403, 1052, 2702/2741, 2× 2311, 2× 2400 | [ibm_s360_model75/](ibm_s360_model75/) |
| IBM System/360 Model 85 (2085 cached functional RTL system) | 1969 | Shared S/360 CPU + write-through High-Speed Buffer Storage (`ibm_s360_cache`), 128 KiB sim core, 3 channels, 2702/2741 | [ibm_s360_model85/](ibm_s360_model85/) |
| IBM System/360 Model 91 (2091 Tomasulo OOO functional RTL system) | 1967 | Shared S/360 CPU + Tomasulo out-of-order FP unit (`ibm_s360_tomasulo_fp`), 128 KiB sim core, 3 channels, 2702/2741 | [ibm_s360_model91/](ibm_s360_model91/) |
| IBM System/360 Model 95 (2095 NASA Goddard functional RTL system) | 1968 | Shared S/360 CPU + Tomasulo out-of-order FP unit (`ibm_s360_tomasulo_fp`), 128 KiB sim core, 3 channels, 2702/2741 | [ibm_s360_model95/](ibm_s360_model95/) |
| IBM System/360 Model 195 (2195 flagship functional RTL system) | 1971 | Shared S/360 CPU + High-Speed Buffer Storage (`ibm_s360_cache`) + Tomasulo OOO FP (`ibm_s360_tomasulo_fp`), 128 KiB sim core, 3 channels, 2702/2741 | [ibm_s360_model195/](ibm_s360_model195/) |
| Intel486 on the 420TX PCI chipset (test board; boots FreeDOS with the Bochs BIOS) | 1992 | 486 reference model, 82424TX, 82378IB | [saturn_486/](saturn_486/) |

Each web front panel includes a **Tutorial** link. Open it alongside the
machine for an architecture lesson, an exercise and a worked answer.

## Configurable x86 labs

Run with `--rtl` for the repository CPU and ISA designs, diagnostic ROM
and downloadable VCD bus trace. The same panel offers a QEMU engine with
SeaBIOS and floppy boot. Dates identify the CPU family debut.

| CPU family | First year | Board profile | System |
|---|---|---|---|
| 486 | 1989 | Socket 3, ISA, 16 MiB | [Generic 486](generic_486/) |
| Pentium | 1993 | Socket 4 RTL with ISA or Socket 7 QEMU with ISA and PCI, 32 MiB | [Generic Pentium](generic_pentium/) |

## Historical references

The requested Atari 2600 reconstruction is tracked in the
[MOS series ledger](../plans/mos_historical_series.md); the Commodore 64,
Nintendo NES and Super Nintendo are implemented (the C64 overview is below).

The PDP-8 reconstruction is dated 1965 with an $18,500 introduction price per
[Doug Jones's PDP-8 FAQ](https://homepage.divms.uiowa.edu/~jones/pdp8/faqs/).
It is built from later Am2901/Am2910 bit-slice parts, which the original machine
did not use; its profile, assumption ledger and verification boundaries are in
the [system overview](pdp8_am29xx/README.md).

Each `system/<name>/` folder follows the chip-design layout (`spec/`,
`plans/`, `src/`, `tb/`, `scripts/`, `report/`) plus `host/` (web app and
storage/media bridge). [HOST.md](HOST.md) defines how the web panel
connects to the RTL simulator and records the port registry and a
performance audit; new panels use the shared [`_shared/sim_host.py`](_shared/sim_host.py). The `spec/` folder records reference provenance;
generated artifacts and copyrighted firmware downloads stay in ignored
`work/` directories where required by the individual system's manifest.

Run `./scripts/new_system.sh <system_name>` from the repository root to copy
the shared scaffold. Use the [system README template](TEMPLATE.md) for system overviews. Each
system README includes a **Web interface and waveform** section with a real
browser screenshot showing captured signals where supported, or an explicit
note identifying the missing web-interface or waveform feature. Screenshot
assets live in each system's `assets/` folder.

The SG-1000 year follows the [SG-1000 history](https://en.wikipedia.org/wiki/SG-1000) (Japan, 15 July 1983). Its MAME comparison and limits are in the [system overview](sega_sg_1000/README.md).

The Micral N year follows the [Computer History Museum catalog](https://www.computerhistory.org/revolution/artifact/297/1147). Its reconstruction and documented limits are in the [system overview](micral_n/README.md).

The Intel SIM8-01 year follows the MCS-8 User's Manual (Rev 2, Nov 1972, which documents the board and its Oct 1972 modification note). Its original monitor and example-program firmware (transcribed from the manuals), reconstruction status and limits are in the [system overview](intel_sim8_01/README.md).

The SCELBI 8B year (1975) follows SIMH's SCELBI notes ("a SCELBI-8B from about 1975"); the 8H predecessor was announced in March 1974 (QST). Its reconstruction, the authentic SCELBAL boot, and documented limits are in the [system overview](scelbi_8b/README.md).

The IBM PC year follows [IBM's manufacturer history](https://www.ibm.com/history/personal-computer).
Its original BIOS/BASIC/PC DOS firmware, RTL hardware, front panel, CPU waveform viewer and functional
boundaries are described in the [system overview](ibm_pc/README.md).

The Altair 8800 year follows the [Popular Electronics January 1975
announcement](https://www.americanradiohistory.com/hdgrpx/Popular-Electronics/70s/Popular-Electronics-1975-01.pdf).
Its no-ROM front-panel operation, original 4K BASIC 3.2 boot through the
88-SIO tape reader and functional boundaries are described in the
[system overview](altair_8800/README.md).

Space Invaders is dated 1978 (Taito; Midway licensed release the same
year). Its original-ROM attract/coin/play regression, two 60 Hz RST
interrupts, hardware shift register and independent-oracle agreement are
described in the [system overview](space_invaders/README.md).

The original Model 30's 1987 introduction and 8086/MCGA configuration follow
IBM's [Technical Reference scan](../references/model30tr.pdf) (with a [clean text extraction](ibm_ps2_model30/spec/reference/model30tr.txt)) and the [IBM archive](https://www.ibmfiles.com/ibmfiles/ps2/25/model30tr.pdf)
and [April 1987 product reference](https://bitsavers.org/pdf/ibm/pc/PS2_and_IBM_PC_Product_Reference_Version_4.0_Apr87.pdf).
Its native 8086 bus, planar devices, 720K media and waveform viewer are in
the [Model 30 overview](ibm_ps2_model30/README.md).

The Commodore 64 year follows MAME's [c64.cpp at a pinned commit](https://github.com/mamedev/mame/blob/41a494b6ef80adc924ccb2bdba1ee69580276e0c/src/mame/commodore/c64.cpp)
(year only). Its original BASIC/KERNAL boot, cycle-exact PAL agreement with
VICE x64sc, NTSC discrepancy and functional boundaries are described in the
[system overview](commodore_64/README.md).

## Early computers under development

These standalone RTL studies use no processor chips. Each folder includes an operator tutorial, an example and a captured signal trace. [Shared launch and verification notes](_shared/early/README.md) describe the limits.

| System | Target year | Current demonstration | Folder |
|---|---|---|---|
| [Zuse Z3](zuse_z3/) | 1941 | Rojas polynomial film | [zuse_z3/](zuse_z3/) |
| [Colossus](colossus/) | 1944 | Tape transport only | [colossus/](colossus/) |
| [Harvard Mark I / IBM ASCC](harvard_mark_i/) | 1944 | Teaching example | [harvard_mark_i/](harvard_mark_i/) |
| [ENIAC](eniac/) | 1945 | 1946 diagnostics, 85-card multiplier run, gang punch, three function tables, division and square root | [eniac/](eniac/) |
| [Manchester Baby / SSEM](manchester_baby/) | 1948 | Revised factor program | [manchester_baby/](manchester_baby/) |
| [EDSAC](edsac/) | 1949 | Initial Orders 1 and Squares tape | [edsac/](edsac/) |
| [Manchester Mark 1](manchester_mark_1/) | 1949 | Teaching example | [manchester_mark_1/](manchester_mark_1/) |
| [IAS machine](ias_machine/) | 1951 | Teaching example | [ias_machine/](ias_machine/) |
| [EDVAC](edvac/) | 1951 | Teaching example | [edvac/](edvac/) |
| [Whirlwind I](whirlwind_i/) | 1951 | Adapted plotting program | [whirlwind_i/](whirlwind_i/) |
| [UNIVAC I](univac_i/) | 1951 | Teaching example | [univac_i/](univac_i/) |
| [LEO I](leo_i/) | 1951 | Teaching example | [leo_i/](leo_i/) |
| [IBM 701](ibm_701/) | 1952 | Teaching example | [ibm_701/](ibm_701/) |
| [IBM 650](ibm_650/) | 1953 | Drum scheduling and adapted SOAP table | [ibm_650/](ibm_650/) |
| [IBM 704](ibm_704/) | 1954 | Teaching example | [ibm_704/](ibm_704/) |
| [Manchester Transistor Computer](manchester_transistor/) | 1953 | Drum scheduling study | [manchester_transistor/](manchester_transistor/) |
| [Bell Labs TRADIC](tradic/) | 1954 | Programmable serial arithmetic | [tradic/](tradic/) |
| [MIT TX-0](tx_0/) | 1956 | MIT input routine | [tx_0/](tx_0/) |
| [MIT TX-2](tx_2/) | 1958 | Lincoln Writer simulator example | [tx_2/](tx_2/) |
| [IBM 1401](ibm_1401/) | 1959 | Van Snyder’s card lister | [ibm_1401/](ibm_1401/) |
| [IBM 7090](ibm_7090/) | 1959 | IBM manual Figure 94 | [ibm_7090/](ibm_7090/) |
| [CDC 1604](cdc_1604/) | 1960 | Indexed order pair | [cdc_1604/](cdc_1604/) |
| [Ferranti Atlas](ferranti_atlas/) | 1962 | Chilton B-line loop and paging | [ferranti_atlas/](ferranti_atlas/) |
