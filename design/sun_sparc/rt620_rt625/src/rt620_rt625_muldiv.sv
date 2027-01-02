// TI RT620_RT625 (hyperSPARC / SPARC V8) iterative hardware multiplier & divider
// Multiply: 32 cycles signed/unsigned 32x32 -> 64-bit {res_hi, res_lo}
// Divide:   64 cycles signed/unsigned 64/32 restoring division with exact
//           SPARC V8 overflow saturation (Manual B.20/B.21) and div_zero flag.

module rt620_rt625_muldiv (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,
    input  logic        is_div,
    input  logic        is_signed,
    input  logic [31:0] op_a,
    input  logic [31:0] op_b,
    input  logic [31:0] y_in,
    output logic        busy,
    output logic        done,
    output logic [31:0] res_lo,
    output logic [31:0] res_hi,
    output logic        div_ovf,
    output logic        div_zero
);
    typedef enum logic [1:0] {
        MD_IDLE,
        MD_MUL,
        MD_DIV,
        MD_FINISH
    } md_state_t;

    md_state_t state;
    logic        signed_r;
    logic        neg_r;
    logic [6:0]  cnt;
    logic [31:0] mcand_r;
    logic [31:0] div_mag_r;
    logic [31:0] prod_hi_r;
    logic [31:0] prod_lo_r;
    logic [31:0] rem_r;
    logic [63:0] quot_r;

    // Combinational start operand preparation
    logic        start_a_neg_mul, start_b_neg_mul;
    logic [31:0] start_a_mag_mul, start_b_mag_mul;
    logic        start_a_neg_div, start_b_neg_div;
    logic [63:0] start_dvd_in, start_dvd_mag;
    logic [31:0] start_div_mag;

    // Combinational loop step helpers
    logic [32:0] mul_sum;
    logic [32:0] div_rem_sh;
    logic [32:0] div_rem_sub;
    logic        div_ge;

    // Combinational finish helpers
    logic [63:0] prod_final;
    logic [31:0] div_q_neg;

    always_comb begin
        start_a_neg_mul = is_signed && op_a[31];
        start_b_neg_mul = is_signed && op_b[31];
        start_a_mag_mul = start_a_neg_mul ? (~op_a + 32'd1) : op_a;
        start_b_mag_mul = start_b_neg_mul ? (~op_b + 32'd1) : op_b;

        start_dvd_in    = {y_in, op_a};
        start_a_neg_div = is_signed && start_dvd_in[63];
        start_b_neg_div = is_signed && op_b[31];
        start_dvd_mag   = start_a_neg_div ? (~start_dvd_in + 64'd1) : start_dvd_in;
        start_div_mag   = start_b_neg_div ? (~op_b + 32'd1) : op_b;

        mul_sum     = {1'b0, prod_hi_r} + (prod_lo_r[0] ? {1'b0, mcand_r} : 33'd0);
        div_rem_sh  = {rem_r[31:0], quot_r[63]};
        div_rem_sub = div_rem_sh - {1'b0, div_mag_r};
        div_ge      = (div_rem_sh >= {1'b0, div_mag_r});

        prod_final  = neg_r ? (~{prod_hi_r, prod_lo_r} + 64'd1) : {prod_hi_r, prod_lo_r};
        div_q_neg   = ~quot_r[31:0] + 32'd1;
    end

    logic is_div_r;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= MD_IDLE;
            signed_r  <= 1'b0;
            is_div_r  <= 1'b0;
            neg_r     <= 1'b0;
            cnt       <= 7'd0;
            mcand_r   <= 32'd0;
            div_mag_r <= 32'd0;
            prod_hi_r <= 32'd0;
            prod_lo_r <= 32'd0;
            rem_r     <= 32'd0;
            quot_r    <= 64'd0;
            busy      <= 1'b0;
            done      <= 1'b0;
            res_lo    <= 32'd0;
            res_hi    <= 32'd0;
            div_ovf   <= 1'b0;
            div_zero  <= 1'b0;
        end else begin
            done <= 1'b0;

            case (state)
                MD_IDLE: begin
                    div_zero <= 1'b0;
                    div_ovf  <= 1'b0;
                    if (start) begin
                        signed_r <= is_signed;
                        is_div_r <= is_div;
                        if (!is_div) begin
                            mcand_r   <= start_a_mag_mul;
                            prod_hi_r <= 32'd0;
                            prod_lo_r <= start_b_mag_mul;
                            neg_r     <= start_a_neg_mul ^ start_b_neg_mul;
                            cnt       <= 7'd32;
                            busy      <= 1'b1;
                            state     <= MD_MUL;
                        end else if (op_b == 32'd0) begin
                            busy     <= 1'b0;
                            done     <= 1'b1;
                            div_zero <= 1'b1;
                            res_lo   <= 32'd0;
                            res_hi   <= 32'd0;
                            state    <= MD_IDLE;
                        end else begin
                            div_mag_r <= start_div_mag;
                            rem_r     <= 32'd0;
                            quot_r    <= start_dvd_mag;
                            neg_r     <= start_a_neg_div ^ start_b_neg_div;
                            cnt       <= 7'd64;
                            busy      <= 1'b1;
                            state     <= MD_DIV;
                        end
                    end
                end

                MD_MUL: begin
                    prod_hi_r <= mul_sum[32:1];
                    prod_lo_r <= {mul_sum[0], prod_lo_r[31:1]};
                    cnt       <= cnt - 7'd1;
                    if (cnt == 7'd1)
                        state <= MD_FINISH;
                end

                MD_DIV: begin
                    if (div_ge) begin
                        rem_r  <= div_rem_sub[31:0];
                        quot_r <= {quot_r[62:0], 1'b1};
                    end else begin
                        rem_r  <= div_rem_sh[31:0];
                        quot_r <= {quot_r[62:0], 1'b0};
                    end
                    cnt <= cnt - 7'd1;
                    if (cnt == 7'd1)
                        state <= MD_FINISH;
                end

                MD_FINISH: begin
                    busy  <= 1'b0;
                    done  <= 1'b1;
                    state <= MD_IDLE;
                    if (!is_div_r) begin
                        res_hi  <= prod_final[63:32];
                        res_lo  <= prod_final[31:0];
                        div_ovf <= 1'b0;
                    end else begin
                        res_hi <= 32'd0;
                        if (!signed_r) begin
                            if (quot_r[63:32] != 32'd0) begin
                                res_lo  <= 32'hFFFF_FFFF;
                                div_ovf <= 1'b1;
                            end else begin
                                res_lo  <= quot_r[31:0];
                                div_ovf <= 1'b0;
                            end
                        end else begin
                            if (!neg_r) begin
                                if (quot_r[63:31] != 33'd0) begin
                                    res_lo  <= 32'h7FFF_FFFF;
                                    div_ovf <= 1'b1;
                                end else begin
                                    res_lo  <= quot_r[31:0];
                                    div_ovf <= 1'b0;
                                end
                            end else begin
                                if (quot_r > 64'h0000_0000_8000_0000) begin
                                    res_lo  <= 32'h8000_0000;
                                    div_ovf <= 1'b1;
                                end else begin
                                    res_lo  <= div_q_neg;
                                    div_ovf <= 1'b0;
                                end
                            end
                        end
                    end
                end

                default: state <= MD_IDLE;
            endcase
        end
    end

endmodule
