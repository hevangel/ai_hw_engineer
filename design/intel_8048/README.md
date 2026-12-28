# Intel 8048 / MCS-48 Microcontroller Family

**First introduced: 1976** (Intel *MCS-48 Microcomputer User's Manual*, Order No. `9800270D`).

Parameterized synthesizable SystemVerilog implementation of the Intel MCS-48 family (`8048`, `8049`, `8035`, `8748`) in [`src/intel_8048_core.sv`](src/intel_8048_core.sv):
- **8048** (`ROM_BYTES=1024, RAM_BYTES=64, EXT_ROM=0`)
- **8049** (`ROM_BYTES=2048, RAM_BYTES=128, EXT_ROM=0`)
- **8035** (`ROM_BYTES=1024, RAM_BYTES=64, EXT_ROM=1`, external program memory bus `pmem_addr_o`/`pmem_rdata_i`/`psen_n_o`)
- **8748** (same architectural contract as 8048 with EPROM)

## Why It Is Important

The Intel 8048 was Intel's first single-chip 8-bit microcontroller, powering the Magnavox Odyssey² / Philips Videopac G7000, IBM PC keyboard controller, and thousands of embedded instruments.

## Documents

- Specification & assumption ledger: [spec/spec.md](spec/spec.md)
- Verification report: [report/final_report.md](report/final_report.md)

## Verification

```sh
sh design/intel_8048/scripts/run_all.sh
```
