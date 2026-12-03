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

Milestones 1 and 2 of [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343):

- **Implemented:** configuration controller for all five modes (slave serial, master
  serial, master parallel low/high, peripheral), daisy chain, length-count start-up, abort,
  reprogram and power-down; the 160 x 71 configuration memory; all 64 CLBs and 58 IOBs; the
  programmable interconnect (switch matrices, PIPs, single-length segments, Long Lines, direct
  connections, GCLK/ACLK clock buffers, I/O edge clocks, CLB/IOB input multiplexers), all
  configured from that memory; readback (on command / once / never); the crystal
  oscillator on XTL1/XTL2 feeding ACLK; PLCC-68 pins. `xc2064` is the complete chip. An
  interconnect delay model calibrated against XACT drives a timing-simulation mode.
- **Verified:** XACT 5.1.0 TEST1.RBT loads bit-exactly in every mode with start-up at
  LC+1/LC+2/LC+3 (12,046/12,047/12,048 for LC 12,045), decodes in agreement with the XACT
  design TEST1.LCA (1,264/1,264 block checks), and every routed XACT net resolves to its
  driver (49/49); TEST1 and nine further XACT bitstreams agree with an independent union-find
  on all 442 interconnect sinks; four designs placed and routed on the chip run correctly
  from the pins (counter on GCLK with RESET, shift register on ACLK, combinational logic,
  three-state and latched I/O). 114 simulation checks, formal proofs and Yosys synthesis pass
  ([report](report/final_report.md)).
- **Readback, oscillator, delays:** readback returns the exact stored-cell sequence in every
  option mode; the oscillator clocks a counter at three crystal periods; the delay model fits
  XACT's 75 TEST1 net delays with 1.7 ns RMS (3.4 ns in cross-validation), and timing
  simulation reproduces the model's path delays.
- **Not modeled:** the reprogram-enable configuration option (bit position unpinned, A19),
  the storage-element states inside readback data (positions undocumented), oscillator analog
  behaviour, CLB/IOB delays in timing simulation. No electrical or silicon-equivalence claim
  is made.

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
`run_synth.sh`. `gen_cfg_map.py` regenerates `src/xc2064_cfg_map.sv` and `gen_routing.py`
regenerates `src/xc2064_route.sv` from `src/xc2064_graph.json`; `run_sim.sh` fails if either
is stale. `export_graph.py` re-exports the graph from a prjfreeman checkout.

## Sources

- Xilinx, *Programmable Gate Array Design Handbook*, 1st ed., 1986, XC2064/XC2018 data sheet
  ([bitsavers](https://bitsavers.org/components/xilinx/_dataBooks/1986_Xilinx_Programmable_Gate_Array_Design_Handbook_First_Edition.pdf)).
- Xilinx, *Programmable Gate Array Data Book*, 1988
  ([bitsavers](https://bitsavers.org/components/xilinx/_dataBooks/0010048-01_Programmable_Gate_Array_Data_Book_1988.pdf)).
- Xilinx, XC2000 Logic Cell Array Families data sheet
  ([bitsavers](https://bitsavers.org/components/xilinx/fpga/XC2000/XC2000FM.PDF)).
- Ken Shirriff, [Reverse-engineering the first FPGA chip, the XC2064](https://www.righto.com/2020/09/reverse-engineering-first-fpga-chip.html), 2020,
  and [shirriff/xc2064](https://github.com/shirriff/xc2064) (bit map by Geoff Body; XACT TEST1 files).
- Sebastian Wittlich, [swittlich/prjfreeman](https://github.com/swittlich/prjfreeman) (ISC): the
  `xc2064db` routing graph used for the interconnect.
- [rates37/openxc2064](https://github.com/rates37/openxc2064) (MIT): bitstreams generated with XACT.
- IEEE Spectrum, [Chip Hall of Fame: Xilinx XC2064 FPGA](https://spectrum.ieee.org/tech-history/silicon-revolution/chip-hall-of-fame-xilinx-xc2064-fpga).

## Roadmap ownership

Chip member [hevangel/ai_hw_engineer#343](https://github.com/hevangel/ai_hw_engineer/issues/343);
family tracker [hevangel/ai_hw_engineer#323](https://github.com/hevangel/ai_hw_engineer/issues/323).
The Rust synthesis/place/route/bitstream tools are a separate, later workstream.
