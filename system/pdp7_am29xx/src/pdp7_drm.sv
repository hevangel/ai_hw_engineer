`timescale 1ns/1ps
// Type 24 serial drum (devices 60-62), following SIMH's pdp18b_drm.c, the
// oracle: 256 tracks of two 256-word sectors (131,072 words) on the host
// drum port.
//
//   60 pulse 06/46 DRLR/DRLW: memory address from AC, read or write.
//   61 pulse 01 DRSF skip on done; 02 DRCF clear done and error;
//      04 DRSS sector from AC<9 bits>, start.
//   62 pulse 01 DRSN skip on no error; 04 DRCS clear done and error, start
//      (same sector).
//
// Timing is SIMH's: the drum position is (instructions / 10) mod 512, and a
// start falls due (sector start - position, plus 512 when not positive) x 10
// instructions later; a start while one is pending does not move it
// (sim_activate). At the boundary where it falls due the 256 words move at
// once, as SIMH's service: evt_o holds the microcode in its boundary-event
// loop (F0, EV0) while the words go through the host memory port, one per
// clock; then done is set (IORS bit 17, an interrupt request) and the
// sector number advances. The skips (DRSF, DRSN) are in pdp7_io.sv. ASSUMPTION (A8): the drum is always attached and
// not write-locked, so the error flag stays clear.
`ifndef PDP7_DRM_SV
`define PDP7_DRM_SV

module pdp7_drm (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic        inst_i,        // one pulse per instruction
    input  logic        strobe_i,      // IOT execute cycle
    input  logic [5:0]  dev_i,
    input  logic [5:0]  pulse_i,       // IR & 067
    input  logic [17:0] ac_i,
    input  logic        evt_ack_i,     // boundary event cycle
    output logic        evt_o,         // due or moving words
    output logic        done_o,
    output logic        dma_o,         // owns the host memory port
    output logic [14:0] addr_o,
    output logic [17:0] wdata_o,
    output logic        we_o,
    input  logic [17:0] rdata_i,       // memory word at addr_o, same cycle
    output logic [16:0] daddr_o,       // drum word address
    input  logic [17:0] drdata_i,      // drum word at daddr_o, same cycle
    output logic [17:0] dwdata_o,
    output logic        dwe_o
);
  localparam int DRM_TIME = 10;
  logic [15:0] ma_q;
  logic [8:0]  da_q;
  logic        wr_q, done_q, act_q, run_q;
  logic [7:0]  i_q;
  logic [31:0] now_q, evt_q;
  logic [3:0]  sub_q;            // instructions since the position moved (0..9)
  logic [8:0]  pos_q;            // GET_POS(10)

  wire due = act_q && now_q >= evt_q;
  assign evt_o = due || run_q;
  assign done_o = done_q;
  assign dma_o = run_q;
  assign addr_o = ma_q[14:0];
  assign daddr_o = {da_q, i_q};
  assign wdata_o = drdata_i;
  assign we_o = run_q && !wr_q && !ma_q[15];
  assign dwdata_o = ma_q[15] ? 18'd0 : rdata_i;   // no memory above 77777
  assign dwe_o = run_q && wr_q;

  // Delay of a start: ((sector & 1) * 256 - position), 512 added when not
  // positive, times the word time.
  function automatic logic [31:0] delay(input logic [8:0] da, input logic [8:0] p);
    logic signed [11:0] t;
    t = 12'($signed({3'b000, da[0], 8'd0})) - 12'($signed({3'b000, p}));
    if (t <= 0) t = t + 12'sd512;
    delay = 32'(t) * 32'(DRM_TIME);
  endfunction

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      ma_q <= '0; da_q <= '0; wr_q <= 1'b0; done_q <= 1'b0; act_q <= 1'b0; run_q <= 1'b0;
      i_q <= '0; now_q <= '0; evt_q <= '0; sub_q <= '0; pos_q <= '0;
    end else begin
      if (inst_i) begin
        now_q <= now_q + 32'd1;
        if (sub_q == 4'(DRM_TIME - 1)) begin
          sub_q <= '0; pos_q <= pos_q + 9'd1;
        end else sub_q <= sub_q + 4'd1;
      end
      if (run_q) begin
        ma_q <= ma_q + 16'd1;
        i_q <= i_q + 8'd1;
        if (i_q == 8'd255) begin
          run_q <= 1'b0; done_q <= 1'b1; da_q <= da_q + 9'd1;
        end
      end else if (due && evt_ack_i) begin
        act_q <= 1'b0; run_q <= 1'b1; i_q <= '0;
      end
      if (strobe_i) begin
        unique case (dev_i)
          6'o60: if ((pulse_i & 6'o27) == 6'o06) begin
            ma_q <= ac_i[15:0]; wr_q <= pulse_i[5];
          end
          6'o61: begin
            if (pulse_i[1]) done_q <= 1'b0;
            if (pulse_i[2]) begin
              da_q <= ac_i[8:0];
              if (!act_q) begin act_q <= 1'b1; evt_q <= now_q + delay(ac_i[8:0], pos_q); end
            end
          end
          6'o62: if (pulse_i[2]) begin
            done_q <= 1'b0;
            if (!act_q) begin act_q <= 1'b1; evt_q <= now_q + delay(da_q, pos_q); end
          end
          6'o33: if (pulse_i == 6'o02) begin   // CAF: SIMH drm_reset
            da_q <= '0; ma_q <= '0; wr_q <= 1'b0; done_q <= 1'b0; act_q <= 1'b0;
          end
          default: ;
        endcase
      end
    end
  end
endmodule

`endif
