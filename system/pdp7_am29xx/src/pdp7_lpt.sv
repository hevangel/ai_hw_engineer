`timescale 1ns/1ps
// Type 647 line printer control (devices 65, 66), following SIMH's
// pdp18b_lp.c (TYPE647, PDP-7 build), the oracle.
//
//   65 pulse 01 LPSF skip on done; 02 clear done (with subcode 00: LPCB,
//      clear the printer's buffer and start the 1000-instruction
//      initialisation); 04 with subcode 40/20/60: LPB3/LPB2/LPB1, load three,
//      two or one 6-bit characters from AC (high first) into the buffer and
//      set done.
//   66 pulse 01 LPSE skip on error; 02 LPCF clear done; 04 with subcode
//      00/20/40: print, space, print and space (spacing code AC<2:0>), done
//      100 instructions later.
//
// The 120-character line buffer is in the printer (the host side), as in
// the Type 647, whose printer holds the line: each load and each print or
// space goes to the host as a command strobe. Print and space are one unit
// in SIMH: a start while one is pending only changes the saved command, and
// the command in force when it falls due is the one performed. Done is the
// interrupt request (the PDP-7 has no printer interrupt enable).
// ASSUMPTION (A9): whether a printer is fitted (online_i) is fixed for a
// run. With none fitted the control is absent: devices 65 and 66 do nothing
// and only the error status reads 1 (A5). SIMH's unattached printer still
// runs its timer and sets done after LPCB; DEC's CONTEST II clears every
// flag with LPCB and then checks that IORS shows no printer done, which is
// the absent-control behaviour.
`ifndef PDP7_LPT_SV
`define PDP7_LPT_SV

module pdp7_lpt #(
    parameter int INIT_WAIT = 1000,   // SIMH lp647_itime
    parameter int WAIT = 100          // SIMH SERIAL_OUT_WAIT
) (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        inst_i,        // one pulse per instruction
    input  logic        strobe_i,      // IOT execute cycle
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,       // IR & 067
    input  logic [17:0] ac_i,
    input  logic        evt_ack_i,     // boundary event cycle
    output logic        evt_o,
    output logic        done_o,
    output logic        err_o,
    // printer (host)
    input  logic        online_i,
    output logic        stb_o,
    output logic [2:0]  cmd_o,         // 1-3 load that many characters, 4 clear, 5 print/space
    output logic [17:0] word_o         // AC for a load, the saved command for 5
);
  logic        done_q, act_q, init_q;
  logic [5:0]  iot_q;
  logic [31:0] now_q, evt_q;

  wire due = act_q && now_q >= evt_q;
  assign evt_o = due;
  assign done_o = done_q;
  assign err_o = !online_i;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      done_q <= 1'b0; act_q <= 1'b0; init_q <= 1'b0; iot_q <= '0;
      now_q <= '0; evt_q <= '0;
      stb_o <= 1'b0; cmd_o <= '0; word_o <= '0;
    end else begin
      stb_o <= 1'b0;
      if (inst_i) now_q <= now_q + 32'd1;
      if (due && evt_ack_i) begin   // lp647_svc
        act_q <= 1'b0;
        done_q <= 1'b1;
        if (init_q) init_q <= 1'b0;
        else begin
          stb_o <= 1'b1; cmd_o <= 3'd5; word_o <= {12'd0, iot_q};
        end
      end
      if (strobe_i && online_i) begin
        unique case (dev_i)
          6'o65: begin
            if (pulse_i[1]) begin
              done_q <= 1'b0;
              if (pulse_i[5:4] == 2'b00) begin   // LPCB
                init_q <= 1'b1;
                stb_o <= 1'b1; cmd_o <= 3'd4;
                if (!act_q) begin act_q <= 1'b1; evt_q <= now_q + 32'(INIT_WAIT); end
              end
            end
            if (pulse_i[2] && pulse_i[5:4] != 2'b00) begin
              stb_o <= 1'b1; word_o <= ac_i;
              cmd_o <= pulse_i[5:4] == 2'b10 ? 3'd3 : pulse_i[5:4] == 2'b01 ? 3'd2 : 3'd1;
              done_q <= 1'b1;
            end
          end
          6'o66: begin
            if (pulse_i[1]) done_q <= 1'b0;
            if (pulse_i[2] && pulse_i[5:4] != 2'b11) begin
              iot_q <= {pulse_i[5:4], 1'b0, ac_i[2:0]};
              if (!act_q) begin act_q <= 1'b1; evt_q <= now_q + 32'(WAIT); end
            end
          end
          6'o33: if (pulse_i == 6'o02) begin   // CAF: lp647_reset
            done_q <= 1'b0; act_q <= 1'b0; init_q <= 1'b0; iot_q <= '0;
            stb_o <= 1'b1; cmd_o <= 3'd4;
          end
          default: ;
        endcase
      end
    end
  end
endmodule

`endif
