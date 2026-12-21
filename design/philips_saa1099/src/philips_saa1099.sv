// Philips SAA1099 6-voice stereo Programmable Sound Generator (1984).
// Used in dual-chip configuration on Creative Music System (C/MS) / Game Blaster
// and upgrade sockets on Sound Blaster 1.0.
//
// Bus note: A0 = 1 selects Address write; A0 = 0 selects Data write.
// See spec/spec.md for register map and ASSUMPTION S1-S3.
module philips_saa1099 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               osc_ce_i,
    input  logic               cs_n_i,
    input  logic               wr_n_i,
    input  logic               a0_i,
    input  logic [7:0]         d_i,
    output logic               dtack_n_o,
    output logic signed [15:0] sample_l_o,
    output logic signed [15:0] sample_r_o,
    output logic               sample_valid_o
);
    assign dtack_n_o = !(!cs_n_i && !wr_n_i);

    // Registers
    logic [4:0] addr_latch;
    logic [3:0] amp_l    [0:5];
    logic [3:0] amp_r    [0:5];
    logic [7:0] freq     [0:5];
    logic [2:0] octave   [0:5];
    logic [5:0] freq_en;
    logic [5:0] noise_en;
    logic [1:0] noise_ctrl [0:1];
    logic [7:0] env_ctrl   [0:1];
    logic       sound_en;
    logic       freq_reset;

    // Tone generators (6 channels)
    logic [16:0] tone_cnt [0:5];
    logic        tone_out [0:5];

    // Noise generators (2 LFSRs: N0 for ch 0..2, N1 for ch 3..5)
    logic [10:0] noise_cnt [0:1];
    logic [17:0] noise_lfsr[0:1];

    // Envelope generators (E0 for ch 2, E1 for ch 5)
    logic [3:0]  env_phase [0:1];
    logic        env_dir   [0:1]; // 0 = first half, 1 = second half
    logic        env_ended [0:1];

    // Sample cadence divider (144 osc_ce_i ticks = 49,715.90 Hz at 7.15909 MHz)
    logic [7:0]  sample_div;

    // Helper: half-period in osc_ce_i ticks = (511 - freq) << (8 - octave)
    function automatic logic [16:0] tone_period(input logic [7:0] f, input logic [2:0] oct);
        logic [8:0] inv_f;
        inv_f = 9'd511 - {1'b0, f};
        tone_period = ({8'd0, inv_f}) << (4'd8 - {1'b0, oct});
    endfunction

    // Helper: compute envelope amplitude (0..15) for left/right
    function automatic logic [3:0] eval_env(
        input logic [4:0] ctrl,
        input logic [3:0] ph,
        input logic       dir,
        input logic       ended,
        input logic       is_right
    );
        logic [2:0] shape;
        logic [3:0] raw_lvl;
        logic       res3;
        shape = ctrl[3:1];
        res3  = ctrl[4];
        case (shape)
            3'd0: raw_lvl = 4'd0;
            3'd1: raw_lvl = 4'd15;
            3'd2: raw_lvl = ended ? 4'd0 : (4'd15 - ph);
            3'd3: raw_lvl = 4'd15 - ph;
            3'd4: raw_lvl = ended ? 4'd0 : (dir ? (4'd15 - ph) : ph);
            3'd5: raw_lvl = dir ? (4'd15 - ph) : ph;
            3'd6: raw_lvl = ended ? 4'd0 : ph;
            3'd7: raw_lvl = ph;
        endcase
        if (res3) begin
            raw_lvl = {raw_lvl[3:1], 1'b0};
        end
        if (is_right && ctrl[0]) begin
            eval_env = 4'd15 - raw_lvl;
        end else begin
            eval_env = raw_lvl;
        end
    endfunction

    // Combinational stereo mixer
    logic signed [15:0] mix_l_comb;
    logic signed [15:0] mix_r_comb;

    always_comb begin
        logic [3:0] ch_l, ch_r;
        logic       t_bit, n_bit, out_hi;
        logic signed [15:0] acc_l, acc_r;
        ch_l   = 4'd0;
        ch_r   = 4'd0;
        t_bit  = 1'b0;
        n_bit  = 1'b0;
        out_hi = 1'b0;
        acc_l  = 16'sd0;
        acc_r  = 16'sd0;
        if (sound_en) begin
            for (int c = 0; c < 6; c = c + 1) begin
                t_bit = tone_out[c];
                n_bit = (c < 3) ? noise_lfsr[0][0] : noise_lfsr[1][0];
                if (c == 2 && env_ctrl[0][7]) begin
                    ch_l = eval_env(env_ctrl[0][4:0], env_phase[0], env_dir[0], env_ended[0], 1'b0);
                    ch_r = eval_env(env_ctrl[0][4:0], env_phase[0], env_dir[0], env_ended[0], 1'b1);
                end else if (c == 5 && env_ctrl[1][7]) begin
                    ch_l = eval_env(env_ctrl[1][4:0], env_phase[1], env_dir[1], env_ended[1], 1'b0);
                    ch_r = eval_env(env_ctrl[1][4:0], env_phase[1], env_dir[1], env_ended[1], 1'b1);
                end else begin
                    ch_l = amp_l[c];
                    ch_r = amp_r[c];
                end

                if (freq_en[c] && noise_en[c]) begin
                    // Combined tone + noise
                    out_hi = t_bit && n_bit;
                end else if (freq_en[c]) begin
                    out_hi = t_bit;
                end else if (noise_en[c]) begin
                    out_hi = n_bit;
                end else begin
                    out_hi = 1'b0;
                end

                // Each channel contributes +/- (amp * 256) when active (6 * 15 * 256 = 23040 max)
                if (freq_en[c] || noise_en[c]) begin
                    acc_l = acc_l + (out_hi ? $signed({4'd0, ch_l, 8'd0}) : -$signed({4'd0, ch_l, 8'd0}));
                    acc_r = acc_r + (out_hi ? $signed({4'd0, ch_r, 8'd0}) : -$signed({4'd0, ch_r, 8'd0}));
                end
            end
        end
        mix_l_comb = acc_l;
        mix_r_comb = acc_r;
    end

    // Unused bits sink
    logic _unused_saa;
    assign _unused_saa = &{1'b0, d_i[7:5], tone_wrap[5], tone_wrap[2], env_ctrl[0][6], env_ctrl[1][6]};

    logic [5:0] tone_wrap;
    logic [1:0] env_step_trig;

    always_comb begin
        for (int c = 0; c < 6; c = c + 1) begin
            tone_wrap[c] = (tone_cnt[c] == 17'd0);
        end
        env_step_trig[0] = env_ctrl[0][7] && !env_ctrl[0][5] && tone_wrap[1];
        env_step_trig[1] = env_ctrl[1][7] && !env_ctrl[1][5] && tone_wrap[4];
    end

    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr_latch     <= 5'd0;
            freq_en        <= 6'd0;
            noise_en       <= 6'd0;
            noise_ctrl[0]  <= 2'd0;
            noise_ctrl[1]  <= 2'd0;
            env_ctrl[0]    <= 8'd0;
            env_ctrl[1]    <= 8'd0;
            sound_en       <= 1'b0;
            freq_reset     <= 1'b0;
            sample_div     <= 8'd0;
            sample_l_o     <= 16'sd0;
            sample_r_o     <= 16'sd0;
            sample_valid_o <= 1'b0;
            for (i = 0; i < 6; i = i + 1) begin
                amp_l[i]    <= 4'd0;
                amp_r[i]    <= 4'd0;
                freq[i]     <= 8'd0;
                octave[i]   <= 3'd0;
                tone_cnt[i] <= 17'd0;
                tone_out[i] <= 1'b0;
            end
            for (i = 0; i < 2; i = i + 1) begin
                noise_cnt[i]  <= 11'd0;
                noise_lfsr[i] <= 18'h00001;
                env_phase[i]  <= 4'd0;
                env_dir[i]    <= 1'b0;
                env_ended[i]  <= 1'b0;
            end
        end else begin
            sample_valid_o <= 1'b0;

            if (osc_ce_i) begin
                if (freq_reset) begin
                    for (i = 0; i < 6; i = i + 1) begin
                        tone_cnt[i] <= 17'd0;
                        tone_out[i] <= 1'b0;
                    end
                    for (i = 0; i < 2; i = i + 1) begin
                        noise_cnt[i]  <= 11'd0;
                        noise_lfsr[i] <= 18'h00001;
                    end
                end else begin
                    // Advance 6 tone counters
                    for (i = 0; i < 6; i = i + 1) begin
                        if (tone_cnt[i] == 17'd0) begin
                            tone_cnt[i] <= tone_period(freq[i], octave[i]);
                            tone_out[i] <= ~tone_out[i];
                        end else begin
                            tone_cnt[i] <= tone_cnt[i] - 17'd1;
                        end
                    end

                    // Advance 2 noise generators
                    for (i = 0; i < 2; i = i + 1) begin
                        logic n_tick;
                        if (noise_ctrl[i] == 2'd3) begin
                            n_tick = (i == 0) ? tone_wrap[0] : tone_wrap[3];
                        end else begin
                            if (noise_cnt[i] == 11'd0) begin
                                case (noise_ctrl[i])
                                    2'd0: noise_cnt[i] <= 11'd255;
                                    2'd1: noise_cnt[i] <= 11'd511;
                                    default: noise_cnt[i] <= 11'd1023;
                                endcase
                                n_tick = 1'b1;
                            end else begin
                                noise_cnt[i] <= noise_cnt[i] - 11'd1;
                                n_tick = 1'b0;
                            end
                        end
                        if (n_tick) begin
                            noise_lfsr[i] <= {noise_lfsr[i][0] ^ noise_lfsr[i][7], noise_lfsr[i][17:1]};
                        end
                    end

                    // Advance 2 internal-clocked envelope generators
                    for (i = 0; i < 2; i = i + 1) begin
                        if (env_step_trig[i] && !env_ended[i]) begin
                            logic [3:0] step_sz;
                            step_sz = env_ctrl[i][4] ? 4'd2 : 4'd1;
                            if (env_phase[i] >= (4'd15 - step_sz + 4'd1)) begin
                                env_phase[i] <= 4'd0;
                                case (env_ctrl[i][3:1])
                                    3'd2, 3'd6: env_ended[i] <= 1'b1;
                                    3'd4: begin
                                        if (env_dir[i]) env_ended[i] <= 1'b1;
                                        else env_dir[i] <= 1'b1;
                                    end
                                    3'd5: env_dir[i] <= ~env_dir[i];
                                    default: ;
                                endcase
                            end else begin
                                env_phase[i] <= env_phase[i] + step_sz;
                            end
                        end
                    end
                end

                // Sample strobe every 144 osc_ce_i ticks (49,715.9 Hz)
                if (sample_div == 8'd143) begin
                    sample_div     <= 8'd0;
                    sample_l_o     <= mix_l_comb;
                    sample_r_o     <= mix_r_comb;
                    sample_valid_o <= 1'b1;
                end else begin
                    sample_div <= sample_div + 8'd1;
                end
            end

            // CPU register writes (A0=1 -> Address, A0=0 -> Data)
            if (!cs_n_i && !wr_n_i) begin
                if (a0_i) begin
                    addr_latch <= d_i[4:0];
                end else begin
                    case (addr_latch)
                        5'h00, 5'h01, 5'h02, 5'h03, 5'h04, 5'h05: begin
                            amp_l[addr_latch[2:0]] <= d_i[3:0];
                            amp_r[addr_latch[2:0]] <= d_i[7:4];
                        end
                        5'h08, 5'h09, 5'h0A, 5'h0B, 5'h0C, 5'h0D: begin
                            freq[addr_latch[2:0]] <= d_i;
                        end
                        5'h10: begin
                            octave[0] <= d_i[2:0];
                            octave[1] <= d_i[6:4];
                        end
                        5'h11: begin
                            octave[2] <= d_i[2:0];
                            octave[3] <= d_i[6:4];
                        end
                        5'h12: begin
                            octave[4] <= d_i[2:0];
                            octave[5] <= d_i[6:4];
                        end
                        5'h14: freq_en  <= d_i[5:0];
                        5'h15: noise_en <= d_i[5:0];
                        5'h16: begin
                            noise_ctrl[0] <= d_i[1:0];
                            noise_ctrl[1] <= d_i[5:4];
                        end
                        5'h18: begin
                            env_ctrl[0]  <= d_i;
                            env_phase[0] <= 4'd0;
                            env_dir[0]   <= 1'b0;
                            env_ended[0] <= 1'b0;
                        end
                        5'h19: begin
                            env_ctrl[1]  <= d_i;
                            env_phase[1] <= 4'd0;
                            env_dir[1]   <= 1'b0;
                            env_ended[1] <= 1'b0;
                        end
                        5'h1C: begin
                            sound_en   <= d_i[0];
                            freq_reset <= d_i[1];
                        end
                        default: ;
                    endcase
                end
            end
        end
    end

`ifdef FORMAL
    logic f_past_valid;
    initial f_past_valid = 1'b0;

    always_ff @(posedge clk) begin
        f_past_valid <= 1'b1;
    end

    always_comb begin
        if (!f_past_valid) begin
            assume(!rst_n);
        end else begin
            assume(rst_n);
        end
        assert(dtack_n_o == !(!cs_n_i && !wr_n_i));
        if (!sound_en) begin
            assert(mix_l_comb == 16'sd0);
            assert(mix_r_comb == 16'sd0);
        end
    end

    always_ff @(posedge clk) begin
        if (f_past_valid) begin
            if (!$past(rst_n)) begin
                assert(sound_en == 1'b0);
                assert(sample_l_o == 16'sd0);
                assert(sample_r_o == 16'sd0);
                assert(sample_valid_o == 1'b0);
            end
            cover(!dtack_n_o && a0_i);
            cover(!dtack_n_o && !a0_i && addr_latch == 5'h1C && d_i[0]);
            cover(sound_en && (freq_en != 6'd0));
        end
    end
`endif
endmodule
