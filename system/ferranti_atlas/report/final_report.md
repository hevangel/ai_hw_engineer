# Ferranti Atlas · functional study

[Issue #522](https://github.com/hevangel/ai_engineer/issues/522) · [Reference](https://www.curation.cs.manchester.ac.uk/atlas/)

```sh
system/ferranti_atlas/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh ferranti_atlas
```

Icarus Verilog 12 stopped at counter 3 after 1,030 steps with raw value `0x1f` at location 12. The controller takes two misses, transfers 1,024 words and hits on the third request. The test checks two transfers and 1,030 logical steps. Editing the first operand changes 31 to 39.

Locations 0–2 define a reference stream rather than Atlas instructions. One tick detects a miss. The controller copies one word per tick and retries after the final word. Tags are visible only after a full page has arrived. Alternating frame allocation is a teaching simplification. The result at location 12 is an observation latch in the backing array. No production paging policy is represented.

The [browser capture](../assets/web-interface-waveform.jpg) uses the default run. The test exercises step, reset, run, tutorial navigation and deposit across desktop and narrow layouts. Verilator lint and Yosys coarse synthesis with structural checks cover the top module. No formal verification or mapped hardware timing is claimed.

Teaching controller with two 512-word core frames and four backing pages. The exercise reads logical words 10, 522 and 10. No Atlas order decoder, replacement policy, supervisor or extracodes. The screen is an interpretation of the operating principle. The instrument layout and timing are approximate. This is an original exercise. No period program has been validated.
