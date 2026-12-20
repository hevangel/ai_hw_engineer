// IBM 1403 Line Printer Adapter (default unit 0x00E).
//
// Supported S/360 CCW commands (#406):
//   cmd[1:0] == 2'b01  Write (up to 132 EBCDIC columns) + carriage control:
//                        0x01 write no space; 0x09 space 1; 0x11 space 2;
//                        0x19 space 3; 0x89 skip to channel 1 (form feed).
//   cmd[1:0] == 2'b11  Immediate carriage control (0x03 NOP, 0x0B/0x13/0x1B
//                        space 1/2/3, 0x8B skip to channel 1).
//   0x04               Sense -> returns 1-byte sense and clears it.
//   other              Command Reject (sense 0x80, CE|DE|UC).

`ifndef IBM_S360_1403_SV
`define IBM_S360_1403_SV

`timescale 1ns/1ps

module ibm_s360_1403 #(
    parameter int LINE_COLS = 132
) (
    input  logic       clk,
    input  logic       rst_n,

    // Channel device adapter interface
    output logic       dev_ready,
    input  logic       dev_cmd_valid,
    input  logic [7:0] dev_cmd_code,
    input  logic       dev_wr_valid,
    input  logic [7:0] dev_wr_data,
    output logic       dev_wr_ready,
    input  logic       dev_rd_req,
    output logic       dev_rd_valid,
    output logic [7:0] dev_rd_data,
    output logic       dev_rd_eof,
    output logic       dev_done,
    output logic [7:0] dev_status,
    input  logic       dev_halt_req,

    // Host printer stream interface
    input  logic       online,
    output logic       prt_valid,
    output logic [7:0] prt_data,
    output logic       prt_eol,
    output logic [1:0] prt_space,
    output logic       prt_ff
);

  `include "ibm_s360_defs.svh"

  typedef enum logic [1:0] {
    L_IDLE   = 2'd0,
    L_WRITE  = 2'd1,
    L_SENSE  = 2'd2,
    L_FINISH = 2'd3
  } l1403_state_e;

  l1403_state_e state;
  logic [7:0] cmd_q;
  logic [7:0] sense_q;
  logic [7:0] fin_stat_q;
  logic [7:0] col_cnt_q;
  logic [2:0] idle_cnt_q;
  logic       eol_q;
  logic [1:0] space_q;
  logic       ff_q;

  // Decode IBM 1403 carriage control from bits 0..4 (cmd[7:3]):
  //   0x03 -> NOP (space=0, ff=0)
  //   cmd[7] == 1 && cmd[6:3] == 4'h1 -> skip to channel 1 (ff=1)
  //   else -> space = cmd[4:3] (0..3)
  logic       ctl_ff;
  logic [1:0] ctl_space;
  always_comb begin
    ctl_ff    = 1'b0;
    ctl_space = 2'd0;
    if (cmd_q == 8'h03) begin
      ctl_space = 2'd0;
    end else if (cmd_q[7] && (cmd_q[6:3] == 4'h1)) begin
      ctl_ff = 1'b1;
    end else begin
      ctl_space = cmd_q[4:3];
    end
  end

  assign dev_ready = online;
  assign prt_valid = (state == L_WRITE) && dev_wr_valid && (col_cnt_q < LINE_COLS[7:0]);
  assign prt_data  = dev_wr_data;
  assign prt_eol   = eol_q;
  assign prt_space = space_q;
  assign prt_ff    = ff_q;

  always_comb begin
    dev_wr_ready = 1'b0;
    dev_rd_valid = 1'b0;
    dev_rd_data  = 8'd0;
    dev_rd_eof   = 1'b0;
    dev_done     = 1'b0;
    dev_status   = fin_stat_q;

    case (state)
      L_WRITE: dev_wr_ready = (col_cnt_q < LINE_COLS[7:0]);
      L_SENSE: begin
        dev_rd_valid = 1'b1;
        dev_rd_data  = sense_q | (!online ? 8'h40 : 8'h00);
      end
      L_FINISH: begin
        dev_done   = 1'b1;
        dev_status = fin_stat_q;
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state      <= L_IDLE;
      cmd_q      <= 8'd0;
      sense_q    <= 8'd0;
      fin_stat_q <= 8'd0;
      col_cnt_q  <= 8'd0;
      idle_cnt_q <= 3'd0;
      eol_q      <= 1'b0;
      space_q    <= 2'd0;
      ff_q       <= 1'b0;
    end else begin
      eol_q <= 1'b0;

      if (dev_halt_req) begin
        state <= L_IDLE;
      end else begin
        case (state)
          L_IDLE: begin
            if (dev_cmd_valid) begin
              cmd_q      <= dev_cmd_code;
              col_cnt_q  <= 8'd0;
              idle_cnt_q <= 3'd0;
              if (dev_cmd_code == 8'h04) begin
                state <= L_SENSE;
              end else if (dev_cmd_code[1:0] == 2'b01) begin
                state <= L_WRITE;
              end else if (dev_cmd_code[1:0] == 2'b11) begin
                // Immediate carriage control
                if (dev_cmd_code != 8'h03) begin
                  eol_q   <= 1'b1;
                  ff_q    <= dev_cmd_code[7] && (dev_cmd_code[6:3] == 4'h1);
                  space_q <= (dev_cmd_code[7] && (dev_cmd_code[6:3] == 4'h1))
                             ? 2'd0 : dev_cmd_code[4:3];
                end
                fin_stat_q <= US_CE | US_DE;
                state      <= L_FINISH;
              end else begin
                sense_q    <= 8'h80; // Command Reject
                fin_stat_q <= US_CE | US_DE | US_UC;
                state      <= L_FINISH;
              end
            end
          end

          L_WRITE: begin
            if (dev_wr_valid && (col_cnt_q < LINE_COLS[7:0])) begin
              col_cnt_q  <= col_cnt_q + 8'd1;
              idle_cnt_q <= 3'd0;
            end else if ((col_cnt_q == LINE_COLS[7:0]) || (idle_cnt_q == 3'd6)) begin
              eol_q      <= 1'b1;
              space_q    <= ctl_space;
              ff_q       <= ctl_ff;
              fin_stat_q <= US_CE | US_DE;
              state      <= L_FINISH;
            end else begin
              idle_cnt_q <= idle_cnt_q + 3'd1;
            end
          end

          L_SENSE: begin
            if (dev_rd_req) begin
              sense_q    <= 8'd0;
              fin_stat_q <= US_CE | US_DE;
              state      <= L_FINISH;
            end
          end

          L_FINISH: state <= L_IDLE;

          default: state <= L_IDLE;
        endcase
      end
    end
  end

endmodule

`endif
