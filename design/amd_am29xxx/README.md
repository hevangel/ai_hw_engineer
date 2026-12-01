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
| am29005 | [#228](https://github.com/hevangel/ai_hw_engineer/issues/228) | planned: members/am29005 |
| am29027 | [#159](https://github.com/hevangel/ai_hw_engineer/issues/159) | implemented (ALU differential 250k+ randomized-sign cases clean; bus lockstep 2740/2740 TEST PASSED): members/am29027 |
| am29030 | [#160](https://github.com/hevangel/ai_hw_engineer/issues/160) | planned: members/am29030 |
| am29035 | [#161](https://github.com/hevangel/ai_hw_engineer/issues/161) | planned: members/am29035 |
| am29040 | [#162](https://github.com/hevangel/ai_hw_engineer/issues/162) | planned: members/am29040 |
| am29050 | [#163](https://github.com/hevangel/ai_hw_engineer/issues/163) | planned: members/am29050 |
| am29200 | [#164](https://github.com/hevangel/ai_hw_engineer/issues/164) | planned: members/am29200 |
| am29202 | [#229](https://github.com/hevangel/ai_hw_engineer/issues/229) | planned: members/am29202 |
| am29205 | [#165](https://github.com/hevangel/ai_hw_engineer/issues/165) | planned: members/am29205 |
| am29240 | [#166](https://github.com/hevangel/ai_hw_engineer/issues/166) | planned: members/am29240 |
| am29243 | [#167](https://github.com/hevangel/ai_hw_engineer/issues/167) | planned: members/am29243 |
| am29245 | [#168](https://github.com/hevangel/ai_hw_engineer/issues/168) | planned: members/am29245 |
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
