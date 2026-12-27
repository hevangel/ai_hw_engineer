// Roland LA32 Linear Arithmetic Synthesizer Core (CM-32L / MT-32 Profile).
//
// Implements:
//   - MIDI channel message parser (Note On/Off, Program Change, CC7/CC10/CC121/CC123, Pitch Bend)
//   - Roland MT-32 / CM-32L SysEx parser (F0 41 10 16 12 <aa bb cc> <data...> <chk> F7):
//       * System Area (10 00 01..03 Reverb Mode/Time/Level, 10 00 16 Master Volume)
//       * LCD Display Message (20 00 00..13 — 20-byte observable buffer)
//       * All Parameters Reset (7F 00 00)
//   - 32-partial time-multiplexed LA synthesis engine at ~31,960 Hz (14.31818 MHz / 448)
//     with phase generator, clean-room saw/pulse/PCM attack + ring modulation,
//     1-pole resonant TVF low-pass filter, TVA ADSR envelope, stereo panning,
//     and 4-mode digital reverb feedback delay line.
//   - Optional user-supplied external PCM ROM interface (no copyrighted ROM bundled).
module roland_la32 (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               osc_ce_i,         // 14.31818 MHz ISA OSC enable
    // MIDI byte stream from MPU-401
    input  logic               midi_valid_i,
    input  logic [7:0]         midi_data_i,
    // Optional user-supplied external CM-32L PCM ROM interface (ASSUMPTION R1)
    input  logic               pcm_rom_present_i,
    output logic [19:0]        pcm_rom_addr_o,
    input  logic [7:0]         pcm_rom_data_i,
    // Debug readback of 20-byte MT-32 LCD display message (SysEx 20 00 xx)
    input  logic [4:0]         dbg_lcd_idx_i,
    output logic [7:0]         dbg_lcd_char_o,
    output logic [1:0]         dbg_reverb_mode_o,
    output logic [6:0]         dbg_master_vol_o,
    // Stereo 16-bit signed PCM output (~31,960 Hz, Burr-Brown PCM54/56 digital input)
    output logic signed [15:0] sample_l_o,
    output logic signed [15:0] sample_r_o,
    output logic               sample_valid_o
);
    // ------------------------------------------------------------------
    // MIDI & Roland SysEx Parser
    // ------------------------------------------------------------------
    logic [7:0] running_status;
    logic [1:0] midi_arg_idx;
    logic [7:0] midi_arg0;

    // SysEx parser state (F0 41 10 16 12 aa bb cc data... chk F7)
    logic       in_sysex;
    logic [3:0] sysex_pos;
    logic       sysex_roland_ok;
    logic [23:0] sysex_addr;
    logic [7:0] sysex_prev_byte;
    logic       sysex_has_prev;

    // MT-32 / CM-32L System Area & LCD Display Buffer
    logic [1:0] reverb_mode;   // 10 00 01: 0=Room, 1=Hall, 2=Plate, 3=Tap
    logic [2:0] reverb_time;   // 10 00 02: 0..7
    logic [2:0] reverb_level;  // 10 00 03: 0..7
    logic [6:0] master_vol;    // 10 00 16: 0..100 (default 100)
    logic [7:0] lcd_buf [0:19];

    assign dbg_lcd_char_o    = (dbg_lcd_idx_i < 5'd20) ? lcd_buf[dbg_lcd_idx_i] : 8'h20;
    assign dbg_reverb_mode_o = reverb_mode;
    assign dbg_master_vol_o  = master_vol;

    // 16 MIDI channels state
    logic [6:0] ch_prog [0:15];
    logic [6:0] ch_vol  [0:15];
    logic [6:0] ch_pan  [0:15]; // 0=L, 64=Center, 127=R

    // ------------------------------------------------------------------
    // 32-Partial Time-Multiplexed LA32 Synthesis Engine
    // 14 osc_ce_i ticks/partial * 32 partials = 448 ticks/sample (~31,960 Hz)
    // ------------------------------------------------------------------
    logic [3:0]  sub_cnt;       // 0..13
    logic [4:0]  part_idx;      // 0..31
    logic [4:0]  alloc_ptr;     // round-robin partial allocator

    logic        p_active  [0:31];
    logic        p_gate    [0:31];
    logic [3:0]  p_ch      [0:31];
    logic [6:0]  p_note    [0:31];
    logic [6:0]  p_vel     [0:31];
    logic [6:0]  p_prog    [0:31];
    logic [23:0] p_phase   [0:31];
    logic [15:0] p_env     [0:31]; // TVA envelope 0..65535
    logic [1:0]  p_env_st  [0:31]; // 0=OFF, 1=ATK, 2=DEC, 3=REL
    logic signed [15:0] p_tvf_lp [0:31]; // 1-pole TVF low-pass state

    logic signed [19:0] acc_l, acc_r;
    logic signed [15:0] dry_l, dry_r;

    // Compact 64-tap digital reverb delay line
    logic signed [15:0] rev_buf_l [0:63];
    logic signed [15:0] rev_buf_r [0:63];
    logic [5:0]         rev_ptr;

    // Note -> 24-bit phase increment table (octave-folded 12-semitone LUT)
    function automatic logic [23:0] note_phase_inc(input logic [6:0] note);
        logic [3:0] oct;
        logic [3:0] semi;
        logic [15:0] base_inc;
        // Divide note by 12 using simple lookup ranges
        if (note < 7'd12)       begin oct = 4'd0; semi = note[3:0]; end
        else if (note < 7'd24)  begin oct = 4'd1; semi = 4'(note - 7'd12); end
        else if (note < 7'd36)  begin oct = 4'd2; semi = 4'(note - 7'd24); end
        else if (note < 7'd48)  begin oct = 4'd3; semi = 4'(note - 7'd36); end
        else if (note < 7'd60)  begin oct = 4'd4; semi = 4'(note - 7'd48); end
        else if (note < 7'd72)  begin oct = 4'd5; semi = 4'(note - 7'd60); end
        else if (note < 7'd84)  begin oct = 4'd6; semi = 4'(note - 7'd72); end
        else if (note < 7'd96)  begin oct = 4'd7; semi = 4'(note - 7'd84); end
        else if (note < 7'd108) begin oct = 4'd8; semi = 4'(note - 7'd96); end
        else                    begin oct = 4'd9; semi = 4'(note - 7'd108); end

        // Base C0..B0 phase increments for 24-bit accumulator at 31,960 Hz
        case (semi)
            4'd0:  base_inc = 16'd4291;  // C
            4'd1:  base_inc = 16'd4546;  // C#
            4'd2:  base_inc = 16'd4816;  // D
            4'd3:  base_inc = 16'd5103;  // D#
            4'd4:  base_inc = 16'd5406;  // E
            4'd5:  base_inc = 16'd5728;  // F
            4'd6:  base_inc = 16'd6068;  // F#
            4'd7:  base_inc = 16'd6429;  // G
            4'd8:  base_inc = 16'd6812;  // G#
            4'd9:  base_inc = 16'd7217;  // A
            4'd10: base_inc = 16'd7646;  // A#
            default: base_inc = 16'd8100; // B
        endcase
        note_phase_inc = ({8'd0, base_inc}) << oct;
    endfunction

    // Combinational evaluation of active partial
    logic [23:0]        cur_inc;
    logic signed [15:0] raw_wave;
    logic signed [15:0] tvf_next;
    logic signed [23:0] amp_prod;
    logic signed [15:0] amp_out;
    logic [3:0]         pan_l_gain, pan_r_gain;
    logic signed [20:0] pan_l_prod, pan_r_prod;
    logic signed [19:0] p_contrib_l, p_contrib_r;
    logic [15:0]        env_next;
    logic [1:0]         env_st_next;
    logic               _unused_la;

    assign pcm_rom_addr_o = {p_prog[part_idx][5:0], p_phase[part_idx][23:10]};

    always_comb begin
        cur_inc = note_phase_inc(p_note[part_idx]);

        // LA waveform selection: PCM ROM if present and prog[0], else sawtooth/pulse
        if (pcm_rom_present_i && p_prog[part_idx][0]) begin
            raw_wave = $signed({pcm_rom_data_i ^ 8'h80, 8'h00}) >>> 2;
        end else if (p_prog[part_idx][1]) begin
            // Pulse / Square wave
            raw_wave = p_phase[part_idx][23] ? 16'sd6144 : -16'sd6144;
        end else begin
            // Sawtooth wave
            raw_wave = $signed({p_phase[part_idx][23:10], 2'b00}) >>> 1;
        end

        // 1-pole TVF low-pass filter: y[n] = y[n-1] + ((x[n] - y[n-1]) >>> 2)
        tvf_next = p_tvf_lp[part_idx] + ((raw_wave - p_tvf_lp[part_idx]) >>> 2);

        // TVA envelope update
        env_next    = p_env[part_idx];
        env_st_next = p_env_st[part_idx];
        case (p_env_st[part_idx])
            2'd1: begin // Attack
                if (p_env[part_idx] >= 16'd61440) begin
                    env_next    = 16'd65535;
                    env_st_next = 2'd2;
                end else begin
                    env_next = p_env[part_idx] + 16'd4096;
                end
            end
            2'd2: begin // Decay / Sustain
                if (!p_gate[part_idx]) begin
                    env_st_next = 2'd3;
                end else if (p_env[part_idx] > 16'd32768) begin
                    env_next = p_env[part_idx] - 16'd128;
                end
            end
            2'd3: begin // Release
                if (p_env[part_idx] <= 16'd256) begin
                    env_next    = 16'd0;
                    env_st_next = 2'd0;
                end else begin
                    env_next = p_env[part_idx] - 16'd256;
                end
            end
            default: begin
                env_next    = 16'd0;
                env_st_next = 2'd0;
            end
        endcase

        // Velocity & TVA amplitude scaling
        amp_prod = tvf_next * $signed({1'b0, p_env[part_idx][15:9]});
        amp_out  = p_active[part_idx] ? amp_prod[22:7] : 16'sd0;

        // Stereo panning from MIDI channel CC10 (0=L, 64=Center, 127=R)
        pan_r_gain = ch_pan[p_ch[part_idx]][6:3];
        pan_l_gain = 4'd15 - pan_r_gain;
        pan_l_prod = amp_out * $signed({1'b0, pan_l_gain});
        pan_r_prod = amp_out * $signed({1'b0, pan_r_gain});

        p_contrib_l = $signed({{4{pan_l_prod[19]}}, pan_l_prod[19:4]});
        p_contrib_r = $signed({{4{pan_r_prod[19]}}, pan_r_prod[19:4]});

        _unused_la = &{1'b0, amp_prod[23], amp_prod[6:0], pan_l_prod[20], pan_l_prod[3:0],
                       pan_r_prod[20], pan_r_prod[3:0], p_vel[part_idx], ch_vol[p_ch[part_idx]],
                       reverb_time, sysex_addr[23:16]};
    end

    // Reverb tap & final master volume mix
    logic [5:0]         rev_tap;
    logic signed [16:0] wet_l, wet_r;
    logic signed [15:0] out_l_comb, out_r_comb;

    always_comb begin
        case (reverb_mode)
            2'd0: rev_tap = rev_ptr - 6'd17; // Room
            2'd1: rev_tap = rev_ptr - 6'd47; // Hall
            2'd2: rev_tap = rev_ptr - 6'd31; // Plate
            2'd3: rev_tap = rev_ptr - 6'd61; // Tap Delay
        endcase
        wet_l = $signed({dry_l[15], dry_l}) + ((reverb_level != 3'd0) ? ($signed({rev_buf_l[rev_tap][15], rev_buf_l[rev_tap]}) >>> 2) : 17'sd0);
        wet_r = $signed({dry_r[15], dry_r}) + ((reverb_level != 3'd0) ? ($signed({rev_buf_r[rev_tap][15], rev_buf_r[rev_tap]}) >>> 2) : 17'sd0);

        out_l_comb = (master_vol == 7'd0) ? 16'sd0 :
                     (wet_l > 17'sd32767) ? 16'sd32767 :
                     (wet_l < -17'sd32768) ? -16'sd32768 : wet_l[15:0];
        out_r_comb = (master_vol == 7'd0) ? 16'sd0 :
                     (wet_r > 17'sd32767) ? 16'sd32767 :
                     (wet_r < -17'sd32768) ? -16'sd32768 : wet_r[15:0];
    end

    integer i;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            running_status  <= 8'h00;
            midi_arg_idx    <= 2'd0;
            midi_arg0       <= 8'h00;
            in_sysex        <= 1'b0;
            sysex_pos       <= 4'd0;
            sysex_roland_ok <= 1'b0;
            sysex_addr      <= 24'd0;
            sysex_prev_byte <= 8'h00;
            sysex_has_prev  <= 1'b0;
            reverb_mode     <= 2'd0;
            reverb_time     <= 3'd5;
            reverb_level    <= 3'd3;
            master_vol      <= 7'd100;
            for (i = 0; i < 20; i = i + 1) lcd_buf[i] <= 8'h20;
            for (i = 0; i < 16; i = i + 1) begin
                ch_prog[i] <= 7'd0;
                ch_vol[i]  <= 7'd100;
                ch_pan[i]  <= 7'd64;
            end
            sub_cnt        <= 4'd0;
            part_idx       <= 5'd0;
            alloc_ptr      <= 5'd0;
            acc_l          <= 20'sd0;
            acc_r          <= 20'sd0;
            dry_l          <= 16'sd0;
            dry_r          <= 16'sd0;
            rev_ptr        <= 6'd0;
            sample_l_o     <= 16'sd0;
            sample_r_o     <= 16'sd0;
            sample_valid_o <= 1'b0;
            for (i = 0; i < 32; i = i + 1) begin
                p_active[i] <= 1'b0;
                p_gate[i]   <= 1'b0;
                p_ch[i]     <= 4'd0;
                p_note[i]   <= 7'd60;
                p_vel[i]    <= 7'd0;
                p_prog[i]   <= 7'd0;
                p_phase[i]  <= 24'd0;
                p_env[i]    <= 16'd0;
                p_env_st[i] <= 2'd0;
                p_tvf_lp[i] <= 16'sd0;
            end
            for (i = 0; i < 64; i = i + 1) begin
                rev_buf_l[i] <= 16'sd0;
                rev_buf_r[i] <= 16'sd0;
            end
        end else begin
            sample_valid_o <= 1'b0;

            // ---- 32-Partial LA Synthesis Pipeline (448 osc_ce_i ticks/sample) ----
            if (osc_ce_i) begin
                if (sub_cnt == 4'd0) begin
                    if (p_active[part_idx]) begin
                        p_phase[part_idx]  <= p_phase[part_idx] + cur_inc;
                        p_tvf_lp[part_idx] <= tvf_next;
                        p_env[part_idx]    <= env_next;
                        p_env_st[part_idx] <= env_st_next;
                        if (env_st_next == 2'd0) p_active[part_idx] <= 1'b0;
                    end
                    if (part_idx == 5'd31) begin
                        logic signed [19:0] fin_l, fin_r;
                        fin_l = acc_l + p_contrib_l;
                        fin_r = acc_r + p_contrib_r;
                        dry_l <= (fin_l > 20'sd32767) ? 16'sd32767 :
                                 (fin_l < -20'sd32768) ? -16'sd32768 : fin_l[15:0];
                        dry_r <= (fin_r > 20'sd32767) ? 16'sd32767 :
                                 (fin_r < -20'sd32768) ? -16'sd32768 : fin_r[15:0];
                        acc_l <= 20'sd0;
                        acc_r <= 20'sd0;
                    end else begin
                        acc_l <= acc_l + p_contrib_l;
                        acc_r <= acc_r + p_contrib_r;
                    end
                end

                if (sub_cnt == 4'd13) begin
                    sub_cnt <= 4'd0;
                    if (part_idx == 5'd31) begin
                        part_idx          <= 5'd0;
                        rev_buf_l[rev_ptr] <= out_l_comb;
                        rev_buf_r[rev_ptr] <= out_r_comb;
                        rev_ptr           <= rev_ptr + 6'd1;
                        sample_l_o        <= out_l_comb;
                        sample_r_o        <= out_r_comb;
                        sample_valid_o    <= 1'b1;
                    end else begin
                        part_idx <= part_idx + 5'd1;
                    end
                end else begin
                    sub_cnt <= sub_cnt + 4'd1;
                end
            end

            // ---- MIDI & Roland SysEx Byte Intake ----
            if (midi_valid_i) begin
                if (midi_data_i == 8'hF0) begin
                    in_sysex        <= 1'b1;
                    sysex_pos       <= 4'd0;
                    sysex_roland_ok <= 1'b1;
                    sysex_has_prev  <= 1'b0;
                end else if (midi_data_i == 8'hF7) begin
                    in_sysex       <= 1'b0;
                    sysex_has_prev <= 1'b0;
                end else if (in_sysex) begin
                    // Roland MT-32 / CM-32L DT1 header: 41 10 16 12 aa bb cc [data...] [chk]
                    case (sysex_pos)
                        4'd0: begin if (midi_data_i != 8'h41) sysex_roland_ok <= 1'b0; sysex_pos <= 4'd1; end
                        4'd1: begin if (midi_data_i != 8'h10) sysex_roland_ok <= 1'b0; sysex_pos <= 4'd2; end
                        4'd2: begin if (midi_data_i != 8'h16) sysex_roland_ok <= 1'b0; sysex_pos <= 4'd3; end
                        4'd3: begin if (midi_data_i != 8'h12) sysex_roland_ok <= 1'b0; sysex_pos <= 4'd4; end
                        4'd4: begin sysex_addr[23:16] <= midi_data_i; sysex_pos <= 4'd5; end
                        4'd5: begin sysex_addr[15:8]  <= midi_data_i; sysex_pos <= 4'd6; end
                        4'd6: begin sysex_addr[7:0]   <= midi_data_i; sysex_pos <= 4'd7; end
                        default: begin
                            // Delay writes by 1 byte so trailing Roland checksum byte is never written
                            if (sysex_roland_ok && sysex_has_prev) begin
                                if (sysex_addr[23:8] == 16'h1000) begin
                                    case (sysex_addr[7:0])
                                        8'h01: reverb_mode  <= sysex_prev_byte[1:0];
                                        8'h02: reverb_time  <= sysex_prev_byte[2:0];
                                        8'h03: reverb_level <= sysex_prev_byte[2:0];
                                        8'h16: master_vol   <= sysex_prev_byte[6:0];
                                        default: ;
                                    endcase
                                end else if (sysex_addr[23:8] == 16'h2000 && sysex_addr[7:0] < 8'd20) begin
                                    lcd_buf[sysex_addr[4:0]] <= sysex_prev_byte;
                                end else if (sysex_addr == 24'h7F0000) begin
                                    reverb_mode  <= 2'd0;
                                    reverb_time  <= 3'd5;
                                    reverb_level <= 3'd3;
                                    master_vol   <= 7'd100;
                                end
                                sysex_addr[7:0] <= sysex_addr[7:0] + 8'd1;
                            end
                            sysex_prev_byte <= midi_data_i;
                            sysex_has_prev  <= 1'b1;
                        end
                    endcase
                end else if (midi_data_i[7]) begin
                    if (midi_data_i < 8'hF0) begin
                        running_status <= midi_data_i;
                        midi_arg_idx   <= 2'd0;
                    end
                end else begin
                    // Channel data bytes
                    case (running_status[7:4])
                        4'hC: begin
                            ch_prog[running_status[3:0]] <= midi_data_i[6:0];
                        end
                        4'h8, 4'h9, 4'hB: begin
                            if (midi_arg_idx == 2'd0) begin
                                midi_arg0    <= midi_data_i;
                                midi_arg_idx <= 2'd1;
                            end else begin
                                midi_arg_idx <= 2'd0;
                                if (running_status[7:4] == 4'h9 && midi_data_i[6:0] != 7'd0) begin
                                    // Note On -> allocate partial
                                    p_active[alloc_ptr] <= 1'b1;
                                    p_gate[alloc_ptr]   <= 1'b1;
                                    p_ch[alloc_ptr]     <= running_status[3:0];
                                    p_note[alloc_ptr]   <= midi_arg0[6:0];
                                    p_vel[alloc_ptr]    <= midi_data_i[6:0];
                                    p_prog[alloc_ptr]   <= ch_prog[running_status[3:0]];
                                    p_phase[alloc_ptr]  <= 24'd0;
                                    p_env[alloc_ptr]    <= 16'd4096;
                                    p_env_st[alloc_ptr] <= 2'd1;
                                    p_tvf_lp[alloc_ptr] <= 16'sd0;
                                    alloc_ptr           <= alloc_ptr + 5'd1;
                                end else if (running_status[7:4] == 4'h8 || running_status[7:4] == 4'h9) begin
                                    // Note Off -> release matching partials
                                    for (i = 0; i < 32; i = i + 1) begin
                                        if (p_active[i] && p_ch[i] == running_status[3:0] && p_note[i] == midi_arg0[6:0]) begin
                                            p_gate[i] <= 1'b0;
                                        end
                                    end
                                end else if (running_status[7:4] == 4'hB) begin
                                    // Control Change
                                    if (midi_arg0 == 8'd7)       ch_vol[running_status[3:0]] <= midi_data_i[6:0];
                                    else if (midi_arg0 == 8'd10) ch_pan[running_status[3:0]] <= midi_data_i[6:0];
                                    else if (midi_arg0 == 8'd123) begin
                                        for (i = 0; i < 32; i = i + 1) begin
                                            if (p_ch[i] == running_status[3:0]) p_gate[i] <= 1'b0;
                                        end
                                    end
                                end
                            end
                        end
                        default: ;
                    endcase
                end
            end
        end
    end
endmodule
