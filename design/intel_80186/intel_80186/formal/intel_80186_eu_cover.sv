`ifdef FORMAL
`timescale 1ns / 1ps
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */

// Guided reachability harness for intel_80186_eu cover verification.
// Unconstrained safety checks remain in intel_80186_eu_formal.sv.
module intel_80186_eu_cover (
    input logic clk
);
  logic rst_n = 1'b0;
  (* anyconst *) logic [2:0] path_sel;
  logic [19:0] bus_addr;
  logic [15:0] bus_rdata;

  always_ff @(posedge clk) rst_n <= 1'b1;

  always_comb begin
    unique case (path_sel)
      3'd0: bus_rdata = 16'h9090;  // NOP -> retire_o
      3'd1: bus_rdata = 16'h9060;  // PUSHA
      3'd2: bus_rdata = 16'h9061;  // POPA
      3'd3: bus_rdata = (bus_addr == 20'hFFFF0) ? 16'h00C8 : 16'h0000;  // ENTER 0, 0
      3'd4: bus_rdata = 16'h90C9;  // LEAVE
      3'd5: bus_rdata = (bus_addr == 20'hFFFF0) ? 16'h0762 :
                        (bus_addr == 20'h00000) ? 16'h0001 : 16'h0002;  // BOUND AX, [BX] fault
      3'd6: bus_rdata = 16'h900F;  // 0Fh -> #UD
      default: bus_rdata = 16'hC0D8;  // ESC -> #NM when relreg_et_i=1
    endcase
  end

  intel_80186_eu dut (
      .clk            (clk),
      .clk_en         (1'b1),
      .rst_n          (rst_n),
      .bus_ready_i    (1'b1),
      .bus_rdata_i    (bus_rdata),
      .bus_addr_o     (bus_addr),
      .intr_i         (1'b0),
      .intr_vec_i     (8'h00),
      .intr_cascade_i (1'b0),
      .nmi_i          (1'b0),
      .hlda_i         (1'b0),
      .test_n_i       (1'b0),
      .relreg_et_i    (path_sel == 3'd7)
  );
endmodule
`endif
