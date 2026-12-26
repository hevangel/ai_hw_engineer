// DEC CFPA 78134 (DC513 / DC581) High-Speed Radix-16 Multiply & Radix-4 Divide Unit
// Matches McLellan, Wolrich & Wodlowski (DTJ No. 7, Aug 1988):
//   - 16-bit/cycle radix-16 multiply: 64x64 unsigned product in 4 clock cycles
//   - 2-bit/cycle radix-4 restoring divide: 128/64 unsigned quotient in 32 clock cycles
// Drop-in port contract matching dec_78134.sv (prod/quot/rem latched on done).

module dec_78134_muldiv (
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
    logic [61:0]  quot_r;

    // Radix-16 (16-bit/cycle) multiply: 64 x 16 partial product into 128-bit right-shift accumulator
    logic [63:0]  mul_a_in;
    logic [127:0] mul_acc_in;
    logic [79:0]  mul_pp;
    logic [79:0]  mul_hi_sum;
    logic [127:0] mul_next;

    // Radix-4 (2-bit/cycle) restoring divide: 2 trial subtracts per cycle
    logic [64:0]  rem_sh1, sub1;
    logic [63:0]  rem1;
    logic         q1;
    logic [64:0]  rem_sh2, sub2;
    logic [63:0]  rem2;
    logic         q2;
    logic [63:0]  div_next_q;

    always_comb begin
        mul_a_in   = (start && !busy) ? op_a          : mcand_r;
        mul_acc_in = (start && !busy) ? {64'd0, op_b} : acc_r;
        mul_pp     = {16'd0, mul_a_in} * {64'd0, mul_acc_in[15:0]};
        mul_hi_sum = {16'd0, mul_acc_in[127:64]} + mul_pp;
        mul_next   = {mul_hi_sum, mul_acc_in[63:16]};

        rem_sh1 = {acc_r[127:64], acc_r[63]};
        sub1    = rem_sh1 - {1'b0, div_r};
        if (!sub1[64]) begin
            rem1 = sub1[63:0];
            q1   = 1'b1;
        end else begin
            rem1 = rem_sh1[63:0];
            q1   = 1'b0;
        end

        rem_sh2 = {rem1, acc_r[62]};
        sub2    = rem_sh2 - {1'b0, div_r};
        if (!sub2[64]) begin
            rem2 = sub2[63:0];
            q2   = 1'b1;
        end else begin
            rem2 = rem_sh2[63:0];
            q2   = 1'b0;
        end

        div_next_q = {quot_r, q1, q2};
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
            quot_r   <= 62'd0;
            prod     <= 128'd0;
            quot     <= 64'd0;
            rem      <= 64'd0;
        end else begin
            done <= 1'b0;
            if (start && !busy) begin
                busy     <= 1'b1;
                div_mode <= is_div;
                if (!is_div) begin
                    count   <= 7'd3;           // slice 0 done now; 3 more cycles = 4 cycles total
                    mcand_r <= op_a;
                    acc_r   <= mul_next;
                end else begin
                    count   <= 7'd32;          // 32 cycles x 2 bits = 64 bits
                    acc_r   <= {op_a_hi, op_a};
                    div_r   <= op_b;
                    quot_r  <= 62'd0;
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
                    acc_r  <= {rem2, acc_r[61:0], 2'b00};
                    quot_r <= div_next_q[61:0];
                    if (count == 7'd1) begin
                        busy <= 1'b0;
                        done <= 1'b1;
                        quot <= div_next_q;
                        rem  <= rem2;
                    end
                end
                count <= count - 7'd1;
            end
        end
    end

`ifdef FORMAL
    always_ff @(posedge clk) begin
        if (rst_n) begin
            // CFPA cycle bounds: multiply <= 4 cycles (3 remaining after start), divide <= 32 cycles
            if (busy && !div_mode) assert(count >= 7'd1 && count <= 7'd3);
            if (busy &&  div_mode) assert(count >= 7'd1 && count <= 7'd32);
            assert(!(busy && done));
        end
    end
`endif
endmodule
