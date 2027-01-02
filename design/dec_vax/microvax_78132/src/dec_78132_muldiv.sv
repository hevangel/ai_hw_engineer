// DEC MicroVAX 78132 (DC337) Iterative 64x64 Multiply / 128÷64 Divide Engine
// Shared across F/D/G floating multiply/divide, EMOD, and integer MULL/DIVL/EMUL/EDIV.

module dec_78132_muldiv (
    input  logic         clk,
    input  logic         rst_n,
    input  logic         start,
    input  logic         is_div,       // 0=mul, 1=div
    input  logic [63:0]  op_a,         // multiplicand or dividend low
    input  logic [63:0]  op_a_hi,      // dividend high (for 128/64 fixed-point div)
    input  logic [63:0]  op_b,         // multiplier or divisor
    output logic         busy,
    output logic         done,
    output logic [127:0] prod,         // 128-bit unsigned product
    output logic [63:0]  quot,         // 64-bit unsigned quotient
    output logic [63:0]  rem           // 64-bit unsigned remainder
);
    logic [6:0]   count;
    logic         div_mode;
    logic [63:0]  mcand_r;
    logic [127:0] acc_r;
    logic [63:0]  div_r;
    logic [62:0]  quot_r;
    logic [64:0]  rem_shifted;
    logic [64:0]  sub_try;
    logic [64:0]  mul_hi_sum;
    logic [127:0] mul_next;
    logic [63:0]  div_next_rem;
    logic [63:0]  div_next_q;

    always_comb begin
        mul_hi_sum = acc_r[0] ? ({1'b0, acc_r[127:64]} + {1'b0, mcand_r})
                              : {1'b0, acc_r[127:64]};
        mul_next   = {mul_hi_sum, acc_r[63:1]};

        rem_shifted = {acc_r[127:64], acc_r[63]};
        sub_try     = rem_shifted - {1'b0, div_r};
        if (!sub_try[64]) begin
            div_next_rem = sub_try[63:0];
            div_next_q   = {quot_r, 1'b1};
        end else begin
            div_next_rem = rem_shifted[63:0];
            div_next_q   = {quot_r, 1'b0};
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy     <= 1'b0;
            done     <= 1'b0;
            count    <= 7'd0;
            div_mode <= 1'b0;
            mcand_r  <= 64'd0;
            acc_r    <= 128'd0;
            div_r    <= 64'd0;
            quot_r   <= 63'd0;
            prod     <= 128'd0;
            quot     <= 64'd0;
            rem      <= 64'd0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                busy     <= 1'b1;
                div_mode <= is_div;
                count    <= 7'd64;
                if (!is_div) begin
                    mcand_r <= op_a;
                    acc_r   <= {64'd0, op_b};
                end else begin
                    acc_r   <= {op_a_hi, op_a};
                    div_r   <= op_b;
                    quot_r  <= 63'd0;
                end
            end else if (busy) begin
                if (!div_mode) begin
                    acc_r <= mul_next;
                    if (count == 7'd1) begin
                        busy <= 1'b0;
                        done <= 1'b1;
                        prod <= mul_next;
                    end
                end else begin
                    acc_r  <= {div_next_rem, acc_r[62:0], 1'b0};
                    quot_r <= div_next_q[62:0];
                    if (count == 7'd1) begin
                        busy <= 1'b0;
                        done <= 1'b1;
                        quot <= div_next_q;
                        rem  <= div_next_rem;
                    end
                end
                count <= count - 7'd1;
            end
        end
    end
endmodule
