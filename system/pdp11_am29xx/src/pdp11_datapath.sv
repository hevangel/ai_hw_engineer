`timescale 1ns/1ps
// Four Am2901 slices as the PDP-11's 16-bit arithmetic unit.
//
// Slice 0 holds y[3:0], slice 3 holds y[15:12]. The carry chain ripples from
// slice 0 up. Each slice's carry and overflow outputs are brought out, so the
// glue reads the byte results at the slice 1 / slice 2 boundary (carry out of
// bit 7, overflow into bit 7) and the word results at the top of slice 3.
//
// Byte-lane glue: in byte mode a down shift (RAMD/RAMQD) takes its fill into
// bit 7 instead of bit 15 (the RAM3 input of slice 1 comes from the fill, not
// from slice 2), and an up shift's shift-out is bit 7 (slice 1's RAM3 output).
// The high byte of a byte-mode result is don't-care; the glue writes only the
// low byte back.
//
// A bus abort (odd address or bus timeout in this microcycle) forces the
// destination code to NOP so the slices write neither their RAM nor Q.
`ifndef PDP11_DATAPATH_SV
`define PDP11_DATAPATH_SV

module pdp11_datapath (
    input  logic                    clk_i,
    input  logic                    rst_n_i,
    input  pdp11_uc_pkg::pdp11_uc_t uc_i,
    input  logic                    kill_i,
    input  logic [3:0]              a_i,
    input  logic [3:0]              b_i,
    input  logic [15:0]             d_i,
    input  logic                    cn_i,
    input  logic                    byte_i,
    input  logic                    c_i,        // PSW C, for the rotate fill
    output logic [15:0]             y_o,
    output logic                    cy_w_o,     // carry out of bit 15
    output logic                    cy_b_o,     // carry out of bit 7
    output logic                    ovr_w_o,
    output logic                    ovr_b_o,
    output logic                    shout_o,    // bit shifted out by this word
    output logic [255:0]            regs_o      // slice RAM (simulation view)
);

  `include "pdp11_defs.svh"

  logic [3:0] y_slice [0:3];
  logic [3:0] cn4_vec, cn_chain, ovr_vec;
  logic [3:0] r0_out, r3_out, q0_out, q3_out;
  logic [3:0] r0_in, r3_in, q0_in, q3_in;
  logic [8:0] alu_i;
  logic       up, down, fill;

  assign alu_i = {kill_i ? DEST_NOP : uc_i.dest, uc_i.fn, uc_i.src};
  assign cn_chain[0] = cn_i;
  assign up = (uc_i.dest == DEST_RAMQU) || (uc_i.dest == DEST_RAMU);
  assign down = (uc_i.dest == DEST_RAMQD) || (uc_i.dest == DEST_RAMD);

  /* verilator lint_off UNOPTFLAT */
  genvar gi;
  generate
    for (gi = 0; gi < 4; gi++) begin : slices
      if (gi > 0) begin : chain
        assign cn_chain[gi] = cn4_vec[gi-1];
        assign r0_in[gi] = r3_out[gi-1];
        assign q0_in[gi] = q3_out[gi-1];
      end
      amd_am2901 slice (
          .cp_i(clk_i),
          .instruction_i(alu_i),
          .a_i(a_i),
          .b_i(b_i),
          .d_i(d_i[gi*4 +: 4]),
          .cn_i(cn_chain[gi]),
          .oe_n_i(1'b0),
          .ram0_i(r0_in[gi]),
          .ram3_i(r3_in[gi]),
          .q0_i(q0_in[gi]),
          .q3_i(q3_in[gi]),
          .y_o(y_slice[gi]),
          .y_oe_o(),
          .ram0_o(r0_out[gi]),
          .ram3_o(r3_out[gi]),
          .q0_o(q0_out[gi]),
          .q3_o(q3_out[gi]),
          .ram0_oe_o(),
          .ram3_oe_o(),
          .q0_oe_o(),
          .q3_oe_o(),
          .cn4_o(cn4_vec[gi]),
          .p_n_o(),
          .g_n_o(),
          .ovr_o(ovr_vec[gi]),
          .f3_o(),
          .zero_o()
      );
      assign y_o[gi*4 +: 4] = y_slice[gi];
    end
  endgenerate

  // Down-shift chain with the byte break between slices 1 and 2.
  assign r3_in[0] = r0_out[1];
  assign r3_in[1] = byte_i ? fill : r0_out[2];
  assign r3_in[2] = r0_out[3];
  assign r3_in[3] = fill;
  assign q3_in[0] = q0_out[1];
  assign q3_in[1] = q0_out[2];
  assign q3_in[2] = q0_out[3];
  assign q3_in[3] = 1'b0;
  // Up-shift fill enters bit 0.
  assign r0_in[0] = fill;
  assign q0_in[0] = 1'b0;
  /* verilator lint_on UNOPTFLAT */

  always_comb begin
    unique case (uc_i.fill)
      FILL_ZERO: fill = 1'b0;
      FILL_C:    fill = c_i;
      FILL_SIGN: fill = byte_i ? y_o[7] : y_o[15];   // shifts pass F to Y
      FILL_ONE:  fill = 1'b1;
      default:   fill = 1'b0;
    endcase
  end

  assign cy_w_o = cn4_vec[3];
  assign cy_b_o = cn4_vec[1];
  assign ovr_w_o = ovr_vec[3];
  assign ovr_b_o = ovr_vec[1];
  assign shout_o = down ? r0_out[0] : (up ? (byte_i ? r3_out[1] : r3_out[3]) : 1'b0);

  // Simulation view of the sixteen slice registers for the panel and the
  // instruction trace (the 11/20 console reads R0-R7 at 177700-177707).
`ifndef SYNTHESIS
  always_comb begin
    for (int r = 0; r < 16; r++)
      regs_o[r*16 +: 16] = {slices[3].slice.memory[r], slices[2].slice.memory[r],
                            slices[1].slice.memory[r], slices[0].slice.memory[r]};
  end
`else
  assign regs_o = '0;
`endif

  logic unused;
  assign unused = &{1'b0, rst_n_i, q0_out[0], q3_out[3]};

endmodule

`endif
