// Creative Sound Blaster Mixer (CT1345 for SB Pro 2 & CT1745 for SB 16).
//
// Implements mixer address/data registers (+04h/+05h), CT1345 stereo/volume
// registers (0x00, 0x04, 0x0E, 0x22, 0x26), CT1745 volume & resource registers
// (0x30..0x35, 0x80 IRQ setup, 0x81 DMA setup, 0x82 Interrupt Status), and
// digital stereo volume scaling + mixing of FM, PCM, and C/MS audio streams.
module sb_mixer #(
    parameter logic IS_CT1745 = 1'b1
) (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               wr_addr_i,
    input  logic               wr_data_i,
    input  logic [7:0]         d_i,
    output logic [7:0]         d_o,
    // Live DSP IRQ status inputs (for CT1745 reg 0x82)
    input  logic               irq8_i,
    input  logic               irq16_i,
    // SB Pro stereo mode flag (CT1345 reg 0x0E[1])
    output logic               sbpro_stereo_o,
    // Audio sources (16-bit signed stereo)
    input  logic signed [15:0] fm_l_i,
    input  logic signed [15:0] fm_r_i,
    input  logic signed [15:0] pcm_l_i,
    input  logic signed [15:0] pcm_r_i,
    input  logic signed [15:0] cms_l_i,
    input  logic signed [15:0] cms_r_i,
    // Mixed stereo 16-bit signed output
    output logic signed [15:0] mix_l_o,
    output logic signed [15:0] mix_r_o
);
    logic [7:0] addr_latch;
    // 5-bit volume gains (0..31, default 24 = 0x18)
    logic [4:0] master_l, master_r;
    logic [4:0] voice_l,  voice_r;
    logic [4:0] fm_l,     fm_r;
    logic [7:0] reg_out_ctrl; // 0x0E (SB Pro stereo/filter)
    logic [7:0] reg_irq_cfg;  // 0x80 (default 0x02 = IRQ 5)
    logic [7:0] reg_dma_cfg;  // 0x81 (default 0x22 = DMA 1 + DMA 5)

    assign sbpro_stereo_o = reg_out_ctrl[1];

    // Combinational mixer register read
    always_comb begin
        case (addr_latch)
            8'h04:   d_o = {voice_l[4:1], voice_r[4:1]};
            8'h0E:   d_o = reg_out_ctrl;
            8'h22:   d_o = {master_l[4:1], master_r[4:1]};
            8'h26:   d_o = {fm_l[4:1], fm_r[4:1]};
            8'h30:   d_o = IS_CT1745 ? {master_l, 3'b000} : 8'hFF;
            8'h31:   d_o = IS_CT1745 ? {master_r, 3'b000} : 8'hFF;
            8'h32:   d_o = IS_CT1745 ? {voice_l,  3'b000} : 8'hFF;
            8'h33:   d_o = IS_CT1745 ? {voice_r,  3'b000} : 8'hFF;
            8'h34:   d_o = IS_CT1745 ? {fm_l,     3'b000} : 8'hFF;
            8'h35:   d_o = IS_CT1745 ? {fm_r,     3'b000} : 8'hFF;
            8'h80:   d_o = IS_CT1745 ? reg_irq_cfg : 8'hFF;
            8'h81:   d_o = IS_CT1745 ? reg_dma_cfg : 8'hFF;
            8'h82:   d_o = IS_CT1745 ? {6'b000000, irq16_i, irq8_i} : 8'hFF;
            default: d_o = 8'h00;
        endcase
    end

    // Digital gain scaling & saturating stereo mixer
    function automatic logic signed [15:0] scale5(input logic signed [15:0] s, input logic [4:0] g);
        logic signed [21:0] prod;
        logic               _unused_p;
        prod      = s * $signed({1'b0, g});
        _unused_p = &{1'b0, prod[21], prod[4:0]};
        scale5    = prod[20:5];
    endfunction

    logic signed [17:0] sum_l, sum_r;
    logic signed [15:0] pre_l, pre_r;
    always_comb begin
        sum_l = $signed({{2{fm_l_i[15]}}, scale5(fm_l_i, fm_l)})
              + $signed({{2{pcm_l_i[15]}}, scale5(pcm_l_i, voice_l)})
              + $signed({{2{cms_l_i[15]}}, cms_l_i});
        sum_r = $signed({{2{fm_r_i[15]}}, scale5(fm_r_i, fm_r)})
              + $signed({{2{pcm_r_i[15]}}, scale5(pcm_r_i, voice_r)})
              + $signed({{2{cms_r_i[15]}}, cms_r_i});

        pre_l = (sum_l > 18'sd32767) ? 16'sd32767 :
                (sum_l < -18'sd32768) ? -16'sd32768 : sum_l[15:0];
        pre_r = (sum_r > 18'sd32767) ? 16'sd32767 :
                (sum_r < -18'sd32768) ? -16'sd32768 : sum_r[15:0];

        mix_l_o = scale5(pre_l, master_l);
        mix_r_o = scale5(pre_r, master_r);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            addr_latch   <= 8'h00;
            master_l     <= 5'd31;
            master_r     <= 5'd31;
            voice_l      <= 5'd31;
            voice_r      <= 5'd31;
            fm_l         <= 5'd31;
            fm_r         <= 5'd31;
            reg_out_ctrl <= 8'h00;
            reg_irq_cfg  <= 8'h02; // IRQ 5
            reg_dma_cfg  <= 8'h22; // DMA 1 (8-bit) + DMA 5 (16-bit)
        end else begin
            if (wr_addr_i) begin
                addr_latch <= d_i;
            end else if (wr_data_i) begin
                case (addr_latch)
                    8'h00: begin // Mixer reset
                        master_l     <= 5'd24;
                        master_r     <= 5'd24;
                        voice_l      <= 5'd24;
                        voice_r      <= 5'd24;
                        fm_l         <= 5'd24;
                        fm_r         <= 5'd24;
                        reg_out_ctrl <= 8'h00;
                    end
                    8'h04: begin
                        voice_l <= {d_i[7:4], 1'b1};
                        voice_r <= {d_i[3:0], 1'b1};
                    end
                    8'h0E: reg_out_ctrl <= d_i;
                    8'h22: begin
                        master_l <= {d_i[7:4], 1'b1};
                        master_r <= {d_i[3:0], 1'b1};
                    end
                    8'h26: begin
                        fm_l <= {d_i[7:4], 1'b1};
                        fm_r <= {d_i[3:0], 1'b1};
                    end
                    8'h30: if (IS_CT1745) master_l    <= d_i[7:3];
                    8'h31: if (IS_CT1745) master_r    <= d_i[7:3];
                    8'h32: if (IS_CT1745) voice_l     <= d_i[7:3];
                    8'h33: if (IS_CT1745) voice_r     <= d_i[7:3];
                    8'h34: if (IS_CT1745) fm_l        <= d_i[7:3];
                    8'h35: if (IS_CT1745) fm_r        <= d_i[7:3];
                    8'h80: if (IS_CT1745) reg_irq_cfg <= d_i;
                    8'h81: if (IS_CT1745) reg_dma_cfg <= d_i;
                    default: ;
                endcase
            end
        end
    end
endmodule
