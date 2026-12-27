# Ferranti Atlas · 1962

[Issue 522](https://github.com/hevangel/ai_engineer/issues/522) · [Starting reference](https://www.curation.cs.manchester.ac.uk/atlas/)

One-level storage with automatic page transfers. Manchester needed to run calculations larger than the available core memory. Atlas made the drum and core appear to be one store. Page transfers became a system responsibility.

## Assumption ledger

Teaching controller with two 512-word core frames and four backing pages. The exercise reads logical words 10, 522 and 10. No Atlas order decoder, replacement policy, supervisor or extracodes.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #522](https://github.com/hevangel/ai_engineer/issues/522) · [Reference](https://www.curation.cs.manchester.ac.uk/atlas/)

The RTL allocates 2,048 locations of 48 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 0. The regression probes location 12. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

Locations 0–2 define a reference stream rather than Atlas instructions. One tick detects a miss. The controller copies one word per tick and retries after the final word. Tags are visible only after a full page has arrived. Alternating frame allocation is a teaching simplification. The result at location 12 is an observation latch in the backing array. No production paging policy is represented.
