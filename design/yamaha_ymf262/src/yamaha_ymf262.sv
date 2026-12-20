// Yamaha YMF262 (OPL3) FM Operator Type-L III stereo synthesizer (1991).
//
// 18 FM channels (36 time-multiplexed operators), 6 configurable 4-operator
// FM channel pairs (all 4 algorithms), 8 waveforms, stereo routing (CHA/CHB),
// dual timers (1152/4608 PhiM at 14.31818 MHz), rhythm percussion, full OPL2
// backward compatibility (NEW=0), 16-bit stereo PCM output at PhiM/288
// (~49,716 Hz), and YAC512-compatible stereo floating-point DAC outputs.
//
// Reuses ym3812_tables_pkg and ym3812_dac_enc from design/yamaha_ym3812/src/.
module yamaha_ymf262 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               osc_ce_i,
    input  logic               ic_n_i,
    input  logic               cs_n_i,
    input  logic               rd_n_i,
    input  logic               wr_n_i,
    input  logic [1:0]         a_i,
    input  logic [7:0]         d_i,
    output logic [7:0]         d_o,
    output logic               d_oe_o,
    output logic               irq_n_o,
    output logic signed [15:0] sample_l_o,
    output logic signed [15:0] sample_r_o,
    output logic               sample_valid_o,
    output logic [9:0]         dac_mant_l_o,
    output logic [2:0]         dac_exp_l_o,
    output logic [9:0]         dac_mant_r_o,
    output logic [2:0]         dac_exp_r_o
);
    // ------------------------------------------------------------------
    // Address latch & global registers
    // ------------------------------------------------------------------
    logic       addr_bank;     // 0 = Bank 0 (0x000..0x0FF), 1 = Bank 1 (0x100..0x1FF)
    logic [7:0] addr_latch;
    logic       reg_wse;       // 0x001[5]
    logic [7:0] reg_t1_reload; // 0x002
    logic [7:0] reg_t2_reload; // 0x003
    logic       reg_mt1;       // 0x004[6]
    logic       reg_mt2;       // 0x004[5]
    logic       reg_st2;       // 0x004[1]
    logic       reg_st1;       // 0x004[0]
    logic       reg_csm;       // 0x008[7]
    logic       reg_note_sel;  // 0x008[6]
    logic       reg_dam;       // 0x0BD[7]
    logic       reg_dvb;       // 0x0BD[6]
    logic       reg_ryt;       // 0x0BD[5]
    logic [4:0] reg_rhythm;    // 0x0BD[4:0]
    logic [5:0] reg_conn_sel;  // 0x104[5:0] 4-op pair enables
    logic       reg_new;       // 0x105[0] OPL3 mode enable

    // 36 operators (Bank 0 = 0..17, Bank 1 = 18..35)
    logic       op_am  [0:35];
    logic       op_vib [0:35];
    logic       op_egt [0:35];
    logic       op_ksr [0:35];
    logic [3:0] op_mult[0:35];
    logic [1:0] op_ksl [0:35];
    logic [5:0] op_tl  [0:35];
    logic [3:0] op_ar  [0:35];
    logic [3:0] op_dr  [0:35];
    logic [3:0] op_sl  [0:35];
    logic [3:0] op_rr  [0:35];
    logic [2:0] op_ws  [0:35];

    // 18 channels (Bank 0 = 0..8, Bank 1 = 9..17)
    logic [9:0] ch_fnum [0:17];
    logic [2:0] ch_block[0:17];
    logic       ch_kon  [0:17];
    logic [2:0] ch_fb   [0:17];
    logic       ch_cnt  [0:17];
    logic [1:0] ch_pan  [0:17]; // [1]=CHB (Right), [0]=CHA (Left)

    // ------------------------------------------------------------------
    // Timers (14.31818 MHz: T1 = 1152 PhiM = 80 us, T2 = 4608 PhiM = 320 us)
    // ------------------------------------------------------------------
    logic [10:0] t1_prescale;
    logic [12:0] t2_prescale;
    logic [7:0]  t1_cnt;
    logic [7:0]  t2_cnt;
    logic        ft1;
    logic        ft2;
    logic        csm_pend;
    logic        csm_active;

    logic irq_flag;
    assign irq_flag = (ft1 && !reg_mt1) || (ft2 && !reg_mt2);
    assign irq_n_o  = !irq_flag;

    assign d_oe_o = !cs_n_i && !rd_n_i;
    assign d_o    = (a_i == 2'b00) ? {irq_flag, ft1, ft2, 5'b00000} : 8'h00;

    // ------------------------------------------------------------------
    // Operator offset -> local bank slot (0..17)
    // ------------------------------------------------------------------
    function automatic logic [5:0] decode_op_slot(input logic [4:0] off);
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
    // 36-slot time-multiplexed synthesis engine (8 PhiM/slot = 288 PhiM/sample)
    // ------------------------------------------------------------------
    localparam logic [1:0] EG_REL = 2'd0;
    localparam logic [1:0] EG_ATK = 2'd1;
    localparam logic [1:0] EG_DEC = 2'd2;
    localparam logic [1:0] EG_SUS = 2'd3;

    logic [2:0]  sub_cnt;       // 0..7
    logic [5:0]  slot_idx;      // 0..35
    logic [19:0] eg_timer;
    logic [5:0]  am_sub;
    logic [7:0]  am_cnt;
    logic [9:0]  vib_sub;
    logic [2:0]  vib_cnt;
    logic [22:0] lfsr;

    logic [18:0]        pg_phase [0:35];
    logic [1:0]         eg_state [0:35];
    logic [8:0]         eg_level [0:35];
    logic               key_prev [0:35];
    logic signed [13:0] op_prev1 [0:17]; // Op0 t-1 per channel
    logic signed [13:0] op_prev2 [0:17]; // Op0 t-2 per channel
    logic signed [13:0] op1_last [0:17]; // Op1 output for 4-op chaining
    logic signed [18:0] acc_l, acc_r;
    logic signed [15:0] latched_l, latched_r;

    // 4-op pair resolution for active slot
    logic [4:0] cur_ch;
    logic       cur_op;
    logic       is_4op_a;
    logic       is_4op_b;
    logic [4:0] pair_a_ch;
    logic [4:0] pair_b_ch;
    logic [4:0] freq_ch;
    logic       cnt_a, cnt_b;

    always_comb begin
        cur_ch    = slot_idx[5:1];
        cur_op    = slot_idx[0];
        is_4op_a  = 1'b0;
        is_4op_b  = 1'b0;
        pair_a_ch = cur_ch;
        pair_b_ch = cur_ch;

        if (reg_new) begin
            case (cur_ch)
                5'd0:  if (reg_conn_sel[0]) begin is_4op_a = 1'b1; pair_a_ch = 5'd0;  pair_b_ch = 5'd3;  end
                5'd1:  if (reg_conn_sel[1]) begin is_4op_a = 1'b1; pair_a_ch = 5'd1;  pair_b_ch = 5'd4;  end
                5'd2:  if (reg_conn_sel[2]) begin is_4op_a = 1'b1; pair_a_ch = 5'd2;  pair_b_ch = 5'd5;  end
                5'd3:  if (reg_conn_sel[0]) begin is_4op_b = 1'b1; pair_a_ch = 5'd0;  pair_b_ch = 5'd3;  end
                5'd4:  if (reg_conn_sel[1]) begin is_4op_b = 1'b1; pair_a_ch = 5'd1;  pair_b_ch = 5'd4;  end
                5'd5:  if (reg_conn_sel[2]) begin is_4op_b = 1'b1; pair_a_ch = 5'd2;  pair_b_ch = 5'd5;  end
                5'd9:  if (reg_conn_sel[3]) begin is_4op_a = 1'b1; pair_a_ch = 5'd9;  pair_b_ch = 5'd12; end
                5'd10: if (reg_conn_sel[4]) begin is_4op_a = 1'b1; pair_a_ch = 5'd10; pair_b_ch = 5'd13; end
                5'd11: if (reg_conn_sel[5]) begin is_4op_a = 1'b1; pair_a_ch = 5'd11; pair_b_ch = 5'd14; end
                5'd12: if (reg_conn_sel[3]) begin is_4op_b = 1'b1; pair_a_ch = 5'd9;  pair_b_ch = 5'd12; end
                5'd13: if (reg_conn_sel[4]) begin is_4op_b = 1'b1; pair_a_ch = 5'd10; pair_b_ch = 5'd13; end
                5'd14: if (reg_conn_sel[5]) begin is_4op_b = 1'b1; pair_a_ch = 5'd11; pair_b_ch = 5'd14; end
                default: ;
            endcase
        end
        freq_ch = is_4op_b ? pair_a_ch : cur_ch;
        cnt_a   = ch_cnt[pair_a_ch];
        cnt_b   = ch_cnt[pair_b_ch];
    end

    // Key-on resolution
    logic cur_key, key_rise, key_fall;
    always_comb begin
        if (reg_ryt && cur_ch >= 5'd6 && cur_ch <= 5'd8) begin
            case (slot_idx)
                6'd12, 6'd13: cur_key = ch_kon[6] || reg_rhythm[4];
                6'd14:        cur_key = ch_kon[7] || reg_rhythm[0];
                6'd15:        cur_key = ch_kon[7] || reg_rhythm[3];
                6'd16:        cur_key = ch_kon[8] || reg_rhythm[2];
                6'd17:        cur_key = ch_kon[8] || reg_rhythm[1];
                default:      cur_key = 1'b0;
            endcase
        end else begin
            cur_key = ch_kon[freq_ch] || csm_active;
        end
        key_rise = cur_key && !key_prev[slot_idx];
        key_fall = !cur_key && key_prev[slot_idx];
    end

    // Vibrato & Phase increment
    logic [9:0]  fnum_cur;
    logic [2:0]  block_cur;
    logic signed [10:0] fnum_vib_s;
    logic [10:0] fnum_vib;
    logic [2:0]  vib_delta;
    logic [18:0] pg_base, pg_inc;
    logic [23:0] pg_prod;
    logic        _unused_pg;

    always_comb begin
        fnum_cur   = ch_fnum[freq_ch];
        block_cur  = ch_block[freq_ch];
        fnum_vib_s = 11'sd0;
        case (vib_cnt[1:0])
            2'd0: vib_delta = 3'd0;
            2'd1: vib_delta = fnum_cur[9:7] >> 1;
            2'd2: vib_delta = fnum_cur[9:7];
            2'd3: vib_delta = fnum_cur[9:7] >> 1;
        endcase
        if (!reg_dvb) vib_delta = vib_delta >> 1;
        if (op_vib[slot_idx]) begin
            fnum_vib_s = vib_cnt[2]
                ? ($signed({1'b0, fnum_cur}) - $signed({8'd0, vib_delta}))
                : ($signed({1'b0, fnum_cur}) + $signed({8'd0, vib_delta}));
            fnum_vib = fnum_vib_s[10] ? 11'd0 : fnum_vib_s[10:0];
        end else begin
            fnum_vib = {1'b0, fnum_cur};
        end
        pg_base    = ({8'd0, fnum_vib} << block_cur) >> 1;
        pg_prod    = pg_base * {14'd0, ym3812_tables_pkg::mult_half_rom(op_mult[slot_idx])};
        pg_inc     = pg_prod[19:1];
        _unused_pg = &{1'b0, pg_prod[23:20], pg_prod[0]};
    end

    // Envelope generator
    logic [1:0]  eg_state_next;
    logic [8:0]  eg_level_next;
    logic [3:0]  eg_rate_sel, kcode, rof, rate_hi, eg_shift, eg_inc_val;
    logic [6:0]  eff_rate_sum;
    logic [5:0]  eff_rate;
    logic [1:0]  rate_lo;
    logic [19:0] eg_mask;
    logic        eg_tick;
    logic [2:0]  eg_step_idx;
    logic [4:0]  sl_thresh;
    logic signed [13:0] atk_delta;
    logic [9:0]  eg_dec_sum;

    always_comb begin
        eg_state_next = eg_state[slot_idx];
        eg_level_next = eg_level[slot_idx];
        kcode         = {block_cur, reg_note_sel ? fnum_cur[8] : fnum_cur[9]};
        rof           = op_ksr[slot_idx] ? kcode : {2'b00, kcode[3:2]};
        sl_thresh     = (op_sl[slot_idx] == 4'd15) ? 5'd31 : {1'b0, op_sl[slot_idx]};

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
        atk_delta    = ($signed({1'b1, ~eg_level[slot_idx]}) * $signed({1'b0, eg_inc_val})) >>> 3;
        eg_dec_sum   = {1'b0, eg_level[slot_idx]} + {6'd0, eg_inc_val};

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
                        if (eff_rate >= 6'd60 || $signed({5'd0, eg_level[slot_idx]}) + atk_delta <= 14'sd0) begin
                            eg_level_next = 9'd0;
                            eg_state_next = EG_DEC;
                        end else begin
                            eg_level_next = 9'($signed({5'd0, eg_level[slot_idx]}) + atk_delta);
                        end
                    end
                end
                EG_DEC: begin
                    if (eg_level[slot_idx][8:4] >= sl_thresh) begin
                        eg_state_next = EG_SUS;
                    end else if (eg_tick) begin
                        eg_level_next = (eg_dec_sum >= 10'd511) ? 9'd511 : eg_dec_sum[8:0];
                        if (eg_level_next[8:4] >= sl_thresh) eg_state_next = EG_SUS;
                    end
                end
                EG_SUS: begin
                    if (!op_egt[slot_idx] && eg_tick) begin
                        eg_level_next = (eg_dec_sum >= 10'd511) ? 9'd511 : eg_dec_sum[8:0];
                    end
                end
                default: begin
                    if (eg_tick) begin
                        eg_level_next = (eg_dec_sum >= 10'd511) ? 9'd511 : eg_dec_sum[8:0];
                    end
                end
            endcase
        end
    end

    // Attenuation + 8-Waveform Operator ALU + 4-op modulation routing
    logic signed [8:0]  ksl_diff;
    logic [6:0]         ksl_clamped;
    logic [8:0]         ksl_atten;
    logic [4:0]         am_tri, am_atten;
    logic [12:0]        total_atten;
    logic signed [14:0] fb_sum, fb_shifted;
    logic [9:0]         mod_in, base_phase, eff_phase, hh_p, tc_p;
    logic               rm_bit;
    logic [2:0]         ws_eff;
    logic               wave_neg, wave_mute;
    logic [11:0]        wave_log;
    logic [13:0]        log_sum;
    logic [12:0]        exp_shifted;
    logic signed [13:0] op_out;
    logic               _unused_alu;

    always_comb begin
        ksl_diff    = $signed({2'b00, ym3812_tables_pkg::ksl_rom(fnum_cur[9:6])}) - $signed({3'b000, (3'd7 - block_cur), 3'b000});
        ksl_clamped = ksl_diff[8] ? 7'd0 : (ksl_diff[7] ? 7'd127 : ksl_diff[6:0]);
        case (op_ksl[slot_idx])
            2'b00: ksl_atten = 9'd0;
            2'b01: ksl_atten = {1'b0, ksl_clamped, 1'b0};
            2'b10: ksl_atten = {2'b00, ksl_clamped};
            2'b11: ksl_atten = {ksl_clamped, 2'b00};
        endcase
        am_tri      = (am_cnt < 8'd105) ? 5'(am_cnt >> 2) : 5'((8'd209 - am_cnt) >> 2);
        am_atten    = op_am[slot_idx] ? (reg_dam ? am_tri : {2'b00, am_tri[4:2]}) : 5'd0;
        total_atten = {1'b0, eg_level[slot_idx], 3'b000}
                    + {2'b00, op_tl[slot_idx], 5'b00000}
                    + {1'b0, ksl_atten, 3'b000}
                    + {5'd0, am_atten, 3'b000};

        fb_sum     = $signed({op_prev1[cur_ch][13], op_prev1[cur_ch]})
                   + $signed({op_prev2[cur_ch][13], op_prev2[cur_ch]});
        fb_shifted = fb_sum >>> (4'd9 - {1'b0, ch_fb[cur_ch]});

        // Modulation input (2-op or 4-op algorithm)
        if (is_4op_a) begin
            if (!cur_op) begin
                mod_in = (ch_fb[cur_ch] == 3'd0) ? 10'd0 : fb_shifted[9:0];
            end else begin
                // Alg 00 (cnt_a=0,cnt_b=0) & Alg 10 (cnt_a=1,cnt_b=0): op0_A -> op1_A
                mod_in = !cnt_b ? op_prev1[cur_ch][10:1] : 10'd0;
            end
        end else if (is_4op_b) begin
            if (!cur_op) begin
                // Alg 00, 01, 11: op1_A -> op0_B; Alg 10: unmodulated
                mod_in = ({cnt_a, cnt_b} != 2'b10) ? op1_last[pair_a_ch][10:1] : 10'd0;
            end else begin
                // Alg 00, 01, 10: op0_B -> op1_B; Alg 11: unmodulated
                mod_in = ({cnt_a, cnt_b} != 2'b11) ? op_prev1[cur_ch][10:1] : 10'd0;
            end
        end else begin
            if (!cur_op) begin
                mod_in = (ch_fb[cur_ch] == 3'd0) ? 10'd0 : fb_shifted[9:0];
            end else if (!ch_cnt[cur_ch] && !(reg_ryt && (cur_ch == 5'd7 || cur_ch == 5'd8))) begin
                mod_in = op_prev1[cur_ch][10:1];
            end else begin
                mod_in = 10'd0;
            end
        end

        hh_p       = pg_phase[14][18:9];
        tc_p       = pg_phase[17][18:9];
        rm_bit     = ((hh_p[2] ^ hh_p[7]) | (hh_p[3] | tc_p[5]) | (tc_p[3] ^ tc_p[5]));
        base_phase = pg_phase[slot_idx][18:9];

        if (reg_ryt && slot_idx == 6'd14) begin
            eff_phase = rm_bit ? (lfsr[0] ? 10'h2D0 : 10'h234) : (lfsr[0] ? 10'h0D0 : 10'h034);
        end else if (reg_ryt && slot_idx == 6'd15) begin
            eff_phase = {hh_p[8], (hh_p[8] ^ lfsr[0]), 8'h00};
        end else if (reg_ryt && slot_idx == 6'd17) begin
            eff_phase = rm_bit ? 10'h300 : 10'h100;
        end else begin
            eff_phase = base_phase + mod_in;
        end

        ws_eff = reg_new ? op_ws[slot_idx] : (reg_wse ? {1'b0, op_ws[slot_idx][1:0]} : 3'd0);
        case (ws_eff)
            3'd0: begin
                wave_neg  = eff_phase[9];
                wave_mute = 1'b0;
                wave_log  = ym3812_tables_pkg::logsin_rom(eff_phase[8] ? ~eff_phase[7:0] : eff_phase[7:0]);
            end
            3'd1: begin
                wave_neg  = 1'b0;
                wave_mute = eff_phase[9];
                wave_log  = ym3812_tables_pkg::logsin_rom(eff_phase[8] ? ~eff_phase[7:0] : eff_phase[7:0]);
            end
            3'd2: begin
                wave_neg  = 1'b0;
                wave_mute = 1'b0;
                wave_log  = ym3812_tables_pkg::logsin_rom(eff_phase[8] ? ~eff_phase[7:0] : eff_phase[7:0]);
            end
            3'd3: begin
                wave_neg  = 1'b0;
                wave_mute = eff_phase[8];
                wave_log  = ym3812_tables_pkg::logsin_rom(eff_phase[7:0]);
            end
            3'd4: begin
                wave_neg  = eff_phase[8];
                wave_mute = eff_phase[9];
                wave_log  = ym3812_tables_pkg::logsin_rom(eff_phase[7] ? {~eff_phase[6:0], 1'b0} : {eff_phase[6:0], 1'b0});
            end
            3'd5: begin
                wave_neg  = 1'b0;
                wave_mute = eff_phase[9];
                wave_log  = ym3812_tables_pkg::logsin_rom(eff_phase[7] ? {~eff_phase[6:0], 1'b0} : {eff_phase[6:0], 1'b0});
            end
            3'd6: begin
                wave_neg  = eff_phase[9];
                wave_mute = 1'b0;
                wave_log  = 12'd0;
            end
            default: begin // 3'd7: derived exponential sawtooth (ASSUMPTION P3)
                wave_neg  = eff_phase[9];
                wave_mute = 1'b0;
                wave_log  = eff_phase[9] ? {~eff_phase[8:0], 3'b000} : {eff_phase[8:0], 3'b000};
            end
        endcase

        log_sum = {1'b0, total_atten} + {2'b00, wave_log};
        if (wave_mute || (log_sum[13:8] >= 6'd13)) begin
            exp_shifted = 13'd0;
        end else begin
            exp_shifted = ({2'b01, ym3812_tables_pkg::exp_rom(log_sum[7:0]), 1'b0}) >> log_sum[11:8];
        end
        op_out      = wave_neg ? -$signed({1'b0, exp_shifted}) : $signed({1'b0, exp_shifted});
        _unused_alu = &{1'b0, fb_shifted[14:10], hh_p, tc_p};
    end

    // Stereo output contribution & clamping
    logic               slot_audible;
    logic [1:0]         pan_sel;
    logic               route_l, route_r;
    logic signed [18:0] slot_val, next_acc_l, next_acc_r;
    logic signed [15:0] clamped_l, clamped_r;

    always_comb begin
        slot_audible = 1'b0;
        pan_sel      = 2'b11;
        if (!reg_new && cur_ch >= 5'd9) begin
            slot_audible = 1'b0; // Bank 1 muted in OPL2 compatibility mode
        end else if (is_4op_a) begin
            case ({cnt_a, cnt_b})
                2'b00: slot_audible = 1'b0;
                2'b01: slot_audible = !cur_op; // op0_A outputs
                2'b10: slot_audible = cur_op;  // op1_A outputs
                2'b11: slot_audible = !cur_op; // op0_A outputs
            endcase
        end else if (is_4op_b) begin
            case ({cnt_a, cnt_b})
                2'b00, 2'b01, 2'b10: slot_audible = cur_op; // op1_B outputs
                2'b11: slot_audible = 1'b1;                 // op0_B and op1_B output
            endcase
        end else if (reg_ryt && cur_ch >= 5'd6 && cur_ch <= 5'd8) begin
            slot_audible = (slot_idx == 6'd12) ? ch_cnt[6] : 1'b1;
        end else begin
            slot_audible = cur_op ? 1'b1 : ch_cnt[cur_ch];
        end

        if (!reg_new) begin
            route_l = 1'b1;
            route_r = 1'b1;
        end else begin
            pan_sel = is_4op_a ? ch_pan[pair_b_ch] : ch_pan[cur_ch];
            route_l = pan_sel[0];
            route_r = pan_sel[1];
        end

        if (!slot_audible) begin
            slot_val = 19'sd0;
        end else if (reg_ryt && cur_ch >= 5'd6 && cur_ch <= 5'd8) begin
            slot_val = $signed({{5{op_out[13]}}, op_out}) <<< 1;
        end else begin
            slot_val = $signed({{5{op_out[13]}}, op_out});
        end

        next_acc_l = acc_l + (route_l ? slot_val : 19'sd0);
        next_acc_r = acc_r + (route_r ? slot_val : 19'sd0);

        clamped_l = (next_acc_l > 19'sd32767) ? 16'sd32767 :
                    (next_acc_l < -19'sd32768) ? -16'sd32768 : next_acc_l[15:0];
        clamped_r = (next_acc_r > 19'sd32767) ? 16'sd32767 :
                    (next_acc_r < -19'sd32768) ? -16'sd32768 : next_acc_r[15:0];
    end

    // Write address decoding helpers
    logic [5:0] op_dec;
    logic [5:0] op_slot_w;
    logic [4:0] ch_w;
    logic       lfsr_fb;

    assign op_dec    = decode_op_slot(addr_latch[4:0]);
    assign op_slot_w = (addr_bank && reg_new) ? ({1'b0, op_dec[4:0]} + 6'd18) : {1'b0, op_dec[4:0]};
    assign ch_w      = (addr_bank && reg_new) ? ({1'b0, addr_latch[3:0]} + 5'd9) : {1'b0, addr_latch[3:0]};
    assign lfsr_fb   = lfsr[0] ^ lfsr[14] ^ lfsr[15] ^ lfsr[22];

    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n || !ic_n_i) begin
            addr_bank      <= 1'b0;
            addr_latch     <= 8'h00;
            reg_wse        <= 1'b0;
            reg_t1_reload  <= 8'h00;
            reg_t2_reload  <= 8'h00;
            reg_mt1        <= 1'b0;
            reg_mt2        <= 1'b0;
            reg_st2        <= 1'b0;
            reg_st1        <= 1'b0;
            reg_csm        <= 1'b0;
            reg_note_sel   <= 1'b0;
            reg_dam        <= 1'b0;
            reg_dvb        <= 1'b0;
            reg_ryt        <= 1'b0;
            reg_rhythm     <= 5'd0;
            reg_conn_sel   <= 6'd0;
            reg_new        <= 1'b0;
            t1_prescale    <= 11'd0;
            t2_prescale    <= 13'd0;
            t1_cnt         <= 8'd0;
            t2_cnt         <= 8'd0;
            ft1            <= 1'b0;
            ft2            <= 1'b0;
            csm_pend       <= 1'b0;
            csm_active     <= 1'b0;
            sub_cnt        <= 3'd0;
            slot_idx       <= 6'd0;
            eg_timer       <= 20'd0;
            am_sub         <= 6'd0;
            am_cnt         <= 8'd0;
            vib_sub        <= 10'd0;
            vib_cnt        <= 3'd0;
            lfsr           <= 23'h000001;
            acc_l          <= 19'sd0;
            acc_r          <= 19'sd0;
            latched_l      <= 16'sd0;
            latched_r      <= 16'sd0;
            sample_l_o     <= 16'sd0;
            sample_r_o     <= 16'sd0;
            sample_valid_o <= 1'b0;

            for (i = 0; i < 36; i = i + 1) begin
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
                op_ws[i]    <= 3'd0;
                pg_phase[i] <= 19'd0;
                eg_state[i] <= EG_REL;
                eg_level[i] <= 9'd511;
                key_prev[i] <= 1'b0;
            end
            for (i = 0; i < 18; i = i + 1) begin
                ch_fnum[i]  <= 10'd0;
                ch_block[i] <= 3'd0;
                ch_kon[i]   <= 1'b0;
                ch_fb[i]    <= 3'd0;
                ch_cnt[i]   <= 1'b0;
                ch_pan[i]   <= 2'b11;
                op_prev1[i] <= 14'sd0;
                op_prev2[i] <= 14'sd0;
                op1_last[i] <= 14'sd0;
            end
        end else begin
            sample_valid_o <= 1'b0;

            if (osc_ce_i) begin
                // Timer 1 (1152 PhiM = 80 us)
                if (reg_st1) begin
                    if (t1_prescale == 11'd1151) begin
                        t1_prescale <= 11'd0;
                        if (t1_cnt == 8'hFF) begin
                            t1_cnt <= reg_t1_reload;
                            if (!reg_mt1) ft1 <= 1'b1;
                            if (reg_csm)  csm_pend <= 1'b1;
                        end else begin
                            t1_cnt <= t1_cnt + 8'd1;
                        end
                    end else begin
                        t1_prescale <= t1_prescale + 11'd1;
                    end
                end

                // Timer 2 (4608 PhiM = 320 us)
                if (reg_st2) begin
                    if (t2_prescale == 13'd4607) begin
                        t2_prescale <= 13'd0;
                        if (t2_cnt == 8'hFF) begin
                            t2_cnt <= reg_t2_reload;
                            if (!reg_mt2) ft2 <= 1'b1;
                        end else begin
                            t2_cnt <= t2_cnt + 8'd1;
                        end
                    end else begin
                        t2_prescale <= t2_prescale + 13'd1;
                    end
                end

                // LFSR advances every 4 PhiM cycles (matching YM3812 3.579545 MHz rate)
                if (sub_cnt[1:0] == 2'd0) begin
                    lfsr <= {lfsr_fb, lfsr[22:1]};
                end

                if (sub_cnt == 3'd0) begin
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
                    end else begin
                        op1_last[cur_ch] <= op_out;
                    end
                    if (slot_idx == 6'd35) begin
                        latched_l <= clamped_l;
                        latched_r <= clamped_r;
                        acc_l     <= 19'sd0;
                        acc_r     <= 19'sd0;
                    end else begin
                        acc_l <= next_acc_l;
                        acc_r <= next_acc_r;
                    end
                end

                if (sub_cnt == 3'd7) begin
                    sub_cnt <= 3'd0;
                    if (slot_idx == 6'd35) begin
                        slot_idx       <= 6'd0;
                        sample_l_o     <= latched_l;
                        sample_r_o     <= latched_r;
                        sample_valid_o <= 1'b1;
                        eg_timer       <= eg_timer + 20'd1;
                        csm_active     <= csm_pend;
                        csm_pend       <= 1'b0;
                        if (am_sub == 6'd63) begin
                            am_sub <= 6'd0;
                            am_cnt <= (am_cnt == 8'd209) ? 8'd0 : (am_cnt + 8'd1);
                        end else begin
                            am_sub <= am_sub + 6'd1;
                        end
                        if (vib_sub == 10'd1023) begin
                            vib_sub <= 10'd0;
                            vib_cnt <= vib_cnt + 3'd1;
                        end else begin
                            vib_sub <= vib_sub + 10'd1;
                        end
                    end else begin
                        slot_idx <= slot_idx + 6'd1;
                    end
                end else begin
                    sub_cnt <= sub_cnt + 3'd1;
                end
            end

            // CPU register writes
            if (!cs_n_i && !wr_n_i) begin
                if (!a_i[0]) begin
                    addr_bank  <= a_i[1];
                    addr_latch <= d_i;
                end else if (addr_bank) begin
                    // Bank 1 writes
                    if (addr_latch == 8'h05) begin
                        reg_new <= d_i[0];
                    end else if (reg_new) begin
                        if (addr_latch == 8'h04) begin
                            reg_conn_sel <= d_i[5:0];
                        end else if (addr_latch[7:5] == 3'b001 && op_dec[5]) begin
                            op_am[op_slot_w]   <= d_i[7];
                            op_vib[op_slot_w]  <= d_i[6];
                            op_egt[op_slot_w]  <= d_i[5];
                            op_ksr[op_slot_w]  <= d_i[4];
                            op_mult[op_slot_w] <= d_i[3:0];
                        end else if (addr_latch[7:5] == 3'b010 && op_dec[5]) begin
                            op_ksl[op_slot_w] <= d_i[7:6];
                            op_tl[op_slot_w]  <= d_i[5:0];
                        end else if (addr_latch[7:5] == 3'b011 && op_dec[5]) begin
                            op_ar[op_slot_w] <= d_i[7:4];
                            op_dr[op_slot_w] <= d_i[3:0];
                        end else if (addr_latch[7:5] == 3'b100 && op_dec[5]) begin
                            op_sl[op_slot_w] <= d_i[7:4];
                            op_rr[op_slot_w] <= d_i[3:0];
                        end else if (addr_latch[7:5] == 3'b111 && op_dec[5]) begin
                            op_ws[op_slot_w] <= d_i[2:0];
                        end else if (addr_latch[7:4] == 4'hA && addr_latch[3:0] < 4'd9) begin
                            ch_fnum[ch_w][7:0] <= d_i;
                        end else if (addr_latch[7:4] == 4'hB && addr_latch[3:0] < 4'd9) begin
                            ch_kon[ch_w]       <= d_i[5];
                            ch_block[ch_w]     <= d_i[4:2];
                            ch_fnum[ch_w][9:8] <= d_i[1:0];
                        end else if (addr_latch[7:4] == 4'hC && addr_latch[3:0] < 4'd9) begin
                            ch_pan[ch_w] <= d_i[5:4];
                            ch_fb[ch_w]  <= d_i[3:1];
                            ch_cnt[ch_w] <= d_i[0];
                        end
                    end
                end else begin
                    // Bank 0 writes
                    case (addr_latch)
                        8'h01: reg_wse       <= d_i[5];
                        8'h02: reg_t1_reload <= d_i;
                        8'h03: reg_t2_reload <= d_i;
                        8'h04: begin
                            if (d_i[7]) begin
                                ft1 <= 1'b0;
                                ft2 <= 1'b0;
                            end else begin
                                reg_mt1 <= d_i[6];
                                reg_mt2 <= d_i[5];
                                if (d_i[6]) ft1 <= 1'b0;
                                if (d_i[5]) ft2 <= 1'b0;
                                if (d_i[0] && !reg_st1) begin
                                    t1_cnt      <= reg_t1_reload;
                                    t1_prescale <= 11'd0;
                                end
                                if (d_i[1] && !reg_st2) begin
                                    t2_cnt      <= reg_t2_reload;
                                    t2_prescale <= 13'd0;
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
                                op_am[op_slot_w]   <= d_i[7];
                                op_vib[op_slot_w]  <= d_i[6];
                                op_egt[op_slot_w]  <= d_i[5];
                                op_ksr[op_slot_w]  <= d_i[4];
                                op_mult[op_slot_w] <= d_i[3:0];
                            end else if (addr_latch[7:5] == 3'b010 && op_dec[5]) begin
                                op_ksl[op_slot_w] <= d_i[7:6];
                                op_tl[op_slot_w]  <= d_i[5:0];
                            end else if (addr_latch[7:5] == 3'b011 && op_dec[5]) begin
                                op_ar[op_slot_w] <= d_i[7:4];
                                op_dr[op_slot_w] <= d_i[3:0];
                            end else if (addr_latch[7:5] == 3'b100 && op_dec[5]) begin
                                op_sl[op_slot_w] <= d_i[7:4];
                                op_rr[op_slot_w] <= d_i[3:0];
                            end else if (addr_latch[7:5] == 3'b111 && op_dec[5]) begin
                                op_ws[op_slot_w] <= d_i[2:0];
                            end else if (addr_latch[7:4] == 4'hA && addr_latch[3:0] < 4'd9) begin
                                ch_fnum[ch_w][7:0] <= d_i;
                            end else if (addr_latch[7:4] == 4'hB && addr_latch[3:0] < 4'd9) begin
                                ch_kon[ch_w]       <= d_i[5];
                                ch_block[ch_w]     <= d_i[4:2];
                                ch_fnum[ch_w][9:8] <= d_i[1:0];
                            end else if (addr_latch[7:4] == 4'hC && addr_latch[3:0] < 4'd9) begin
                                ch_pan[ch_w] <= d_i[5:4];
                                ch_fb[ch_w]  <= d_i[3:1];
                                ch_cnt[ch_w] <= d_i[0];
                            end
                        end
                    endcase
                end
            end
        end
    end

    // YAC512-compatible stereo floating-point DAC encoders
    logic _unused_dac_mo_l, _unused_dac_sh_l, _unused_dac_sy_l;
    logic _unused_dac_mo_r, _unused_dac_sh_r, _unused_dac_sy_r;
    logic _unused_dac_all;
    assign _unused_dac_all = &{1'b0, _unused_dac_mo_l, _unused_dac_sh_l, _unused_dac_sy_l,
                                     _unused_dac_mo_r, _unused_dac_sh_r, _unused_dac_sy_r};
    ym3812_dac_enc u_dac_l (
        .clk            (clk),
        .rst_n          (rst_n),
        .osc_ce_i       (osc_ce_i),
        .ic_n_i         (ic_n_i),
        .sample_valid_i (sample_valid_o),
        .sample_i       (sample_l_o),
        .dac_mant_o     (dac_mant_l_o),
        .dac_exp_o      (dac_exp_l_o),
        .dac_mo_o       (_unused_dac_mo_l),
        .dac_sh_o       (_unused_dac_sh_l),
        .dac_sy_o       (_unused_dac_sy_l)
    );

    ym3812_dac_enc u_dac_r (
        .clk            (clk),
        .rst_n          (rst_n),
        .osc_ce_i       (osc_ce_i),
        .ic_n_i         (ic_n_i),
        .sample_valid_i (sample_valid_o),
        .sample_i       (sample_r_o),
        .dac_mant_o     (dac_mant_r_o),
        .dac_exp_o      (dac_exp_r_o),
        .dac_mo_o       (_unused_dac_mo_r),
        .dac_sh_o       (_unused_dac_sh_r),
        .dac_sy_o       (_unused_dac_sy_r)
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
        assert(d_oe_o == (!cs_n_i && !rd_n_i));
        if (a_i != 2'b00) begin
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
                assert(reg_new == 1'b0);
                assert(sample_l_o == 16'sd0);
                assert(sample_r_o == 16'sd0);
                assert(sample_valid_o == 1'b0);
            end
            cover(reg_new);
            cover(d_oe_o && a_i == 2'b00);
            cover(sub_cnt == 3'd1);
        end
    end
`endif
endmodule
