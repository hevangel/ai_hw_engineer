// Yamaha YM3812 (OPL2) FM Operator Type-L II sound synthesizer.
//
// Implements the full 9-channel / 18-operator FM synthesizer, 4 waveforms,
// dual programmable timers (80 us / 320 us), AM/VIB LFOs, 5-voice rhythm
// percussion with 23-bit LFSR noise, CSM mode, 16-bit linear PCM output at
// clk_m/72 (~49,716 Hz at 3.579545 MHz), and companion YM3014B DAC encoding.
//
// Sources: Yamaha YM3812 Application Manual (1985/1987); Yamaha YM3014B
// Data Sheet. See spec/spec.md for register map and ASSUMPTION O1-O6.
module yamaha_ym3812 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               osc_ce_i,
    input  logic               ic_n_i,
    input  logic               cs_n_i,
    input  logic               rd_n_i,
    input  logic               wr_n_i,
    input  logic               a0_i,
    input  logic [7:0]         d_i,
    output logic [7:0]         d_o,
    output logic               d_oe_o,
    output logic               irq_n_o,
    output logic signed [15:0] sample_o,
    output logic               sample_valid_o,
    output logic [9:0]         dac_mant_o,
    output logic [2:0]         dac_exp_o,
    output logic               dac_mo_o,
    output logic               dac_sh_o,
    output logic               dac_sy_o
);
    // ------------------------------------------------------------------
    // Address latch & global registers
    // ------------------------------------------------------------------
    logic [7:0] addr_latch;
    logic       reg_wse;       // 0x01[5] Waveform Select Enable
    logic [4:0] reg_test;      // 0x01[4:0] LSI test bits (ASSUMPTION O2)
    logic [7:0] reg_t1_reload; // 0x02
    logic [7:0] reg_t2_reload; // 0x03
    logic       reg_mt1;       // 0x04[6]
    logic       reg_mt2;       // 0x04[5]
    logic       reg_st2;       // 0x04[1]
    logic       reg_st1;       // 0x04[0]
    logic       reg_csm;       // 0x08[7]
    logic       reg_note_sel;  // 0x08[6]
    logic       reg_dam;       // 0xBD[7]
    logic       reg_dvb;       // 0xBD[6]
    logic       reg_ryt;       // 0xBD[5]
    logic [4:0] reg_rhythm;    // 0xBD[4:0] = {BD, SD, TOM, TC, HH}

    // Per-operator register arrays (18 slots: slot = ch*2 + op)
    logic       op_am  [0:17];
    logic       op_vib [0:17];
    logic       op_egt [0:17];
    logic       op_ksr [0:17];
    logic [3:0] op_mult[0:17];
    logic [1:0] op_ksl [0:17];
    logic [5:0] op_tl  [0:17];
    logic [3:0] op_ar  [0:17];
    logic [3:0] op_dr  [0:17];
    logic [3:0] op_sl  [0:17];
    logic [3:0] op_rr  [0:17];
    logic [1:0] op_ws  [0:17];

    // Per-channel register arrays (9 channels)
    logic [9:0] ch_fnum [0:8];
    logic [2:0] ch_block[0:8];
    logic       ch_kon  [0:8];
    logic [2:0] ch_fb   [0:8];
    logic       ch_cnt  [0:8];

    // Unused test register bits sink
    logic _unused_test;
    assign _unused_test = &{1'b0, reg_test};

    // ------------------------------------------------------------------
    // Timers (T1 = 288 PhiM / count, T2 = 1152 PhiM / count)
    // ------------------------------------------------------------------
    logic [8:0]  t1_prescale;
    logic [10:0] t2_prescale;
    logic [7:0]  t1_cnt;
    logic [7:0]  t2_cnt;
    logic        ft1;
    logic        ft2;
    logic        csm_pend;
    logic        csm_active;

    logic irq_flag;
    assign irq_flag = (ft1 && !reg_mt1) || (ft2 && !reg_mt2);
    assign irq_n_o  = !irq_flag;

    // CPU bus read (ASSUMPTION O3: A0=1 returns 8'h00)
    assign d_oe_o = !cs_n_i && !rd_n_i;
    assign d_o    = a0_i ? 8'h00 : {irq_flag, ft1, ft2, 5'b00000};

    // ------------------------------------------------------------------
    // Operator register offset -> slot index (0..17) decoder
    // ------------------------------------------------------------------
    function automatic logic [5:0] decode_op_slot(input logic [4:0] off);
        // Returns {valid, slot[4:0]}
        case (off)
            5'h00: decode_op_slot = {1'b1, 5'd0};
            5'h03: decode_op_slot = {1'b1, 5'd1};
            5'h01: decode_op_slot = {1'b1, 5'd2};
            5'h04: decode_op_slot = {1'b1, 5'd3};
            5'h02: decode_op_slot = {1'b1, 5'd4};
            5'h05: decode_op_slot = {1'b1, 5'd5};
            5'h08: decode_op_slot = {1'b1, 5'd6};
            5'h0B: decode_op_slot = {1'b1, 5'd7};
            5'h09: decode_op_slot = {1'b1, 5'd8};
            5'h0C: decode_op_slot = {1'b1, 5'd9};
            5'h0A: decode_op_slot = {1'b1, 5'd10};
            5'h0D: decode_op_slot = {1'b1, 5'd11};
            5'h10: decode_op_slot = {1'b1, 5'd12};
            5'h13: decode_op_slot = {1'b1, 5'd13};
            5'h11: decode_op_slot = {1'b1, 5'd14};
            5'h14: decode_op_slot = {1'b1, 5'd15};
            5'h12: decode_op_slot = {1'b1, 5'd16};
            5'h15: decode_op_slot = {1'b1, 5'd17};
            default: decode_op_slot = {1'b0, 5'd0};
        endcase
    endfunction

    // ------------------------------------------------------------------
    // Operator synthesis state (18 time-multiplexed slots)
    // ------------------------------------------------------------------
    localparam logic [1:0] EG_REL = 2'd0;
    localparam logic [1:0] EG_ATK = 2'd1;
    localparam logic [1:0] EG_DEC = 2'd2;
    localparam logic [1:0] EG_SUS = 2'd3;

    logic [1:0]  sub_cnt;       // 0..3 (4 PhiM cycles per slot)
    logic [4:0]  slot_idx;      // 0..17 (72 PhiM cycles per sample)
    logic [19:0] eg_timer;      // increments once per sample
    logic [5:0]  am_sub;        // 0..63 (AM counter advances every 64 samples)
    logic [7:0]  am_cnt;        // 0..209 triangle wave
    logic [9:0]  vib_sub;       // 0..1023 (VIB advances every 1024 samples)
    logic [2:0]  vib_cnt;       // 0..7 vibrato phase
    logic [22:0] lfsr;          // 23-bit rhythm noise LFSR

    logic [18:0]        pg_phase [0:17];
    logic [1:0]         eg_state [0:17];
    logic [8:0]         eg_level [0:17];
    logic               key_prev [0:17];
    logic signed [13:0] op_prev1 [0:8];  // Op0 t-1 output per channel
    logic signed [13:0] op_prev2 [0:8];  // Op0 t-2 output per channel
    logic signed [17:0] sample_acc;
    logic signed [15:0] sample_latched;

    // Combinational evaluation for active slot
    logic [3:0]  cur_ch;
    logic        cur_op;
    logic        cur_key;
    logic        key_rise;
    logic        key_fall;

    // Effective key-on per slot (normal + rhythm + CSM)
    always_comb begin
        cur_ch = slot_idx[4:1];
        cur_op = slot_idx[0];
        if (reg_ryt && cur_ch >= 4'd6) begin
            case (slot_idx)
                5'd12, 5'd13: cur_key = ch_kon[6] || reg_rhythm[4]; // BD
                5'd14:        cur_key = ch_kon[7] || reg_rhythm[0]; // HH
                5'd15:        cur_key = ch_kon[7] || reg_rhythm[3]; // SD
                5'd16:        cur_key = ch_kon[8] || reg_rhythm[2]; // TOM
                5'd17:        cur_key = ch_kon[8] || reg_rhythm[1]; // TC
                default:      cur_key = 1'b0;
            endcase
        end else begin
            cur_key = ch_kon[cur_ch] || csm_active;
        end
        key_rise = cur_key && !key_prev[slot_idx];
        key_fall = !cur_key && key_prev[slot_idx];
    end

    // Vibrato delta computation
    logic [9:0]  fnum_cur;
    logic [2:0]  block_cur;
    logic signed [10:0] fnum_vib_s;
    logic [10:0] fnum_vib;
    logic [2:0]  vib_delta;

    always_comb begin
        fnum_cur   = ch_fnum[cur_ch];
        block_cur  = ch_block[cur_ch];
        fnum_vib_s = 11'sd0;
        case (vib_cnt[1:0])
            2'd0: vib_delta = 3'd0;
            2'd1: vib_delta = fnum_cur[9:7] >> 1;
            2'd2: vib_delta = fnum_cur[9:7];
            2'd3: vib_delta = fnum_cur[9:7] >> 1;
        endcase
        if (!reg_dvb) begin
            vib_delta = vib_delta >> 1;
        end
        if (op_vib[slot_idx]) begin
            if (vib_cnt[2]) begin
                fnum_vib_s = $signed({1'b0, fnum_cur}) - $signed({8'd0, vib_delta});
            end else begin
                fnum_vib_s = $signed({1'b0, fnum_cur}) + $signed({8'd0, vib_delta});
            end
            fnum_vib = fnum_vib_s[10] ? 11'd0 : fnum_vib_s[10:0];
        end else begin
            fnum_vib = {1'b0, fnum_cur};
        end
    end

    // Phase increment
    logic [18:0] pg_base;
    logic [23:0] pg_prod;
    logic [18:0] pg_inc;
    logic        _unused_pg;
    always_comb begin
        pg_base = ({8'd0, fnum_vib} << block_cur) >> 1;
        pg_prod = pg_base * {14'd0, ym3812_tables_pkg::mult_half_rom(op_mult[slot_idx])};
        pg_inc  = pg_prod[19:1];
        _unused_pg = &{1'b0, pg_prod[23:20], pg_prod[0]};
    end

    // Envelope generator next state & level
    logic [1:0]  eg_state_next;
    logic [8:0]  eg_level_next;
    logic [3:0]  eg_rate_sel;
    logic [3:0]  kcode;
    logic [3:0]  rof;
    logic [6:0]  eff_rate_sum;
    logic [5:0]  eff_rate;
    logic [3:0]  rate_hi;
    logic [1:0]  rate_lo;
    logic [3:0]  eg_shift;
    logic [19:0] eg_mask;
    logic        eg_tick;
    logic [2:0]  eg_step_idx;
    logic [3:0]  eg_inc_val;
    logic [4:0]  sl_thresh;
    logic signed [13:0] atk_delta;
    logic [9:0]  eg_dec_sum;

    always_comb begin
        eg_state_next = eg_state[slot_idx];
        eg_level_next = eg_level[slot_idx];

        kcode = {block_cur, reg_note_sel ? fnum_cur[8] : fnum_cur[9]};
        rof   = op_ksr[slot_idx] ? kcode : {2'b00, kcode[3:2]};
        sl_thresh = (op_sl[slot_idx] == 4'd15) ? 5'd31 : {1'b0, op_sl[slot_idx]};

        // Select rate based on current state
        if (key_rise) begin
            eg_rate_sel = op_ar[slot_idx];
        end else if (key_fall) begin
            eg_rate_sel = op_rr[slot_idx];
        end else begin
            case (eg_state[slot_idx])
                EG_ATK: eg_rate_sel = op_ar[slot_idx];
                EG_DEC: eg_rate_sel = op_dr[slot_idx];
                EG_SUS: eg_rate_sel = op_egt[slot_idx] ? 4'd0 : op_rr[slot_idx];
                default: eg_rate_sel = op_rr[slot_idx];
            endcase
        end

        eff_rate_sum = {1'b0, eg_rate_sel, 2'b00} + {3'd0, rof};
        eff_rate     = (eff_rate_sum > 7'd63) ? 6'd63 : eff_rate_sum[5:0];
        rate_hi      = eff_rate[5:2];
        rate_lo      = eff_rate[1:0];
        eg_shift     = (rate_hi < 4'd12) ? (4'd12 - rate_hi) : 4'd0;
        eg_mask      = (20'd1 << eg_shift) - 20'd1;
        eg_tick      = (eg_rate_sel != 4'd0) && ((eg_timer & eg_mask) == 20'd0);
        eg_step_idx  = 3'((eg_timer >> eg_shift) & 20'd7);
        eg_inc_val   = ym3812_tables_pkg::eg_inc_step(rate_hi, rate_lo, eg_step_idx);

        atk_delta = ($signed({1'b1, ~eg_level[slot_idx]}) * $signed({1'b0, eg_inc_val})) >>> 3;
        eg_dec_sum = {1'b0, eg_level[slot_idx]} + {6'd0, eg_inc_val};

        if (key_rise) begin
            if (eg_rate_sel != 4'd0 && eff_rate >= 6'd60) begin
                eg_level_next = 9'd0;
                eg_state_next = EG_DEC;
            end else begin
                eg_state_next = EG_ATK;
            end
        end else if (key_fall) begin
            eg_state_next = EG_REL;
        end else begin
            case (eg_state[slot_idx])
                EG_ATK: begin
                    if (eg_level[slot_idx] == 9'd0) begin
                        eg_state_next = EG_DEC;
                    end else if (eg_tick) begin
                        if (eff_rate >= 6'd60) begin
                            eg_level_next = 9'd0;
                            eg_state_next = EG_DEC;
                        end else begin
                            if ($signed({5'd0, eg_level[slot_idx]}) + atk_delta <= 14'sd0) begin
                                eg_level_next = 9'd0;
                                eg_state_next = EG_DEC;
                            end else begin
                                eg_level_next = 9'($signed({5'd0, eg_level[slot_idx]}) + atk_delta);
                            end
                        end
                    end
                end
                EG_DEC: begin
                    if (eg_level[slot_idx][8:4] >= sl_thresh) begin
                        eg_state_next = EG_SUS;
                    end else if (eg_tick) begin
                        eg_level_next = (eg_dec_sum >= 10'd511) ? 9'd511 : eg_dec_sum[8:0];
                        if (eg_level_next[8:4] >= sl_thresh) begin
                            eg_state_next = EG_SUS;
                        end
                    end
                end
                EG_SUS: begin
                    if (!op_egt[slot_idx] && eg_tick) begin
                        eg_level_next = (eg_dec_sum >= 10'd511) ? 9'd511 : eg_dec_sum[8:0];
                    end
                end
                default: begin // EG_REL
                    if (eg_tick) begin
                        eg_level_next = (eg_dec_sum >= 10'd511) ? 9'd511 : eg_dec_sum[8:0];
                    end
                end
            endcase
        end
    end

    // Total attenuation (EG + TL + KSL + AM)
    logic signed [8:0] ksl_diff;
    logic [6:0]  ksl_clamped;
    logic [8:0]  ksl_atten;
    logic [4:0]  am_tri;
    logic [4:0]  am_atten;
    logic [12:0] total_atten;

    always_comb begin
        ksl_diff = $signed({2'b00, ym3812_tables_pkg::ksl_rom(fnum_cur[9:6])}) - $signed({3'b000, (3'd7 - block_cur), 3'b000});
        ksl_clamped = ksl_diff[8] ? 7'd0 : (ksl_diff[7] ? 7'd127 : ksl_diff[6:0]);
        // ASSUMPTION O4: YM3812 KSL encoding 00=0, 01=3.0 dB/oct, 10=1.5 dB/oct, 11=6.0 dB/oct
        case (op_ksl[slot_idx])
            2'b00: ksl_atten = 9'd0;
            2'b01: ksl_atten = {1'b0, ksl_clamped, 1'b0};
            2'b10: ksl_atten = {2'b00, ksl_clamped};
            2'b11: ksl_atten = {ksl_clamped, 2'b00};
        endcase

        // AM triangle wave: 0..26..0 over am_cnt 0..209
        if (am_cnt < 8'd105) begin
            am_tri = 5'(am_cnt >> 2);
        end else begin
            am_tri = 5'((8'd209 - am_cnt) >> 2);
        end
        am_atten = op_am[slot_idx] ? (reg_dam ? am_tri : {2'b00, am_tri[4:2]}) : 5'd0;

        total_atten = {1'b0, eg_level[slot_idx], 3'b000}
                    + {2'b00, op_tl[slot_idx], 5'b00000}
                    + {1'b0, ksl_atten, 3'b000}
                    + {5'd0, am_atten, 3'b000};
    end

    // Phase modulation, rhythm phase mixing, and Log-Sine -> Exp operator ALU
    logic signed [14:0] fb_sum;
    logic signed [14:0] fb_shifted;
    logic [9:0]         mod_in;
    logic [9:0]         base_phase;
    logic [9:0]         eff_phase;
    logic [9:0]         hh_p;
    logic [9:0]         tc_p;
    logic               rm_bit;
    logic [1:0]         ws_eff;
    logic               wave_neg;
    logic               wave_mute;
    logic [7:0]         wave_idx;
    logic [13:0]        log_sum;
    logic [12:0]        exp_shifted;
    logic signed [13:0] op_out;

    logic        _unused_mod;
    always_comb begin
        fb_sum = $signed({op_prev1[cur_ch][13], op_prev1[cur_ch]})
               + $signed({op_prev2[cur_ch][13], op_prev2[cur_ch]});
        fb_shifted = fb_sum >>> (4'd9 - {1'b0, ch_fb[cur_ch]});

        if (!cur_op) begin
            mod_in = (ch_fb[cur_ch] == 3'd0) ? 10'd0 : fb_shifted[9:0];
        end else if (!ch_cnt[cur_ch] && !(reg_ryt && cur_ch >= 4'd7)) begin
            mod_in = op_prev1[cur_ch][10:1];
        end else begin
            mod_in = 10'd0;
        end

        hh_p   = pg_phase[14][18:9];
        tc_p   = pg_phase[17][18:9];
        rm_bit = ((hh_p[2] ^ hh_p[7]) | (hh_p[3] | tc_p[5]) | (tc_p[3] ^ tc_p[5]));

        base_phase = pg_phase[slot_idx][18:9];
        if (reg_ryt && slot_idx == 5'd14) begin
            // Hi-Hat rhythm phase
            eff_phase = rm_bit ? (lfsr[0] ? 10'h2D0 : 10'h234)
                               : (lfsr[0] ? 10'h0D0 : 10'h034);
        end else if (reg_ryt && slot_idx == 5'd15) begin
            // Snare Drum rhythm phase
            eff_phase = {hh_p[8], (hh_p[8] ^ lfsr[0]), 8'h00};
        end else if (reg_ryt && slot_idx == 5'd17) begin
            // Top Cymbal rhythm phase
            eff_phase = rm_bit ? 10'h300 : 10'h100;
        end else begin
            eff_phase = base_phase + mod_in;
        end

        ws_eff = reg_wse ? op_ws[slot_idx] : 2'd0;
        case (ws_eff)
            2'd0: begin
                wave_neg  = eff_phase[9];
                wave_mute = 1'b0;
                wave_idx  = eff_phase[8] ? ~eff_phase[7:0] : eff_phase[7:0];
            end
            2'd1: begin
                wave_neg  = 1'b0;
                wave_mute = eff_phase[9];
                wave_idx  = eff_phase[8] ? ~eff_phase[7:0] : eff_phase[7:0];
            end
            2'd2: begin
                wave_neg  = 1'b0;
                wave_mute = 1'b0;
                wave_idx  = eff_phase[8] ? ~eff_phase[7:0] : eff_phase[7:0];
            end
            2'd3: begin
                wave_neg  = 1'b0;
                wave_mute = eff_phase[8];
                wave_idx  = eff_phase[7:0];
            end
        endcase

        log_sum = {1'b0, total_atten} + {2'b00, ym3812_tables_pkg::logsin_rom(wave_idx)};
        if (wave_mute || (log_sum[13:8] >= 6'd13)) begin
            exp_shifted = 13'd0;
        end else begin
            exp_shifted = ({2'b01, ym3812_tables_pkg::exp_rom(log_sum[7:0]), 1'b0}) >> log_sum[11:8];
        end
        op_out = wave_neg ? -$signed({1'b0, exp_shifted}) : $signed({1'b0, exp_shifted});
        _unused_mod = &{1'b0, fb_shifted[14:10], hh_p, tc_p};
    end

    // Channel contribution to sample accumulator
    logic signed [17:0] slot_contrib;
    always_comb begin
        slot_contrib = 18'sd0;
        if (reg_ryt && cur_ch >= 4'd6) begin
            if (slot_idx == 5'd12) begin
                slot_contrib = ch_cnt[6] ? ($signed({{4{op_out[13]}}, op_out}) <<< 1) : 18'sd0;
            end else begin
                slot_contrib = $signed({{4{op_out[13]}}, op_out}) <<< 1;
            end
        end else begin
            if (!cur_op) begin
                slot_contrib = ch_cnt[cur_ch] ? $signed({{4{op_out[13]}}, op_out}) : 18'sd0;
            end else begin
                slot_contrib = $signed({{4{op_out[13]}}, op_out});
            end
        end
    end

    // ------------------------------------------------------------------
    // Sequential state: CPU writes, timers, LFOs, LFSR, operator pipeline
    // ------------------------------------------------------------------
    logic [5:0] op_dec;
    logic [4:0] op_slot_w;
    logic [3:0] ch_w;
    logic signed [17:0] next_acc;
    logic signed [15:0] clamped_sample;
    logic               lfsr_fb;

    assign op_dec    = decode_op_slot(addr_latch[4:0]);
    assign op_slot_w = op_dec[4:0];
    assign ch_w      = addr_latch[3:0];
    assign lfsr_fb   = lfsr[0] ^ lfsr[14] ^ lfsr[15] ^ lfsr[22];

    always_comb begin
        next_acc = sample_acc + slot_contrib;
        if (next_acc > 18'sd32767) begin
            clamped_sample = 16'sd32767;
        end else if (next_acc < -18'sd32768) begin
            clamped_sample = -16'sd32768;
        end else begin
            clamped_sample = next_acc[15:0];
        end
    end

    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n || !ic_n_i) begin
            addr_latch    <= 8'h00;
            reg_wse       <= 1'b0;
            reg_test      <= 5'd0;
            reg_t1_reload <= 8'h00;
            reg_t2_reload <= 8'h00;
            reg_mt1       <= 1'b0;
            reg_mt2       <= 1'b0;
            reg_st2       <= 1'b0;
            reg_st1       <= 1'b0;
            reg_csm       <= 1'b0;
            reg_note_sel  <= 1'b0;
            reg_dam       <= 1'b0;
            reg_dvb       <= 1'b0;
            reg_ryt       <= 1'b0;
            reg_rhythm    <= 5'd0;

            t1_prescale   <= 9'd0;
            t2_prescale   <= 11'd0;
            t1_cnt        <= 8'd0;
            t2_cnt        <= 8'd0;
            ft1           <= 1'b0;
            ft2           <= 1'b0;
            csm_pend      <= 1'b0;
            csm_active    <= 1'b0;

            sub_cnt        <= 2'd0;
            slot_idx       <= 5'd0;
            eg_timer       <= 20'd0;
            am_sub         <= 6'd0;
            am_cnt         <= 8'd0;
            vib_sub        <= 10'd0;
            vib_cnt        <= 3'd0;
            lfsr           <= 23'h000001;
            sample_acc     <= 18'sd0;
            sample_latched <= 16'sd0;
            sample_o       <= 16'sd0;
            sample_valid_o <= 1'b0;

            for (i = 0; i < 18; i = i + 1) begin
                op_am[i]    <= 1'b0;
                op_vib[i]   <= 1'b0;
                op_egt[i]   <= 1'b0;
                op_ksr[i]   <= 1'b0;
                op_mult[i]  <= 4'd0;
                op_ksl[i]   <= 2'd0;
                op_tl[i]    <= 6'd0;
                op_ar[i]    <= 4'd0;
                op_dr[i]    <= 4'd0;
                op_sl[i]    <= 4'd0;
                op_rr[i]    <= 4'd0;
                op_ws[i]    <= 2'd0;
                pg_phase[i] <= 19'd0;
                eg_state[i] <= EG_REL;
                eg_level[i] <= 9'd511;
                key_prev[i] <= 1'b0;
            end
            for (i = 0; i < 9; i = i + 1) begin
                ch_fnum[i]  <= 10'd0;
                ch_block[i] <= 3'd0;
                ch_kon[i]   <= 1'b0;
                ch_fb[i]    <= 3'd0;
                ch_cnt[i]   <= 1'b0;
                op_prev1[i] <= 14'sd0;
                op_prev2[i] <= 14'sd0;
            end
        end else begin
            sample_valid_o <= 1'b0;

            // ---- Master clock domain (PhiM = 3.579545 MHz) ----
            if (osc_ce_i) begin
                // Timer 1 (288 PhiM = 80 us)
                if (reg_st1) begin
                    if (t1_prescale == 9'd287) begin
                        t1_prescale <= 9'd0;
                        if (t1_cnt == 8'hFF) begin
                            t1_cnt <= reg_t1_reload;
                            if (!reg_mt1) begin
                                ft1 <= 1'b1;
                            end
                            if (reg_csm) begin
                                csm_pend <= 1'b1;
                            end
                        end else begin
                            t1_cnt <= t1_cnt + 8'd1;
                        end
                    end else begin
                        t1_prescale <= t1_prescale + 9'd1;
                    end
                end

                // Timer 2 (1152 PhiM = 320 us)
                if (reg_st2) begin
                    if (t2_prescale == 11'd1151) begin
                        t2_prescale <= 11'd0;
                        if (t2_cnt == 8'hFF) begin
                            t2_cnt <= reg_t2_reload;
                            if (!reg_mt2) begin
                                ft2 <= 1'b1;
                            end
                        end else begin
                            t2_cnt <= t2_cnt + 8'd1;
                        end
                    end else begin
                        t2_prescale <= t2_prescale + 11'd1;
                    end
                end

                // 23-bit rhythm LFSR advances every PhiM cycle
                lfsr <= {lfsr_fb, lfsr[22:1]};

                // 18-slot time-multiplexed operator pipeline (4 PhiM / slot)
                if (sub_cnt == 2'd0) begin
                    eg_state[slot_idx] <= eg_state_next;
                    eg_level[slot_idx] <= eg_level_next;
                    key_prev[slot_idx] <= cur_key;
                    if (key_rise) begin
                        pg_phase[slot_idx] <= 19'd0;
                    end else begin
                        pg_phase[slot_idx] <= pg_phase[slot_idx] + pg_inc;
                    end
                    if (!cur_op) begin
                        op_prev2[cur_ch] <= op_prev1[cur_ch];
                        op_prev1[cur_ch] <= op_out;
                    end
                    if (slot_idx == 5'd17) begin
                        sample_latched <= clamped_sample;
                        sample_acc     <= 18'sd0;
                    end else begin
                        sample_acc <= next_acc;
                    end
                end

                if (sub_cnt == 2'd3) begin
                    sub_cnt <= 2'd0;
                    if (slot_idx == 5'd17) begin
                        slot_idx       <= 5'd0;
                        sample_o       <= sample_latched;
                        sample_valid_o <= 1'b1;
                        eg_timer       <= eg_timer + 20'd1;

                        // CSM pulse lasts exactly 1 sample across all 18 slots
                        csm_active     <= csm_pend;
                        csm_pend       <= 1'b0;

                        // AM LFO (every 64 samples, period 210)
                        if (am_sub == 6'd63) begin
                            am_sub <= 6'd0;
                            am_cnt <= (am_cnt == 8'd209) ? 8'd0 : (am_cnt + 8'd1);
                        end else begin
                            am_sub <= am_sub + 6'd1;
                        end

                        // VIB LFO (every 1024 samples, period 8)
                        if (vib_sub == 10'd1023) begin
                            vib_sub <= 10'd0;
                            vib_cnt <= vib_cnt + 3'd1;
                        end else begin
                            vib_sub <= vib_sub + 10'd1;
                        end
                    end else begin
                        slot_idx <= slot_idx + 5'd1;
                    end
                end else begin
                    sub_cnt <= sub_cnt + 2'd1;
                end
            end

            // ---- CPU Register Writes (priority over timer flag set on clear) ----
            if (!cs_n_i && !wr_n_i) begin
                if (!a0_i) begin
                    addr_latch <= d_i;
                end else begin
                    case (addr_latch)
                        8'h01: begin
                            reg_wse  <= d_i[5];
                            reg_test <= d_i[4:0];
                        end
                        8'h02: reg_t1_reload <= d_i;
                        8'h03: reg_t2_reload <= d_i;
                        8'h04: begin
                            if (d_i[7]) begin
                                // IRQ_RST clears flags and ignores bits [6:0]
                                ft1 <= 1'b0;
                                ft2 <= 1'b0;
                            end else begin
                                reg_mt1 <= d_i[6];
                                reg_mt2 <= d_i[5];
                                if (d_i[6]) ft1 <= 1'b0;
                                if (d_i[5]) ft2 <= 1'b0;
                                if (d_i[0] && !reg_st1) begin
                                    t1_cnt      <= reg_t1_reload;
                                    t1_prescale <= 9'd0;
                                end
                                if (d_i[1] && !reg_st2) begin
                                    t2_cnt      <= reg_t2_reload;
                                    t2_prescale <= 11'd0;
                                end
                                reg_st1 <= d_i[0];
                                reg_st2 <= d_i[1];
                            end
                        end
                        8'h08: begin
                            reg_csm      <= d_i[7];
                            reg_note_sel <= d_i[6];
                        end
                        8'hBD: begin
                            reg_dam    <= d_i[7];
                            reg_dvb    <= d_i[6];
                            reg_ryt    <= d_i[5];
                            reg_rhythm <= d_i[4:0];
                        end
                        default: begin
                            if (addr_latch[7:5] == 3'b001 && op_dec[5]) begin
                                // 0x20..0x35
                                op_am[op_slot_w]   <= d_i[7];
                                op_vib[op_slot_w]  <= d_i[6];
                                op_egt[op_slot_w]  <= d_i[5];
                                op_ksr[op_slot_w]  <= d_i[4];
                                op_mult[op_slot_w] <= d_i[3:0];
                            end else if (addr_latch[7:5] == 3'b010 && op_dec[5]) begin
                                // 0x40..0x55
                                op_ksl[op_slot_w] <= d_i[7:6];
                                op_tl[op_slot_w]  <= d_i[5:0];
                            end else if (addr_latch[7:5] == 3'b011 && op_dec[5]) begin
                                // 0x60..0x75
                                op_ar[op_slot_w] <= d_i[7:4];
                                op_dr[op_slot_w] <= d_i[3:0];
                            end else if (addr_latch[7:5] == 3'b100 && op_dec[5]) begin
                                // 0x80..0x95
                                op_sl[op_slot_w] <= d_i[7:4];
                                op_rr[op_slot_w] <= d_i[3:0];
                            end else if (addr_latch[7:5] == 3'b111 && op_dec[5]) begin
                                // 0xE0..0xF5
                                op_ws[op_slot_w] <= d_i[1:0];
                            end else if (addr_latch[7:4] == 4'hA && ch_w < 4'd9) begin
                                ch_fnum[ch_w][7:0] <= d_i;
                            end else if (addr_latch[7:4] == 4'hB && ch_w < 4'd9) begin
                                ch_kon[ch_w]       <= d_i[5];
                                ch_block[ch_w]     <= d_i[4:2];
                                ch_fnum[ch_w][9:8] <= d_i[1:0];
                            end else if (addr_latch[7:4] == 4'hC && ch_w < 4'd9) begin
                                ch_fb[ch_w]  <= d_i[3:1];
                                ch_cnt[ch_w] <= d_i[0];
                            end
                        end
                    endcase
                end
            end
        end
    end

    // Companion YM3014B DAC encoder
    ym3812_dac_enc u_dac (
        .clk            (clk),
        .rst_n          (rst_n),
        .osc_ce_i       (osc_ce_i),
        .ic_n_i         (ic_n_i),
        .sample_valid_i (sample_valid_o),
        .sample_i       (sample_o),
        .dac_mant_o     (dac_mant_o),
        .dac_exp_o      (dac_exp_o),
        .dac_mo_o       (dac_mo_o),
        .dac_sh_o       (dac_sh_o),
        .dac_sy_o       (dac_sy_o)
    );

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
    end

    always_comb begin
        assert(d_oe_o == (!cs_n_i && !rd_n_i));
        if (a0_i) begin
            assert(d_o == 8'h00);
        end else begin
            assert(d_o[4:0] == 5'b00000);
            assert(irq_n_o == !d_o[7]);
            if (f_past_valid) begin
                assert(d_o[7] == (d_o[6] || d_o[5]));
            end
        end
    end

    always_ff @(posedge clk) begin
        if (f_past_valid) begin
            assert(!(reg_mt1 && ft1));
            assert(!(reg_mt2 && ft2));

            if (!$past(rst_n) || !$past(ic_n_i)) begin
                assert(irq_n_o == 1'b1);
                assert(sample_o == 16'sd0);
                assert(sample_valid_o == 1'b0);
                assert(ft1 == 1'b0);
                assert(ft2 == 1'b0);
            end

            if ($past(rst_n) && $past(ic_n_i) &&
                !$past(cs_n_i) && !$past(wr_n_i) && $past(a0_i) &&
                $past(addr_latch) == 8'h04 && $past(d_i[7])) begin
                assert(ft1 == 1'b0);
                assert(ft2 == 1'b0);
                assert(irq_n_o == 1'b1);
            end

            cover(d_oe_o && !a0_i);
            cover(!cs_n_i && !wr_n_i && a0_i && addr_latch == 8'h04 && d_i[7]);
            cover(sub_cnt == 2'd1);
        end
    end
`endif
endmodule
