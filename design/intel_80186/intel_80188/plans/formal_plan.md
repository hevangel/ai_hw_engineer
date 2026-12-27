# Intel 80188 Formal Plan

| Harness | Target | Properties Verified | Modes |
|---|---|---|---|
| `formal/intel_80188_biu.sby` | `intel_80188_biu` | 4-byte queue bounds (`count <= 4`, `head/tail < 4`), `A15:8` stability throughout `T1..T4`, `s7_o == 1'b1` when bus owned, 2-cycle word transfer atomicity (no `HLDA`, DMA preemption, or premature `eu_ready_o` between byte 0 and byte 1), stable fields across `Tw`, abandoned-prefetch discard across repeated flushes, non-vacuous covers for 4-byte full queue, word split, DMA cycle `S6=1`, and `HOLD` release gap | `bmc`, `prove`, `cover` |
