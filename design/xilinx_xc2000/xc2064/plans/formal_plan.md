# Formal plan: XC2064

File: `formal/xc2064.sby`; properties are inline in the RTL under `ifdef FORMAL`; wrappers
in `formal/xc2064_props.sv` bind free stimulus. Solver: Z3 5.4.1 (`smtbmc z3`).

| Task | Mode | Scope |
|---|---|---|
| `clb_func` | prove (k-induction) | free `cfg` (constant), free inputs, Q cut: Base FG / B-selected tables, table addressing, X/Y selection |
| `clb_store` | prove, multiclock | F and G cut: RESET dominance, SET, transparent latch, latch hold, flip-flop capture on a rising effective clock and hold otherwise, disabled clock constant |
| `clb_cover` | cover | flip-flop capture, latch pass, set, reset, G-derived clock |
| `cfg_prove` | prove (k-induction), base case from power-on reset | I/O never active before logic; DONE released only when operating; operating implies memory full and start-up complete; start-up stage consistent with logic/I-O enables; frame, length and code counters in range; DOUT High while loading own frames; each configuration clock advances the length counter |
| `cfg_prove` (readback) | prove | readback only while operating; RDATA driven only during a readback; frame bit pointer in range |
| `cfg_cover` | cover, from the post-clear wait state | preamble found, header passed to DOUT, RESET abort, length loaded, first frame start bit accepted |

Cut points: the device has a genuine combinational loop Q -> F -> storage -> Q, which the
SMT back end cannot represent. `clb_func` cuts Q, `clb_store`/`clb_cover` cut F and G, so the
two tasks together cover the CLB with the loop broken on either side.

Mutation checks (manual, recorded in the report): swapping set/reset priority and swapping two
table address bits fail `clb_func`/`clb_store`; starting up without a full memory fails
`cfg_prove`.

Not covered formally: the interconnect (`xc2064_route`, 663 label registers); it is checked
by simulation against XACT nets and an independent union-find (testplan T10-T12).

Also not covered formally: a complete configuration to DONE (12,045 clocks) — covered by
simulation T1-T6.
