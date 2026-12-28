# IBM 7090 · 1959

[Issue 520](https://github.com/hevangel/ai_engineer/issues/520) · [Starting reference](https://opensimh.org/simdocs/i7090_doc.html)

36-bit scientific computing with three index registers. Scientific jobs often repeat one calculation across a table. An index register saved programmers from rewriting the address of each order. Large jobs could also overlap computation with channel transfers.

## Assumption ledger

Figure 94 with prepared positive inputs and an added HTR stop. AXT, CLM, ACL, TIX and SLW. The 36-bit logical sum wraps the end carry. No extra accumulator sign or overflow positions, floating point, channels or IBSYS.

The target year follows the issue. No microprocessor or firmware ROM is assumed. Synchronous active-low reset starts the controller. The testbench zeroes storage and deposits the hexadecimal image from host/panel.json over the shared maintenance bus. One step advances one logical operation or transport tick. The display bus reports state after a step. No original electrical timing or complete software compatibility is claimed.

## Store and program

[Issue #520](https://github.com/hevangel/ai_engineer/issues/520) · [Reference](https://opensimh.org/simdocs/i7090_doc.html) · [Program source](https://bitsavers.trailing-edge.com/pdf/ibm/7090/22-6528-4_7090Manual.pdf#page=111)

The RTL allocates 32,768 locations of 36 bits. The [image](../host/panel.json) uses decimal locations and hexadecimal contents. Execution starts at 100. The regression probes location 1000. The 16-bit maintenance address and 96-bit observation ports are simulation interfaces.

IBM 7090 Data Processing System reference manual A22-6528-4, March 1962, p. 111, Figure 94. The five SHARE orders at decimal 100–104 are AXT 300,1 then CLM, ACL 1000,1, TIX 102,1,1 and SLW 1000. The supplied inputs 1–300 and stop at 105 are additions for the test. The 36-bit logical adder folds its carry into bit zero. Only the first 128 locations appear in the editor. The panel reads word 1000 separately.
