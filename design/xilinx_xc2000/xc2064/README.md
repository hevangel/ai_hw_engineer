# Xilinx XC2064: Logic Cell Array (first FPGA)

**First introduced: 1985.** Xilinx's press release XX-105, embargoed "until November 1,
1985" ([bitsavers](https://bitsavers.org/components/xilinx/fpga/XC2000/Xilinx_XC2064_Press_Release_OCR.pdf)),
introduces the XC2064 as "the first entry in Xilinx's logic cell array product line" with 64
configurable logic blocks and 58 I/O blocks, "available now" at $55-$80 with the $12,000 XACT
development system. Xilinx's later XC2000 data sheet also states "Introduced in 1985".

The XC2064 is the first commercial field-programmable gate array: an 8 x 8 array of
lookup-table logic blocks with flip-flops and a programmable interconnect, configured from
static RAM loaded at power-up. Unlike fuse- or EPROM-based PALs it could be tested before
programming and reconfigured in about 12 ms in the system. It is in IEEE Spectrum's Chip Hall
of Fame and its inventor, Ross Freeman, was inducted into the National Inventors Hall of Fame
in 2009. Member of the [XC2000 family](../README.md).

## Status

Milestone 1 of [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343):

- **Implemented:** configuration controller for all five modes (slave serial, master
  serial, master parallel low/high, peripheral), daisy chain, length-count start-up, abort,
  reprogram and power-down; the 160 x 71 configuration memory; all 64 CLBs and 58 IOBs
  decoded from that memory; PLCC-68 pins.
- **Verified:** the XACT 5.1.0 bitstream TEST1.RBT loads bit-exactly in every mode with
  start-up at LC-2/LC-1/LC; the CLB/IOB settings the RTL decodes from it agree with the XACT
  design TEST1.LCA in 1,264/1,264 checks; 39 simulation checks, formal proofs and Yosys
  synthesis pass ([report](report/final_report.md)).
- **Not yet implemented:** the programmable interconnect is not decoded from the bitstream;
  CLB/IOB block pins are exposed as ports and the testbench supplies connectivity. Readback
  and the crystal oscillator are not modeled. No timing, electrical or silicon-equivalence
  claim is made.

## Documents

- [Specification, bit encoding and assumption ledger](spec/spec.md)
- [Implementation plan](plans/implementation_plan.md)
- [Test plan](plans/testplan.md)
- [Formal plan](plans/formal_plan.md)
- [Verification report](report/final_report.md)
- [Reference sources](references/README.md)

## Running

From the repository root (needs network access once, to fetch the third-party reference
files into the ignored `work/refs`):

```sh
sh design/xilinx_xc2000/xc2064/scripts/run_all.sh
```

Individual steps: `run_lint.sh`, `run_sim.sh` (`quick` for TEST1 only), `run_formal.sh`,
`run_synth.sh`. `gen_cfg_map.py` regenerates `src/xc2064_cfg_map.sv`; `run_sim.sh` fails if
the committed map is stale.

## Sources

- Xilinx, *Programmable Gate Array Design Handbook*, 1st ed., 1986, XC2064/XC2018 data sheet
  ([bitsavers](https://bitsavers.org/components/xilinx/_dataBooks/1986_Xilinx_Programmable_Gate_Array_Design_Handbook_First_Edition.pdf)).
- Xilinx, *Programmable Gate Array Data Book*, 1988
  ([bitsavers](https://bitsavers.org/components/xilinx/_dataBooks/0010048-01_Programmable_Gate_Array_Data_Book_1988.pdf)).
- Xilinx, XC2000 Logic Cell Array Families data sheet
  ([bitsavers](https://bitsavers.org/components/xilinx/fpga/XC2000/XC2000FM.PDF)).
- Ken Shirriff, [Reverse-engineering the first FPGA chip, the XC2064](https://www.righto.com/2020/09/reverse-engineering-first-fpga-chip.html), 2020,
  and [shirriff/xc2064](https://github.com/shirriff/xc2064) (bit map by Geoff Body; XACT TEST1 files).
- IEEE Spectrum, [Chip Hall of Fame: Xilinx XC2064 FPGA](https://spectrum.ieee.org/tech-history/silicon-revolution/chip-hall-of-fame-xilinx-xc2064-fpga).

## Roadmap ownership

Chip member [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343);
family tracker [hevangel/ai_hw_engineer#323](https://github.com/hevangel/ai_hw_engineer/issues/323).
The Rust synthesis/place/route/bitstream tools are a separate, later workstream.
