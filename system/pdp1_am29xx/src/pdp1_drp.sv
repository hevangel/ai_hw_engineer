`timescale 1ns/1ps
// Type 23 parallel drum (IOT 61-63), following SIMH's pdp1_drm.c (drp),
// the oracle. 32 fields of 4096 words on the host drum port; a transfer
// moves memory to one field and/or one field to memory, word by word at the
// same track address, so a drum write and a drum read can run together.
//
//   61 DIA (pulse bit 4 clear): read enable (IO bit 0), read field (IO 1-5)
//      and track address (IO 6-17); clears busy and error.
//   61 DBA (pulse bit 4 set): the same, then a sequence break when the drum
//      reaches the track address (no transfer).
//   62 DWC: write enable, write field and word count (0 = 4096).
//   62 DRA (pulse bit 4 set): IO <- the drum position, error in bit 0.
//   63 DCL: memory address; starts the transfer at the track address and
//      sets busy (check-status bit 17), cleared when it ends.
//
// The drum position is SIMH's GET_POS(2): the instruction count (the time
// base of the DECtape, one per instruction fetch) halved, modulo 512 (SIMH
// takes the serial drum's track length here). A DBA or DCL falls due after
// (track address - position) instructions, 4096 added when that is not
// positive; one that is already pending is not moved, as SIMH's
// sim_activate. A due event is taken at an instruction boundary, before
// the break test, as SIMH's event loop: hold_o sends the microcode to EVT
// (go_i) and keeps it waiting there (DRPW) while the words move, two clocks
// a word on the host memory port (drum write, then memory write, so a word
// read from the field just written is the memory word, as in SIMH's
// order). The whole transfer is therefore one step between instructions,
// as SIMH's. The drum is always attached, so the error flag stays clear
// (A12).
`ifndef PDP1_DRP_SV
`define PDP1_DRP_SV

module pdp1_drp (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        inst_i,         // one pulse per instruction fetch
    input  logic        go_i,           // processor at the event word: a due event runs
    output logic        hold_o,         // due or moving words: the processor waits
    input  logic        strobe_i,       // IOT strobe for device 61-63
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,
    input  logic [17:0] io_i,
    output logic [8:0]  pos_o,          // drum position (DRA)
    output logic        busy_o,
    output logic        req_o,          // DBA break (SIMH dev_req_int)
    output logic        dma_o,          // owns the host memory port
    output logic [11:0] addr_o,
    output logic [17:0] wdata_o,
    output logic        we_o,
    input  logic [17:0] rdata_i,        // memory word at addr_o, same cycle
    output logic [16:0] maddr_o,        // {field, track address}
    input  logic [17:0] mrdata_i,       // drum word at maddr_o, same cycle
    output logic [17:0] mwdata_o,
    output logic        mwe_o
);
  logic        rde_q, wre_q, brk_q, busy_q, act_q, run_q, ph_q;
  logic [4:0]  rdf_q, wrf_q;
  logic [11:0] ta_q, wc_q;
  logic [15:0] ma_q;
  logic [12:0] left_q;
  logic [31:0] now_q, evt_q;

  wire  [8:0]  pos = now_q[9:1];
  wire         due = act_q && now_q >= evt_q;
  assign hold_o = due || run_q;
  wire         ma_ok = ma_q[15:12] == 4'd0;   // 4K words of core

  // Delay to the track address: ta - pos, plus 4096 when not positive.
  function automatic logic [31:0] delta(input logic [11:0] ta, input logic [8:0] p);
    logic signed [13:0] t;
    t = 14'($signed({2'b00, ta})) - 14'($signed({5'b0, p}));
    if (t <= 0) t = t + 14'sd4096;
    delta = 32'(t);
  endfunction

  assign busy_o = busy_q;
  assign pos_o = pos;
  assign dma_o = run_q;
  assign addr_o = ma_q[11:0];
  assign maddr_o = {ph_q ? rdf_q : wrf_q, ta_q};
  assign mwdata_o = ma_ok ? rdata_i : 18'd0;
  assign mwe_o = run_q && !ph_q && wre_q;
  assign wdata_o = mrdata_i;
  assign we_o = run_q && ph_q && rde_q && ma_ok;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      rde_q <= 1'b0; wre_q <= 1'b0; brk_q <= 1'b0; busy_q <= 1'b0; act_q <= 1'b0;
      run_q <= 1'b0; ph_q <= 1'b0; rdf_q <= '0; wrf_q <= '0; ta_q <= '0; wc_q <= '0;
      ma_q <= '0; left_q <= '0; now_q <= '0; evt_q <= '0; req_o <= 1'b0;
    end else begin
      req_o <= 1'b0;
      if (inst_i) now_q <= now_q + 32'd1;
      if (run_q) begin
        // phase 0: drum write; phase 1: memory write, next word
        ph_q <= !ph_q;
        if (ph_q) begin
          ta_q <= ta_q + 12'd1;
          ma_q <= {ma_q[15:12], ma_q[11:0] + 12'd1};
          left_q <= left_q - 13'd1;
          if (left_q == 13'd1) begin
            run_q <= 1'b0; busy_q <= 1'b0;
          end
        end
      end else if (due && go_i) begin
        act_q <= 1'b0;
        if (brk_q) begin
          busy_q <= 1'b0; req_o <= 1'b1;
        end else begin
          run_q <= 1'b1; ph_q <= 1'b0;
          left_q <= (wc_q == 12'd0) ? 13'd4096 : {1'b0, wc_q};
        end
      end
      if (strobe_i) begin
        unique case (dev_i)
          6'o61: begin
            busy_q <= 1'b0;
            rde_q <= io_i[17]; rdf_q <= io_i[16:12]; ta_q <= io_i[11:0];
            brk_q <= pulse_i[4];
            if (pulse_i[4] && !act_q) begin
              act_q <= 1'b1; evt_q <= now_q + delta(io_i[11:0], pos);
            end
          end
          6'o62: begin
            if (!pulse_i[4]) begin
              wre_q <= io_i[17]; wrf_q <= io_i[16:12]; wc_q <= io_i[11:0];
            end
          end
          6'o63: begin
            ma_q <= io_i[15:0];
            busy_q <= 1'b1;
            if (!act_q) begin
              act_q <= 1'b1; evt_q <= now_q + delta(ta_q, pos);
            end
          end
          default: ;
        endcase
      end
    end
  end
endmodule

`endif
