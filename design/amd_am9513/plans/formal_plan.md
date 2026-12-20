# Am9513 / Am9513A formal plan

Use SymbiYosys on each elaborated revision. Require an initial hardware reset
and keep it released during the trace. Source, bus and gate levels otherwise
remain unconstrained. The checks exercise the RTL's discrete sample model.

- Check output lane ownership and FOUT gating.
- Check pointer loads, held address in the absence of a completed access or
  with MM14 set, byte flag in 16-bit mode, and held read data.
- Check reset defaults, FFh counter and pointer preservation, SAVE capture
  and decrement after a binary STEP away from the TC threshold.
- Reach a 16-bit BEEFh read, the second byte of an 8-bit Load access, TC at
  OUT1 and disabled FOUT. Keep the solver witnesses for non-vacuity.

Run bounded checks for 12 samples, PDR proof for the listed invariants and
cover with a 20-sample limit. The proof has no analog timing model. The
simulation fixture checks longer mode sequences and output periods.
