// Namco 3-channel 4-bit wavetable sound generator (WSG) - functional model.
//
// Three voices, each with a phase accumulator, frequency, waveform selector
// and volume. Every clock each voice advances its phase by its frequency and
// emits a 4-bit waveform sample scaled by volume; the three channels are
// mixed and clamped to a 4-bit DAC. Registers are programmed by memory writes
// to 0x5040-0x505F (sound_addr/sound_wdata/sound_wr) and gated by
// sound_enable. The exact nybble interpretation depends on the copyrighted
// Namco sound sequencer ROM, so the register map below is a functional
// approximation recorded in the spec assumption ledger.
//
// Register map (sound_addr[5:0], 4-bit values):
//   0x05 voice0 waveform, 0x0A voice1 waveform, 0x0F voice2 waveform
//   0x10-0x14 voice0 frequency (5 nybbles), 0x15 voice0 volume
//   0x16-0x1A voice1 frequency, 0x1B voice1 volume
//   0x1C-0x1E voice2 frequency, 0x1F voice2 volume
module pac_man_wsg (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        sound_enable,
    input  logic        sound_wr,
    input  logic [5:0]  sound_addr,
    input  logic [7:0]  sound_wdata,
    output logic [3:0]  audio_out
);
    typedef struct packed {
        logic [31:0] phase;
        logic [31:0] freq;
        logic [3:0]  volume;
        logic [2:0]  waveform;
    } voice_t;

    voice_t voice [0:2];
    logic [3:0] sample [0:2];

    // Waveform tables: 8 waveforms x 32 samples, 4-bit each.
    function automatic logic [3:0] wave(input logic [2:0] w, input logic [4:0] idx);
        case (w)
            3'd0: begin // sine
                case (idx)
                    5'd0: wave = 4'd8;  5'd1: wave = 4'd9;  5'd2: wave = 4'd11; 5'd3: wave = 4'd12;
                    5'd4: wave = 4'd13; 5'd5: wave = 4'd14; 5'd6: wave = 4'd14; 5'd7: wave = 4'd14;
                    5'd8: wave = 4'd14; 5'd9: wave = 4'd13; 5'd10: wave = 4'd12; 5'd11: wave = 4'd11;
                    5'd12: wave = 4'd9; 5'd13: wave = 4'd8;  5'd14: wave = 4'd6;  5'd15: wave = 4'd5;
                    5'd16: wave = 4'd3; 5'd17: wave = 4'd2;  5'd18: wave = 4'd1;  5'd19: wave = 4'd1;
                    5'd20: wave = 4'd1; 5'd21: wave = 4'd1;  5'd22: wave = 4'd2;  5'd23: wave = 4'd3;
                    5'd24: wave = 4'd5; 5'd25: wave = 4'd6;  5'd26: wave = 4'd8;  5'd27: wave = 4'd9;
                    5'd28: wave = 4'd11; 5'd29: wave = 4'd12; 5'd30: wave = 4'd13; 5'd31: wave = 4'd14;
                endcase
            end
            3'd1: begin // square
                wave = (idx < 16) ? 4'd14 : 4'd2;
            end
            3'd2: begin // saw
                wave = idx[3:0];
            end
            3'd3: begin // triangle
                wave = (idx < 16) ? idx[3:0] : (4'd15 - idx[3:0]);
            end
            3'd4: begin // noise (LFSR-ish from index)
                wave = {idx[1:0], idx[4], idx[2]};
            end
            default: wave = 4'd8;
        endcase
    endfunction

    always_comb begin
        for (int v = 0; v < 3; v = v + 1)
            sample[v] = wave(voice[v].waveform, voice[v].phase[28:24]);
    end

    // Mix: sum samples scaled by volume, clamp to 4-bit.
    logic [7:0] mix;
    always_comb begin
        mix = 8'd0;
        for (int v = 0; v < 3; v = v + 1)
            mix = mix + (sample[v] & {4{voice[v].volume != 4'd0}});
        audio_out = (mix > 4'hf) ? 4'hf : mix[3:0];
    end

    // Register writes (one-cycle events).
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            for (int v = 0; v < 3; v = v + 1) begin
                voice[v].phase   <= 32'd0;
                voice[v].freq    <= 32'd0;
                voice[v].volume  <= 4'd0;
                voice[v].waveform <= 3'd0;
            end
        end else begin
            for (int v = 0; v < 3; v = v + 1)
                voice[v].phase <= voice[v].phase + voice[v].freq;

            if (sound_wr && sound_enable) begin
                unique case (sound_addr)
                    6'd5:  voice[0].waveform <= sound_wdata[2:0];
                    6'd10: voice[1].waveform <= sound_wdata[2:0];
                    6'd15: voice[2].waveform <= sound_wdata[2:0];
                    6'd16: voice[0].freq[3:0]   <= sound_wdata[3:0];
                    6'd17: voice[0].freq[7:4]   <= sound_wdata[3:0];
                    6'd18: voice[0].freq[11:8]  <= sound_wdata[3:0];
                    6'd19: voice[0].freq[15:12] <= sound_wdata[3:0];
                    6'd20: voice[0].freq[19:16] <= sound_wdata[3:0];
                    6'd21: voice[0].volume <= sound_wdata[3:0];
                    6'd22: voice[1].freq[3:0]   <= sound_wdata[3:0];
                    6'd23: voice[1].freq[7:4]   <= sound_wdata[3:0];
                    6'd24: voice[1].freq[11:8]  <= sound_wdata[3:0];
                    6'd25: voice[1].freq[15:12] <= sound_wdata[3:0];
                    6'd26: voice[1].freq[19:16] <= sound_wdata[3:0];
                    6'd27: voice[1].volume <= sound_wdata[3:0];
                    6'd28: voice[2].freq[3:0]   <= sound_wdata[3:0];
                    6'd29: voice[2].freq[7:4]   <= sound_wdata[3:0];
                    6'd30: voice[2].freq[11:8]  <= sound_wdata[3:0];
                    6'd31: voice[2].freq[15:12] <= sound_wdata[3:0];
                    default: ;
                endcase
            end
        end
    end
endmodule
