# Implementation plan

Track the rewrite in [issue #121](https://github.com/hevangel/ai_hw_engineer/issues/121).

1. Use the AMD command, pointer and mode figures to specify the host and counting contracts.
2. Split the host bus and implement one transaction per sampled strobe, pointer sequencing and prefetch.
3. Give each counter one state owner. Decode arm/load/save/toggle/step commands and source, gate and TC events.
4. Implement FOUT and the scaler, alarm comparison, TOD and revision selection.
5. Check both revisions through host and timing pins, prove scoped formal properties and run LUT synthesis.
6. Document the evidence boundaries and the escaped defects before requesting review.
