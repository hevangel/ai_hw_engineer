// Xilinx XC2064 Input/Output Block (IOB).
//
// Data-sheet behavior (1986 Design Handbook p. 1-11, Fig. 3; XC2000 data sheet p. 2-188):
//   * the buffered pad input drives an edge-triggered D flip-flop and a two-input
//     multiplexer; a configuration bit selects the direct or the registered input (I);
//   * IOBs along one die edge share a common clock; the flip-flops are reset during
//     configuration and by the active-low chip RESET input;
//   * the output buffer is driven by block pin O and is turned ON, OFF or placed under
//     three-state control by block pin TS, where TS high disables the buffer;
//   * while PWRDWN is low all outputs are three-stated and all inputs read High.
// ASSUMPTION A7 (spec section 7): the IOB flip-flop captures on the rising edge of its edge
// clock.

module xc2064_iob
(
  input  xc2064_pkg::iob_cfg_t cfg,
  input  logic     gsr,       // global storage reset
  input  logic     gts,       // global three-state (configuration not yet active)
  input  logic     pd,        // power-down active (PWRDWN low)
  input  logic     io_clk,    // shared edge clock
  input  logic     pad_in,    // level at the package pin
  input  logic     o,         // block pin O (output data)
  input  logic     ts,        // block pin TS (high = buffer disabled)
  output logic     i,         // block pin I (to interconnect)
  output logic     pad_out,
  output logic     pad_oe
);


  logic pad_val, q;

  assign pad_val = pd ? 1'b1 : pad_in;

  always_ff @(posedge io_clk or posedge gsr) begin
    if (gsr) q <= 1'b0;
    else     q <= pad_val;
  end

  assign i       = cfg.in_reg ? q : pad_val;
  assign pad_out = o;
  assign pad_oe  = ~gts & ~pd & (cfg.tri_ctl ? ~ts : cfg.buf_on);

endmodule
