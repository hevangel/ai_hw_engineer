# Am9513 / Am9513A test plan

Run the same public pin fixture separately on each elaborated revision. Use
literal examples from AMD Figures 9–13, 15–21 and the Mode X waveform in the
1987 book as the oracle. Drive external levels and read through the supported
bus protocol. Use SAVE and Hold readback to observe count values.

| Area | Required directed checks |
| --- | --- |
| Reset and command decode | Software and hardware reset state, FFh counter and pointer preservation, legal pointer groups, all command families, masked arm/load/save/disarm, and a single operation on a long strobe. |
| Registers and lanes | 8-bit byte order and 16-bit drive enables, Hold and Alarm pointers, status at both ports, the three address cycles, MM14, stale prefetch and refresh after a gate capture. |
| Count and output | Source selection and edge polarity, binary up/down and decimal carry/borrow, exact TC cadence, disarm deferral, toggle edge, positive/negative TC, output disable and comparator replacement. |
| Counter modes | Level gating, alternating and gate-selected reload, one and two TC stop points, edge restart, retrigger save before reload, source/STEP collision and Mode X revision behavior. |
| Clocks and TOD | Every FOUT divisor and gate-off, binary and decimal scaler, TC cascade and TOD rollover for each prescale. |

The coverage script builds the same C++ fixture with Verilator coverage,
runs both revisions and merges the data under `work/coverage`. Coverage
reports exercise of the implementation and complement the expected values
in the fixture.
