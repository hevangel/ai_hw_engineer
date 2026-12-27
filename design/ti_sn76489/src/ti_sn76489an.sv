// TI SN76489AN programmable sound generator (functional).
//
// ce_i is the chip clock (3.579545 MHz on the SG-1000). Three square-wave
// tone channels and one noise channel, each with 2 dB attenuation steps.
// The discrete TI part has a 15-bit noise register tapped at bits 0 and 1,
// and a tone period of 0 counts as 0x400.
module ti_sn76489an (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        ce_i,
    input  logic        we_i,       // one-clock write strobe
    input  logic [7:0]  d_i,
    output logic        ready_o,    // low while a write is being taken
    output logic [3:0]  chan_o,     // square/noise outputs before attenuation
    output logic [15:0] audio_o     // unsigned mix, 0 is silence
);
  logic [9:0]  period [3];
  logic [3:0]  att [4];
  logic [2:0]  noise_ctl;
  logic [2:0]  latched;             // {channel, type}
  logic [3:0]  prescale;            // divide ce_i by 16
  logic [10:0] cnt [3];
  logic [2:0]  tone;
  logic [6:0]  ncnt;
  logic        nff;
  logic [14:0] lfsr;
  logic [5:0]  busy;

  assign ready_o = (busy == 6'd0);
  assign chan_o  = {lfsr[0], tone};

  // round(8191 * 10^(-n/10)), n = attenuation step; step 15 is off.
  function automatic logic [15:0] level(input logic [3:0] a);
    case (a)
      4'd0: level = 16'd8191;
      4'd1: level = 16'd6506;
      4'd2: level = 16'd5168;
      4'd3: level = 16'd4105;
      4'd4: level = 16'd3261;
      4'd5: level = 16'd2590;
      4'd6: level = 16'd2058;
      4'd7: level = 16'd1634;
      4'd8: level = 16'd1298;
      4'd9: level = 16'd1031;
      4'd10: level = 16'd819;
      4'd11: level = 16'd651;
      4'd12: level = 16'd517;
      4'd13: level = 16'd411;
      4'd14: level = 16'd326;
      default: level = 16'd0;
    endcase
  endfunction

  always_comb begin
    audio_o = (chan_o[0] ? level(att[0]) : 16'd0)
            + (chan_o[1] ? level(att[1]) : 16'd0)
            + (chan_o[2] ? level(att[2]) : 16'd0)
            + (chan_o[3] ? level(att[3]) : 16'd0);
  end

  wire tick = ce_i && (prescale == 4'd15);
  wire [2:0] sel = d_i[7] ? d_i[6:4] : latched;
  wire [14:0] lfsr_next = {noise_ctl[2] ? lfsr[0] ^ lfsr[1] : lfsr[0], lfsr[14:1]};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      // ASSUMPTION: the discrete part powers up with random registers; the
      // model resets to silence (spec ledger).
      for (int i = 0; i < 3; i++) begin
        period[i] <= 10'd0;
        cnt[i] <= 11'd1;
      end
      for (int i = 0; i < 4; i++) att[i] <= 4'hF;
      noise_ctl <= 3'd0;
      latched <= 3'd0;
      prescale <= 4'd0;
      tone <= 3'd0;
      ncnt <= 7'd1;
      nff <= 1'b0;
      lfsr <= 15'h4000;
      busy <= 6'd0;
    end else begin
      if (ce_i) begin
        prescale <= prescale + 4'd1;
        if (busy != 6'd0) busy <= busy - 6'd1;
      end

      if (tick) begin
        for (int i = 0; i < 3; i++) begin
          if (cnt[i] <= 11'd1) begin
            cnt[i]  <= (period[i] == 10'd0) ? 11'h400 : {1'b0, period[i]};
            tone[i] <= !tone[i];
          end else begin
            cnt[i] <= cnt[i] - 11'd1;
          end
        end
        // Noise shifts on each rising edge of its divider flip-flop, which
        // is clocked every 16/32/64 ticks, or on tone 2's rising edge.
        if (noise_ctl[1:0] != 2'b11) begin
          if (ncnt <= 7'd1) begin
            ncnt <= 7'd16 << noise_ctl[1:0];
            nff  <= !nff;
            if (!nff) lfsr <= lfsr_next;
          end else begin
            ncnt <= ncnt - 7'd1;
          end
        end else if (cnt[2] <= 11'd1 && !tone[2]) begin
          lfsr <= lfsr_next;
        end
      end

      if (we_i) begin
        busy <= 6'd32;
        if (d_i[7]) latched <= d_i[6:4];
        if (sel[0]) begin
          att[sel[2:1]] <= d_i[3:0];
        end else if (sel[2:1] == 2'd3) begin
          noise_ctl <= d_i[2:0];
          lfsr <= 15'h4000;
        end else if (d_i[7]) begin
          period[sel[2:1]][3:0] <= d_i[3:0];
        end else begin
          period[sel[2:1]][9:4] <= d_i[5:0];
        end
      end
    end
  end

`ifdef FORMAL
  `include "ti_sn76489an_props.sv"
`endif
endmodule
