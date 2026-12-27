`timescale 1ns/1ps
// KE11-A unit test top: the stepping unit (src/pdp11_ke11.sv) and the
// one-step reference (tb/ref/pdp11_ke11_ref.sv) on the same bus.
module ke11_tb (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [15:0] addr_i,
    input  logic        we_i,
    input  logic        byte_i,
    input  logic [15:0] wdata_i,
    output logic [15:0] rdata_o,
    output logic [15:0] ref_rdata_o,
    output logic        hold_o
);
  logic hit, ref_hit;
  pdp11_ke11 dut (
      .clk_i, .rst_n_i, .bus_reset_i(1'b0), .addr_i, .we_i, .byte_i, .wdata_i,
      .rdata_o, .hit_o(hit), .hold_o
  );
  pdp11_ke11_ref ref_model (
      .clk_i, .rst_n_i, .bus_reset_i(1'b0), .addr_i, .we_i, .byte_i, .wdata_i,
      .rdata_o(ref_rdata_o), .hit_o(ref_hit)
  );
  wire unused = hit ^ ref_hit;
endmodule
