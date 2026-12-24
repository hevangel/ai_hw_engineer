# Verification report: AMD-640 and AMD-645

## Result

`scripts/run_all.sh` passed on 2026-12-24.

| Step | Result |
|---|---|
| Verilator 5.020 `--lint-only -Wall` | pass (PINCONNECTEMPTY and TIMESCALEMOD waived for the reused cores in the AMD-645) |
| Formal (SymbiYosys with Yices and Yosys 0.33; ECC by Yosys 0.72 SAT) | 9 proofs and their covers pass |
| Simulation | 1701 checks, 0 failures |
| 86Box comparison | 7096 values compared; 125 documented differences; 0 shadow-decode mismatches |
| Yosys 0.72 generic synthesis | no latches |

| Top | Cells |
|---|---:|
| amd640_top | 4306 |
| amd640_l2 | 509 |
| amd645_top (with the four reused cores) | 18960 |
| amd645_udma_crc | 65 |

Synthesis uses `-nofsm` because Yosys 0.72 hits an internal assertion in
`fsm_expand` on `amd640_top`. Yosys 0.33 cannot parse the reused MC146818.

## Defects the suite found during development

- The DRAM controller started a second refresh in the clock after `ref_done`.
- The AMD-645 function 3 programmable class code used offsets 63h-65h instead
  of 61h-63h.
- The software SMI command port was on the wrong byte lane.

## Differences from 86Box

All 125 are listed with reasons in
[expected_diffs.txt](../oracle/expected_diffs.txt). 86Box models VIA parts
and is evidence of VIA behaviour, not of the AMD documents. The one that
matters most is the **PIRQ steering nibble order**, which is unresolved; see
the [AMD-645 specification](../amd_645/spec/spec.md).

## Limits

- Not pin compatible: the host bus and the AMD-645's PCI side are transaction
  ports. No Socket 7 bursts.
- The L2 controller and the UDMA CRC are tested alone and not connected to the
  top levels.
- IDE and DMA masters cannot reach the AMD-640 DRAM controller.
- DRAM closes the page after every access.
- No USB transactions, keyboard controller or level-triggered 8259 mode.
- **No real BIOS has run on this design.** Enumeration is a test-bench
  program that follows the BIOS design note; it is not firmware.
- Expected values and RTL come from the same author's reading of the data
  sheets; 86Box independently covers only register masks, shadow decode and
  interrupt steering.
