# Formal plan: ti_tms9918a

`formal/ti_tms9918a_props.sv`, run with SymbiYosys (smtbmc/yices): bmc, prove
and cover.

- Counters stay in range; at most four sprites are selected per line.
- VRAM is written only in the CPU slot for a pending write.
- `int_n_o` is F gated by IE; a status read clears it.
- A pending access completes in one pixel when no new access arrives.
- Blanked and border pixels output the backdrop.

Rendering correctness is not a formal target; it is checked against MAME.
