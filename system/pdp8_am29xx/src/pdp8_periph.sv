// Additional PDP-8 peripherals on the same IOT interface as the console.
//
//   device 013 (11)  DK8-EA line-frequency clock
//                    CLEI 6131  enable interrupt        CLDI 6132  disable
//                    CLSC 6133  skip on flag, clear     CLLE 6135  enable = AC<11>
//                    CLCL 6136  clear flag              CLSK 6137  skip on flag
//   device 066 (54)  LP08 line printer
//                    PSKF 6661  skip on flag      PCLF 6662  clear flag
//                    PSKE 6663  skip on error     PSTB 6664  print AC<5:11>
//                    PSIE 6665  enable interrupt  PCLF!PSTB 6666
//                    PCIE 6667  disable interrupt   PKSTF 6660  set flag
//
// Semantics follow SIMH PDP8/pdp8_clk.c and pdp8_lp.c.  A line-printer
// character is accepted at once and its flag sets in the following cycle;
// the clock flag sets on every tick_i pulse.
`timescale 1ns/1ps
module pdp8_periph (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [11:0] ir_i,
    input  logic [1:0]  iot_ph_i,
    input  logic [11:0] y_i,
    output logic        iot_skip_o,
    output logic        int_req_o,
    input  logic        tick_i,
    output logic [6:0]  lpt_data_o,
    output logic        lpt_valid_o
);
  logic [5:0] dev;
  logic [2:0] pulse;
  assign dev   = ir_i[8:3];
  assign pulse = ir_i[2:0];

  wire caf_i = (iot_ph_i == 2'd1) && (dev == 6'd0) && (pulse == 3'o7);
  logic clk_flag, clk_en, lpt_flag, lpt_en;
  assign int_req_o = (clk_flag & clk_en) | (lpt_flag & lpt_en);

  wire clk_sel = (dev == 6'o13);
  wire lpt_sel = (dev == 6'o66);

  assign iot_skip_o = (iot_ph_i == 2'd2) &&
      ((clk_sel && (pulse == 3'o3 || pulse == 3'o7) && clk_flag) ||
       (lpt_sel && pulse == 3'o1 && lpt_flag));
  // PSKE: the printer is always on line, so no error skip.

  always_ff @(negedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      clk_flag    <= 1'b0;
      clk_en      <= 1'b0;
      lpt_flag    <= 1'b0;
      lpt_en      <= 1'b1;
      lpt_data_o  <= 7'd0;
      lpt_valid_o <= 1'b0;
    end else begin
      lpt_valid_o <= 1'b0;
      if (tick_i) clk_flag <= 1'b1;

      if (caf_i) begin
        // CAF clears flags and returns the enables to their power-up state.
        clk_flag <= 1'b0;
        clk_en   <= 1'b0;
        lpt_flag <= 1'b0;
        lpt_en   <= 1'b1;
      end else if (iot_ph_i == 2'd1) begin
        if (clk_sel) begin
          case (pulse)
            3'o1: clk_en <= 1'b1;
            3'o2: clk_en <= 1'b0;
            3'o3: if (clk_flag) clk_flag <= 1'b0;
            3'o5: clk_en <= y_i[0];
            3'o6: clk_flag <= 1'b0;
            default: ;
          endcase
        end
        if (lpt_sel) begin
          case (pulse)
            3'o0: lpt_flag <= 1'b1;
            3'o2: lpt_flag <= 1'b0;
            3'o4, 3'o6: begin
              if (pulse == 3'o6) lpt_flag <= 1'b0;
              lpt_data_o  <= y_i[6:0];
              lpt_valid_o <= 1'b1;
              lpt_flag    <= 1'b1;
            end
            3'o5: lpt_en <= 1'b1;
            3'o7: lpt_en <= 1'b0;
            default: ;
          endcase
        end
      end
    end
  end
endmodule
