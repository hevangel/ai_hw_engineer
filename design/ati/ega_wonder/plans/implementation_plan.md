# Implementation plan: ATI EGA Wonder

Issue: [#517](https://github.com/hevangel/ai_hw_engineer/issues/517). Target: the original 1987 board (P/N 16892 rev 1, BIOS v4.03). The EGA Wonder 800+ register set (spec 5.2-5.6) is out of scope.

## Phase 0: specification (done, with open items)

Board, chips and ROM identified (spec 1.1, 5.7). ATI register file at 2C8h/2C9h and the SoftSense NMI trap recovered from BIOS v4.03 and checked with ATI software (spec 5.8-5.11). Open: gate-array part number, C&T 82C431-434 datasheets, the real trap conditions (spec 5.10 open question).

## Phase 1a: ATI gate array (done)

`src/ati_egaw_gate.sv`: ATI index/data ports (2C8h/2C9h, or 3C8h/3C9h with jumper P6), 48-byte register file, read-back aliases 0Ah/2Eh, FIFO count at 2Ch, six-entry trap FIFO at 20h-2Bh with port codes, NMI raised on a trapped write and released by the 01h re-arm pulse, write-block output to the EGA, snoops of the 6845 index (08h) and of the write-only sequencer and graphics-controller indices (09h, 06h), and clock-select bit 2 (01h bit 6). Every rule the ROM does not pin down is an ASSUMPTION with a ledger entry (A8, A9, A11, A12).

## Phase 1b: card top (done)

`src/ati_ega_wonder.sv`: gate array + IBM EGA model (by link) + ATI ROM; frame checks in spec 5.13.

## Phase 1c: clocks and monitor conversion (not started)

Clock generator (48.771/54 MHz, 01h b6, sequencer 1 b7; A11) so 132-column and MultiSync modes can be frame-checked, then the monitor conversion paths (double scan, RGB interlace, TTL shade map, composite).

## Phase 2: verification

Done for the gate array: lint, formal prove and cover, synthesis, and the 64 ROM/software checks run with the RTL as the card (`scripts/run_all.sh`), with RTL mutations caught. Still to do for Phase 1b: frame-level comparison against an independent model, and authentic DOS software beyond ATI's utilities.

## Phase 3: report and index

Results and limits in `report/final_report.md`; design index and ATI family table updated at each checkpoint.
