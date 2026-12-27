`timescale 1ns / 1ps
// Intel 80186/80188 Clock Generator, Synchronized Reset, Ready Sync, and QSMD Strap.
// Single-clock design: X1 drives all sequential logic directly; internal
// T-state modules advance on clk_en_o (CLKOUT 1->0 falling T-state edges).
module intel_80186_clkgen (
    input  logic x1_i,
    input  logic res_n_i,
    input  logic ardy_i,
    input  logic srdy_i,
    input  logic rd_qsmd_n_i,
    output logic clkout_o,
    output logic clk_en_o,
    output logic rst_n_o,
    output logic reset_o,
    output logic ext_ready_o,
    output logic qsmd_o
);
  logic clkout_q;
  logic [1:0] rst_cnt;
  logic rst_n_q;
  logic ardy_sync_q;
  logic qsmd_q;

  assign clkout_o = clkout_q;
  // T-state boundary pulse on the X1 cycle where clkout_q transitions 1->0.
  assign clk_en_o = res_n_i && clkout_q;
  assign rst_n_o = rst_n_q && res_n_i;
  assign reset_o = !rst_n_o;
  assign ext_ready_o = ardy_sync_q || srdy_i;
  assign qsmd_o = qsmd_q;

  always_ff @(posedge x1_i) begin
    if (!res_n_i) begin
      clkout_q    <= 1'b0;
      rst_cnt     <= 2'd2;
      rst_n_q     <= 1'b0;
      ardy_sync_q <= 1'b0;
      qsmd_q      <= ~rd_qsmd_n_i;
    end else begin
      clkout_q <= ~clkout_q;
      // Latch ARDY on mid-T-state rising CLKOUT edge (~0.5 CLKOUT before T-state sample).
      if (!clkout_q) begin
        ardy_sync_q <= ardy_i;
      end else begin
        // Sample QSMD# continuously through reset hold; release rst_n_q after 2 CLKOUT cycles.
        if (!rst_n_q) begin
          qsmd_q <= ~rd_qsmd_n_i;
          if (rst_cnt != 2'd0) begin
            rst_cnt <= rst_cnt - 2'd1;
          end else begin
            rst_n_q <= 1'b1;
          end
        end
      end
    end
  end

`ifdef FORMAL
  logic past_valid = 1'b0;
  always_ff @(posedge x1_i) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!res_n_i);
    if (past_valid) begin
      assert (reset_o == !rst_n_o);
      if (!$past(res_n_i)) assert (clkout_o == 1'b0 && !rst_n_o);
      if (rst_n_o) assert (res_n_i);
    end
  end
`endif
endmodule
