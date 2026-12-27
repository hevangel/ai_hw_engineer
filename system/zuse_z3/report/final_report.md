# Z3 film regression

[The reset strip](../host/panel.json) transcribes the Horner orders in [Rojas (1997), page 8](https://ed-thelen.org/comp-hist/Zuse_Z1_and_Z3.pdf). The test uses coefficients 1, 2, 3 and 4. At x = 2, Icarus stopped on row 13 after 14 steps with display word `16200` (49). At x = −1 it displayed `204000` (−2).

[The regression](../tb/film.py) compares 17 integer inputs with direct polynomial evaluation, 256 signed binary operations with exact fractions and 32 roots with integer square roots. It also checks store and reload, keyboard and display release, cancellation, overflow, invalid orders and undefined arithmetic.

```sh
system/zuse_z3/scripts/run_all.sh --capture
system/_shared/early/check_rtl.sh zuse_z3
```

Chromium exercised the default program and mounted a keyboard square-root strip at phone width. The [desktop capture](../assets/web-interface-waveform.jpg) shows the row counter’s low bit, first register occupancy, nonzero second register and stop state. Verilator lint and Yosys coarse synthesis cover the standalone top. No mapped timing or relay-level equivalence is claimed.
