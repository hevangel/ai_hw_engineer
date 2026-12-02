# Xilinx XC2000 Logic Cell Array family

Canonical issue: [hevangel/ai_hw_engineer#323](https://github.com/hevangel/ai_hw_engineer/issues/323).
One family folder; one native member sub-issue and one member subfolder per physical chip.
Speed, temperature and low-voltage grades of one chip share its member.

| Chip | Member issue | Implementation / sourced history |
| --- | --- | --- |
| XC2064 (incl. -1/-2, -50..-130 grades, XC2064L) | [#343](https://github.com/hevangel/ai_hw_engineer/issues/343) | [xc2064](xc2064/README.md): complete chip (configuration, memory, CLBs, IOBs, interconnect), verified against XACT TEST1, nine further XACT bitstreams and pin-level designs |
| XC2018 | not yet created | planned: 100-CLB (10 x 10), 74-I/O member with 197 frames (1986 Design Handbook; XC2000 data sheet) |

Family facts (Xilinx 1986 *Programmable Gate Array Design Handbook*; XC2000 data sheet):
both members use the same tile, configuration format (preamble, 24-bit length count, frames
of 71 data bits) and configuration modes; they differ in array size, I/O count and frame
count (160 vs 197). Historical dates, source qualifications and verification limits are in
the member READMEs and the [design index](../README.md).
