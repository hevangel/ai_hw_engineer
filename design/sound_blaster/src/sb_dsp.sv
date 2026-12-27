// Creative Sound Blaster DSP (parameterized for SB 1.0 / 2.0 / Pro 2 / 16).
//
// Implements the documented Sound Blaster DSP register protocol (ports +06h
// Reset, +0Ah Read Data, +0Ch Write Cmd/Data & Status, +0Eh Read Status /
// 8-bit IRQ Ack, +0Fh 16-bit IRQ Ack), direct DAC (0x10), 8-bit single-cycle
// & auto-init DMA (0x14, 0x1C, 0x90, 0x91, 0xC0..0xCF), SB16 16-bit DMA
// (0xB0..0xBF), time constant (0x40), SB16 Hz sample rate (0x41), block size
// (0x48), speaker control (0xD1/0xD3/0xD8), halt/continue/exit-auto, DSP ID
// (0xE0), version (0xE1), test register (0xE4/0xE8), and IRQ triggers (0xF2/0xF3).
module sb_dsp #(
    parameter logic [7:0] DSP_VER_MAJ = 8'd4,
    parameter logic [7:0] DSP_VER_MIN = 8'd5
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               osc_ce_i,      // 14.31818 MHz OSC clock enable
    // Register bus (offsets 0x06, 0x0A, 0x0C, 0x0E, 0x0F)
    input  logic               cs_i,
    input  logic               rd_edge_i,
    input  logic               wr_edge_i,
    input  logic [3:0]         reg_off_i,
    input  logic [7:0]         d_i,
    output logic [7:0]         d_o,
    // 8-bit & 16-bit ISA DMA handshakes
    output logic               dreq8_o,
    input  logic               dack8_n_i,
    input  logic               dma_wr_edge_i,
    input  logic [7:0]         dma_d8_i,
    output logic               dreq16_o,
    input  logic               dack16_n_i,
    input  logic [15:0]        dma_d16_i,
    // Interrupt outputs
    output logic               irq8_o,
    output logic               irq16_o,
    // Stereo 16-bit signed PCM output
    output logic signed [15:0] pcm_l_o,
    output logic signed [15:0] pcm_r_o,
    output logic               speaker_on_o
);
    // Small 4-byte read FIFO (for 0xAA reset ack, 0xE1 2-byte version, etc.)
    logic [7:0] rd_fifo [0:3];
    logic [7:0] rd_latched;
    logic [1:0] rd_head, rd_tail;
    logic [2:0] rd_cnt;

    logic       dsp_reset_hold;
    logic       speaker_on;
    logic [7:0] test_reg;
    logic [7:0] cmd_active;
    logic [2:0] cmd_args_rem;
    logic [7:0] cmd_arg0, cmd_arg1;

    // Sample rate divider (in 14.31818 MHz osc_ce_i ticks per sample)
    logic [15:0] sample_period;
    logic [15:0] sample_cnt;
    logic [15:0] block_size;

    // 8-bit & 16-bit DMA engine state
    logic        dma8_active, dma8_paused, dma8_auto, dma8_stereo, dma8_signed;
    logic [15:0] dma8_rem;
    logic        dma8_chan_r;

    logic        dma16_active, dma16_paused, dma16_auto, dma16_stereo, dma16_signed;
    logic [15:0] dma16_rem;
    logic        dma16_chan_r;

    logic signed [15:0] cur_pcm_l, cur_pcm_r;

    assign speaker_on_o = speaker_on;
    assign pcm_l_o      = speaker_on ? cur_pcm_l : 16'sd0;
    assign pcm_r_o      = speaker_on ? cur_pcm_r : 16'sd0;

    // Combinational register read mux
    // On +0Ah, hold the popped byte across multi-cycle ISA -IOR strobes
    // (rd_edge_i fires on the leading cycle; subsequent cycles return rd_latched).
    always_comb begin
        case (reg_off_i)
            4'hA:    d_o = rd_edge_i ? ((rd_cnt != 3'd0) ? rd_fifo[rd_head] : 8'hFF) : rd_latched;
            4'hC:    d_o = {dsp_reset_hold, 7'h7F}; // bit 7 = 0 means ready to accept cmd
            4'hE:    d_o = {(rd_cnt != 3'd0), 7'h7F};
            4'hF:    d_o = 8'hFF;
            default: d_o = 8'hFF;
        endcase
    end

    // Helper: convert 8-bit PCM byte (unsigned or signed) to 16-bit signed
    function automatic logic signed [15:0] pcm8_to_s16(input logic [7:0] b, input logic is_signed);
        if (is_signed) begin
            pcm8_to_s16 = $signed({b, 8'h00});
        end else begin
            pcm8_to_s16 = $signed({~b[7], b[6:0], 8'h00});
        end
    endfunction

    // Helper: approximate osc_ce_i period from time constant tc:
    // period = (256 - tc) * 14.31818 ~= (256 - tc) * 14 (clamped >= 16)
    function automatic logic [15:0] tc_to_period(input logic [7:0] tc);
        logic [8:0] diff;
        logic [15:0] p;
        diff = 9'd256 - {1'b0, tc};
        p    = ({7'd0, diff} << 3) + ({7'd0, diff} << 2) + ({7'd0, diff} << 1);
        tc_to_period = (p < 16'd16) ? 16'd16 : p;
    endfunction

    // Helper: approximate osc_ce_i period from SB16 Hz sample rate
    function automatic logic [15:0] hz_to_period(input logic [15:0] hz);
        if (hz >= 16'd44100)      hz_to_period = 16'd325;
        else if (hz >= 16'd22050) hz_to_period = 16'd649;
        else if (hz >= 16'd11025) hz_to_period = 16'd1299;
        else if (hz >= 16'd8000)  hz_to_period = 16'd1790;
        else                      hz_to_period = 16'd2864;
    endfunction

    // Unused sink
    logic _unused_dsp;
    assign _unused_dsp = &{1'b0, cmd_arg0[7:6], cmd_arg0[3:0], cmd_arg1};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rd_head        <= 2'd0;
            rd_tail        <= 2'd0;
            rd_cnt         <= 3'd0;
            rd_fifo[0]     <= 8'h00;
            rd_fifo[1]     <= 8'h00;
            rd_fifo[2]     <= 8'h00;
            rd_fifo[3]     <= 8'h00;
            rd_latched     <= 8'hFF;
            dsp_reset_hold <= 1'b0;
            speaker_on     <= 1'b0;
            test_reg       <= 8'h00;
            cmd_active     <= 8'h00;
            cmd_args_rem   <= 3'd0;
            cmd_arg0       <= 8'h00;
            cmd_arg1       <= 8'h00;
            sample_period  <= 16'd649; // ~22.05 kHz default
            sample_cnt     <= 16'd0;
            block_size     <= 16'd0;
            dma8_active    <= 1'b0;
            dma8_paused    <= 1'b0;
            dma8_auto      <= 1'b0;
            dma8_stereo    <= 1'b0;
            dma8_signed    <= 1'b0;
            dma8_rem       <= 16'd0;
            dma8_chan_r    <= 1'b0;
            dma16_active   <= 1'b0;
            dma16_paused   <= 1'b0;
            dma16_auto     <= 1'b0;
            dma16_stereo   <= 1'b0;
            dma16_signed   <= 1'b0;
            dma16_rem      <= 16'd0;
            dma16_chan_r   <= 1'b0;
            dreq8_o        <= 1'b0;
            dreq16_o       <= 1'b0;
            irq8_o         <= 1'b0;
            irq16_o        <= 1'b0;
            cur_pcm_l      <= 16'sd0;
            cur_pcm_r      <= 16'sd0;
        end else begin
            // ---- Sample-rate timer & DMA request generation ----
            if (osc_ce_i && !dsp_reset_hold) begin
                if ((dma8_active && !dma8_paused) || (dma16_active && !dma16_paused)) begin
                    if (sample_cnt == 16'd0) begin
                        sample_cnt <= sample_period;
                        if (dma8_active && !dma8_paused)   dreq8_o  <= 1'b1;
                        if (dma16_active && !dma16_paused) dreq16_o <= 1'b1;
                    end else begin
                        sample_cnt <= sample_cnt - 16'd1;
                    end
                end
            end

            // ---- 8-bit DMA transfer acceptance ----
            if (!dack8_n_i && dma_wr_edge_i && dreq8_o) begin
                logic signed [15:0] s8;
                s8 = pcm8_to_s16(dma_d8_i, dma8_signed);
                dreq8_o <= 1'b0;
                if (dma8_stereo) begin
                    if (!dma8_chan_r) cur_pcm_l <= s8;
                    else              cur_pcm_r <= s8;
                    dma8_chan_r <= ~dma8_chan_r;
                end else begin
                    cur_pcm_l <= s8;
                    cur_pcm_r <= s8;
                end
                if (dma8_rem == 16'd0) begin
                    irq8_o <= 1'b1;
                    if (dma8_auto) begin
                        dma8_rem <= block_size;
                    end else begin
                        dma8_active <= 1'b0;
                    end
                end else begin
                    dma8_rem <= dma8_rem - 16'd1;
                end
            end

            // ---- 16-bit DMA transfer acceptance (SB16) ----
            if (!dack16_n_i && dma_wr_edge_i && dreq16_o) begin
                logic signed [15:0] s16;
                s16 = dma16_signed ? $signed(dma_d16_i) : $signed({~dma_d16_i[15], dma_d16_i[14:0]});
                dreq16_o <= 1'b0;
                if (dma16_stereo) begin
                    if (!dma16_chan_r) cur_pcm_l <= s16;
                    else               cur_pcm_r <= s16;
                    dma16_chan_r <= ~dma16_chan_r;
                end else begin
                    cur_pcm_l <= s16;
                    cur_pcm_r <= s16;
                end
                if (dma16_rem == 16'd0) begin
                    irq16_o <= 1'b1;
                    if (dma16_auto) begin
                        dma16_rem <= block_size;
                    end else begin
                        dma16_active <= 1'b0;
                    end
                end else begin
                    dma16_rem <= dma16_rem - 16'd1;
                end
            end

            // ---- CPU Read side effects ----
            if (cs_i && rd_edge_i) begin
                if (reg_off_i == 4'hA) begin
                    if (rd_cnt != 3'd0) begin
                        rd_latched <= rd_fifo[rd_head];
                        rd_head    <= rd_head + 2'd1;
                        rd_cnt     <= rd_cnt - 3'd1;
                    end else begin
                        rd_latched <= 8'hFF;
                    end
                end else if (reg_off_i == 4'hE) begin
                    irq8_o <= 1'b0; // Reading +0Eh acknowledges 8-bit DMA IRQ
                end else if (reg_off_i == 4'hF) begin
                    irq16_o <= 1'b0; // Reading +0Fh acknowledges 16-bit DMA IRQ (SB16)
                end
            end

            // ---- CPU Write handling ----
            if (cs_i && wr_edge_i) begin
                if (reg_off_i == 4'h6) begin
                    if (d_i[0]) begin
                        // Assert DSP reset
                        dsp_reset_hold <= 1'b1;
                        dma8_active    <= 1'b0;
                        dma16_active   <= 1'b0;
                        dreq8_o        <= 1'b0;
                        dreq16_o       <= 1'b0;
                        irq8_o         <= 1'b0;
                        irq16_o        <= 1'b0;
                        cmd_args_rem   <= 3'd0;
                        speaker_on     <= 1'b0;
                        rd_head        <= 2'd0;
                        rd_tail        <= 2'd0;
                        rd_cnt         <= 3'd0;
                    end else if (dsp_reset_hold) begin
                        // Release DSP reset -> push 0xAA ready byte!
                        dsp_reset_hold <= 1'b0;
                        rd_fifo[0]     <= 8'hAA;
                        rd_head        <= 2'd0;
                        rd_tail        <= 2'd1;
                        rd_cnt         <= 3'd1;
                    end
                end else if (reg_off_i == 4'hC && !dsp_reset_hold) begin
                    if (cmd_args_rem == 3'd0) begin
                        // New DSP command byte
                        cmd_active <= d_i;
                        case (d_i)
                            8'h10, 8'h40, 8'hE0, 8'hE4: begin
                                cmd_args_rem <= 3'd1;
                            end
                            8'h14, 8'h41, 8'h48, 8'h91: begin
                                cmd_args_rem <= 3'd2;
                            end
                            8'h1C, 8'h90: begin
                                // Auto-init 8-bit DMA using programmed block_size
                                dma8_active <= 1'b1;
                                dma8_paused <= 1'b0;
                                dma8_auto   <= 1'b1;
                                dma8_stereo <= 1'b0;
                                dma8_signed <= 1'b0;
                                dma8_rem    <= block_size;
                                sample_cnt  <= 16'd0;
                            end
                            8'hD0: dma8_paused  <= 1'b1;
                            8'hD1: speaker_on   <= 1'b1;
                            8'hD3: speaker_on   <= 1'b0;
                            8'hD4: dma8_paused  <= 1'b0;
                            8'hD5: dma16_paused <= 1'b1;
                            8'hD6: dma16_paused <= 1'b0;
                            8'hD8: begin
                                if (rd_cnt < 3'd4) begin
                                    rd_fifo[rd_tail] <= speaker_on ? 8'hFF : 8'h00;
                                    rd_tail          <= rd_tail + 2'd1;
                                    rd_cnt           <= rd_cnt + 3'd1;
                                end
                            end
                            8'hD9: dma16_auto <= 1'b0;
                            8'hDA: dma8_auto  <= 1'b0;
                            8'hE1: begin
                                // Get DSP Version (2 bytes: major, minor)
                                rd_fifo[0] <= DSP_VER_MAJ;
                                rd_fifo[1] <= DSP_VER_MIN;
                                rd_head    <= 2'd0;
                                rd_tail    <= 2'd2;
                                rd_cnt     <= 3'd2;
                            end
                            8'hE8: begin
                                if (rd_cnt < 3'd4) begin
                                    rd_fifo[rd_tail] <= test_reg;
                                    rd_tail          <= rd_tail + 2'd1;
                                    rd_cnt           <= rd_cnt + 3'd1;
                                end
                            end
                            8'hF2: irq8_o  <= 1'b1;
                            8'hF3: irq16_o <= 1'b1;
                            default: begin
                                // SB16 0xB0..0xBF (16-bit DMA) & 0xC0..0xCF (8-bit DMA): 3 arg bytes (mode, lo, hi)
                                if (d_i[7:4] == 4'hB || d_i[7:4] == 4'hC) begin
                                    cmd_args_rem <= 3'd3;
                                end
                            end
                        endcase
                    end else begin
                        // Command argument bytes
                        if (cmd_args_rem == 3'd3) begin
                            cmd_arg0     <= d_i; // SB16 mode byte ([5]=stereo, [4]=signed)
                            cmd_args_rem <= 3'd2;
                        end else if (cmd_args_rem == 3'd2) begin
                            cmd_arg1     <= d_i; // lo (or hi for 0x41)
                            cmd_args_rem <= 3'd1;
                        end else begin
                            // Final argument byte
                            cmd_args_rem <= 3'd0;
                            case (cmd_active)
                                8'h10: begin
                                    cur_pcm_l <= pcm8_to_s16(d_i, 1'b0);
                                    cur_pcm_r <= pcm8_to_s16(d_i, 1'b0);
                                end
                                8'h14, 8'h91: begin
                                    dma8_active <= 1'b1;
                                    dma8_paused <= 1'b0;
                                    dma8_auto   <= 1'b0;
                                    dma8_stereo <= 1'b0;
                                    dma8_signed <= 1'b0;
                                    dma8_rem    <= {d_i, cmd_arg1};
                                    sample_cnt  <= 16'd0;
                                end
                                8'h40: sample_period <= tc_to_period(d_i);
                                8'h41: sample_period <= hz_to_period({cmd_arg1, d_i});
                                8'h48: block_size    <= {d_i, cmd_arg1};
                                8'hE0: begin
                                    if (rd_cnt < 3'd4) begin
                                        rd_fifo[rd_tail] <= ~d_i;
                                        rd_tail          <= rd_tail + 2'd1;
                                        rd_cnt           <= rd_cnt + 3'd1;
                                    end
                                end
                                8'hE4: test_reg <= d_i;
                                default: begin
                                    if (cmd_active[7:4] == 4'hB) begin
                                        // SB16 16-bit DMA playback
                                        dma16_active <= 1'b1;
                                        dma16_paused <= 1'b0;
                                        dma16_auto   <= cmd_active[2];
                                        dma16_stereo <= cmd_arg0[5];
                                        dma16_signed <= cmd_arg0[4];
                                        dma16_chan_r <= 1'b0;
                                        dma16_rem    <= {d_i, cmd_arg1};
                                        block_size   <= {d_i, cmd_arg1};
                                        sample_cnt   <= 16'd0;
                                    end else if (cmd_active[7:4] == 4'hC) begin
                                        // SB16 8-bit DMA playback
                                        dma8_active <= 1'b1;
                                        dma8_paused <= 1'b0;
                                        dma8_auto   <= cmd_active[2];
                                        dma8_stereo <= cmd_arg0[5];
                                        dma8_signed <= cmd_arg0[4];
                                        dma8_chan_r <= 1'b0;
                                        dma8_rem    <= {d_i, cmd_arg1};
                                        block_size  <= {d_i, cmd_arg1};
                                        sample_cnt  <= 16'd0;
                                    end
                                end
                            endcase
                        end
                    end
                end
            end
        end
    end
endmodule
