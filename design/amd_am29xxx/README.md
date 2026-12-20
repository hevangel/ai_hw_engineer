# AMD Am29xxx series (29K RISC, Am29300/Am29C300, Am295xx)

Canonical issue: [#126](https://github.com/hevangel/ai_hw_engineer/issues/126).
One family folder and one series card; one native member sub-issue and one
member subfolder per physical chip. The card tracks three documented device
groups as distinct contracts: the 29K RISC processors, the Am29300/Am29C300
microprogrammable family, and the Am295xx signal-processing support devices.
Member evidence dates each device from its own sources; the 1985 Am29300
Family Handbook anchors the earliest documented subgroup.

| Chip | Member issue | Implementation / sourced history |
| --- | --- | --- |
| am29000 | [#158](https://github.com/hevangel/ai_hw_engineer/issues/158) | [am29000](members/am29000/README.md) (Stages 1–4 oracle + nanochess/G11 boot ROM PASS, SBY bmc/prove/cover PASS, Yosys synth clean) |
| am29005 | [#228](https://github.com/hevangel/ai_hw_engineer/issues/228) | [am29005](members/am29005/README.md) (4-stage oracle + G11 boot ROM PASS, SBY bmc/prove/cover PASS, Yosys synth clean) |
| am29027 | [#159](https://github.com/hevangel/ai_hw_engineer/issues/159) | implemented (ALU differential 250k+ randomized-sign cases clean; bus lockstep 2740/2740 TEST PASSED): members/am29027 |
| am29030 | [#160](https://github.com/hevangel/ai_hw_engineer/issues/160) | [am29030](members/am29030/README.md) (8 KB 2-way I-cache + JTAG + G11 boot ROM PASS, SBY bmc/prove/cover PASS, Yosys synth clean) |
| am29035 | [#161](https://github.com/hevangel/ai_hw_engineer/issues/161) | [am29035](members/am29035/README.md) (4 KB direct-mapped I-cache + JTAG + G11 boot ROM PASS, SBY bmc/prove/cover PASS, Yosys synth clean) |
| am29040 | [#162](https://github.com/hevangel/ai_hw_engineer/issues/162) | [am29040](members/am29040/README.md) (8 KB I-cache + 4 KB D-cache + HW mul + JTAG + G11 boot ROM PASS, SBY bmc/prove/cover PASS, Yosys synth clean) |
| am29050 | [#163](https://github.com/hevangel/ai_hw_engineer/issues/163) | [am29050](members/am29050/README.md) (IEEE-754 SP/DP FPU 957/957 + 1 KB BTC + Monitor/IBP + G11 boot ROM PASS, SBY bmc/prove/cover PASS, Yosys synth clean) |
| am29200 | [#164](https://github.com/hevangel/ai_hw_engineer/issues/164) | [am29200](members/am29200/README.md) (32-bit MCU: ROM/DRAM/PIA/2-ch DMA/16b PIO/Centronics/Serial/Video/JTAG + G11 PASS, SBY PASS, Yosys clean) |
| am29202 | [#229](https://github.com/hevangel/ai_hw_engineer/issues/229) | [am29202](members/am29202/README.md) (32-bit MCU: IEEE-1284-1994 Compat/Nibble/Byte/ECP + 12b PIO + JTAG + G11 PASS, SBY PASS, Yosys clean) |
| am29205 | [#165](https://github.com/hevangel/ai_hw_engineer/issues/165) | [am29205](members/am29205/README.md) (16-bit bus MCU: 8b PIO + 2 PIA CS + JTAG + G11 PASS, SBY PASS, Yosys clean) |
| am29240 | [#166](https://github.com/hevangel/ai_hw_engineer/issues/166) | [am29240](members/am29240/README.md) (4 KB I-cache + D-cache + HW mul + MMU + 4-ch DMA + Video + JTAG + G11 PASS, SBY PASS, Yosys clean) |
| am29243 | [#167](https://github.com/hevangel/ai_hw_engineer/issues/167) | [am29243](members/am29243/README.md) (4 KB I-cache + D-cache + HW mul + MMU + 4-ch DMA, no Video + JTAG + G11 PASS, SBY PASS, Yosys clean) |
| am29245 | [#168](https://github.com/hevangel/ai_hw_engineer/issues/168) | [am29245](members/am29245/README.md) (4 KB I-cache + MMU + 2-ch DMA + Video, no D-cache/HW mul + JTAG + G11 PASS, SBY PASS, Yosys clean) |
| am29323 | [#230](https://github.com/hevangel/ai_hw_engineer/issues/230) | [am29323](members/am29323/README.md) |
| am29325 | [#169](https://github.com/hevangel/ai_hw_engineer/issues/169) | [am29325](members/am29325/README.md) |
| am29331 | [#170](https://github.com/hevangel/ai_hw_engineer/issues/170) | [am29331](members/am29331/README.md) |
| am29332 | [#171](https://github.com/hevangel/ai_hw_engineer/issues/171) | [am29332](members/am29332/README.md) |
| am29334 | [#172](https://github.com/hevangel/ai_hw_engineer/issues/172) | [am29334](members/am29334/README.md) |
| am29337 | [#173](https://github.com/hevangel/ai_hw_engineer/issues/173) | [am29337](members/am29337/README.md) |
| am29338 | [#174](https://github.com/hevangel/ai_hw_engineer/issues/174) | [am29338](members/am29338/README.md) |
| am29434 | [#175](https://github.com/hevangel/ai_hw_engineer/issues/175) | [am29434](members/am29434/README.md) (shares am29334 RTL) |
| am29501 | [#182](https://github.com/hevangel/ai_hw_engineer/issues/182) | [am29501](members/am29501/README.md) |
| am29501A | [#231](https://github.com/hevangel/ai_hw_engineer/issues/231) | [am29501](members/am29501/README.md) (shares the am29501 contract; May 1987 A datasheet is the contract of record) |
| am29509 | [#232](https://github.com/hevangel/ai_hw_engineer/issues/232) | [am29509](members/am29509/README.md) |
| am29510 | [#183](https://github.com/hevangel/ai_hw_engineer/issues/183) | [am29510](members/am29510/README.md) |
| am29516 | [#233](https://github.com/hevangel/ai_hw_engineer/issues/233) | [am29516](members/am29516/README.md) |
| am29517 | [#234](https://github.com/hevangel/ai_hw_engineer/issues/234) | [am29517](members/am29517/README.md) |
| am29520 | [#184](https://github.com/hevangel/ai_hw_engineer/issues/184) | [am29520](members/am29520/README.md) |
| am29521 | [#185](https://github.com/hevangel/ai_hw_engineer/issues/185) | [am29521](members/am29521/README.md) |
| am29524 | [#235](https://github.com/hevangel/ai_hw_engineer/issues/235) | [am29524](members/am29524/README.md) |
| am29525 | [#236](https://github.com/hevangel/ai_hw_engineer/issues/236) | [am29525](members/am29525/README.md) |
| am29526 | [#237](https://github.com/hevangel/ai_hw_engineer/issues/237) | [am29526](members/am29526/README.md) |
| am29527 | [#238](https://github.com/hevangel/ai_hw_engineer/issues/238) | [am29527](members/am29527/README.md) |
| am29528 | [#239](https://github.com/hevangel/ai_hw_engineer/issues/239) | [am29528](members/am29528/README.md) |
| am29529 | [#240](https://github.com/hevangel/ai_hw_engineer/issues/240) | [am29529](members/am29529/README.md) |
| am29540 | [#241](https://github.com/hevangel/ai_hw_engineer/issues/241) | [am29540](members/am29540/README.md) |
| am29C323 | [#176](https://github.com/hevangel/ai_hw_engineer/issues/176) | [am29c323](members/am29c323/README.md) (shares am29323 RTL) |
| am29C325 | [#177](https://github.com/hevangel/ai_hw_engineer/issues/177) | [am29c325](members/am29c325/README.md) (shares am29325 RTL) |
| am29C327 | [#178](https://github.com/hevangel/ai_hw_engineer/issues/178) | [am29c327](members/am29c327/README.md) |
| am29C331 | [#179](https://github.com/hevangel/ai_hw_engineer/issues/179) | shares the am29331 RTL (CMOS process) |
| am29C332 | [#180](https://github.com/hevangel/ai_hw_engineer/issues/180) | [am29c332](members/am29c332/README.md) (shares am29332 RTL) |
| am29C334 | [#181](https://github.com/hevangel/ai_hw_engineer/issues/181) | [am29c334](members/am29c334/README.md) |

Historical dates, source qualifications and verification limits remain in
member READMEs and the [design index](../README.md). Different RTL models of
one chip share its member issue. A family grouping does not imply pin
compatibility or common motherboard use. Documented base/A revisions of one
part use one SystemVerilog source with an explicit revision selection and
separate verification contracts (Am29331/Am29331A timing-only delta noted in
the member spec).
