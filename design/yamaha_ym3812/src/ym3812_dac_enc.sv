// Yamaha YM3014B companion floating-point DAC encoder and serial framer.
// Encodes a 16-bit signed linear sample into a 3-bit exponent (0..7) and
// 10-bit offset-binary mantissa (13-bit floating-point dynamic range), and
// shifts out a 16-bit serial frame on MO/SH/SY clocked by osc_ce_i.
module ym3812_dac_enc (
    input  logic               clk,
    input  logic               rst_n,
    input  logic               osc_ce_i,
    input  logic               ic_n_i,
    input  logic               sample_valid_i,
    input  logic signed [15:0] sample_i,
    output logic [9:0]         dac_mant_o,
    output logic [2:0]         dac_exp_o,
    output logic               dac_mo_o,
    output logic               dac_sh_o,
    output logic               dac_sy_o
);
    logic [2:0]  exp_comb;
    logic [9:0]  mant_comb;
    logic [15:0] abs_val;
    logic signed [15:0] shifted_s;
    logic [15:0] shift_reg;
    logic [4:0]  bit_cnt;

    // Floating-point encoding matching YM3014B 10-bit mantissa + 3-bit exponent:
    // Exponent selects right-shift (0..7) so top magnitude fits in 9 bits + sign.
    always_comb begin
        abs_val = sample_i[15] ? (~sample_i + 16'd1) : sample_i;
        if (abs_val[15]) begin
            exp_comb = 3'd7;
        end else if (abs_val[14]) begin
            exp_comb = 3'd6;
        end else if (abs_val[13]) begin
            exp_comb = 3'd5;
        end else if (abs_val[12]) begin
            exp_comb = 3'd4;
        end else if (abs_val[11]) begin
            exp_comb = 3'd3;
        end else if (abs_val[10]) begin
            exp_comb = 3'd2;
        end else if (abs_val[9]) begin
            exp_comb = 3'd1;
        end else begin
            exp_comb = 3'd0;
        end

        // Extract signed 10-bit mantissa at the selected exponent and convert
        // to offset-binary (MSB inverted) per YM3014B serial format.
        shifted_s = (sample_i >>> exp_comb) + 16'sd512;
        mant_comb = shifted_s[9:0];
    end

    logic _unused_dac;
    assign _unused_dac = &{1'b0, abs_val[8:0], shifted_s[15:10]};

    always_ff @(posedge clk) begin
        if (!rst_n || !ic_n_i) begin
            dac_mant_o <= 10'd512;
            dac_exp_o  <= 3'd0;
            shift_reg  <= 16'd0;
            bit_cnt    <= 5'd0;
            dac_mo_o   <= 1'b0;
            dac_sh_o   <= 1'b0;
            dac_sy_o   <= 1'b0;
        end else if (osc_ce_i) begin
            dac_sy_o <= ~dac_sy_o;
            if (sample_valid_i) begin
                dac_mant_o <= mant_comb;
                dac_exp_o  <= exp_comb;
                // Frame: [15:13]=0, [12:10]=exp, [9:0]=mant (LSB-first serial)
                shift_reg  <= {3'b000, exp_comb, mant_comb};
                bit_cnt    <= 5'd16;
                dac_sh_o   <= 1'b1;
                dac_mo_o   <= mant_comb[0];
            end else if (bit_cnt != 5'd0) begin
                dac_mo_o  <= shift_reg[0];
                shift_reg <= {1'b0, shift_reg[15:1]};
                bit_cnt   <= bit_cnt - 5'd1;
                dac_sh_o  <= (bit_cnt > 5'd10);
            end else begin
                dac_sh_o <= 1'b0;
                dac_mo_o <= 1'b0;
            end
        end
    end
endmodule
