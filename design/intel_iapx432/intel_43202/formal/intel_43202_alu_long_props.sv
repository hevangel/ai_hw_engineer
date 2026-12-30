// Integer multiplication, division and remainder give the exact result, or the fault, for all
// operands of all types [171860-004 pp.10-15 to 10-43, 12-18 to 12-22].
//
// Both are followed step by step. n steps have been done:
//   MUL  sum = the partial products of the lowest n bits of operand 1, which is the
//        definition of the product of the numbers these bits form.
//   DIV, REM  sum = the product of the divisor and the n quotient bits so far, added up from
//        the bits that the unit has written, highest bit first. Then
//        sum + remainder = the highest n bits of the dividend, and remainder < divisor.
// After 32 steps that is the product, or quotient * divisor + remainder = dividend. Signs:
// the quotient is rounded toward zero, the remainder has the sign of the dividend.
// Task cover starts from any state that task div allows.
`ifdef COVER
`define CHECK assume
`else
`define CHECK assert
`endif
module intel_43202_alu_long_props (
    input logic        clk,
    input logic        rst_n,
    input logic        start,
    input logic [5:0]  op,
    input logic [2:0]  kind,
    input logic [79:0] a,
    input logic [31:0] b,
    input logic [31:0] old
);
    localparam logic [5:0] Mul = 6'd13, Div = 6'd14, Rem = 6'd15;
    logic        ready, done, fault, f_busy, f_flip;
    logic [79:0] result;
    logic [1:0]  code;
    logic [5:0]  f_left, f_op;
    logic [31:0] f_high, f_low, f_factor;
    logic [2:0]  f_type;
    intel_43202_alu dut (
        .f_busy_o(f_busy), .f_left_o(f_left), .f_high_o(f_high), .f_low_o(f_low), .f_factor_o(f_factor),
        .f_flip_o(f_flip), .f_op_o(f_op), .f_type_o(f_type), .clk, .rst_n, .start_i(start), .ready_o(ready),
        .op_i(op), .type_i(kind), .a_i(a), .b_i(b), .old_i(old), .done_o(done), .result_o(result),
        .fault_o(fault), .fault_code_o(code));

    // Integer types: 0 character, 1 short ordinal, 2 short integer, 3 ordinal, 4 integer
    function automatic logic [31:0] cut(input logic [31:0] v, input logic [2:0] t);
        cut = t == 3'd0 ? {24'd0, v[7:0]} : t <= 3'd2 ? {16'd0, v[15:0]} : v;
    endfunction
    function automatic logic negative(input logic [31:0] v, input logic [2:0] t);
        negative = (t == 3'd2 && v[15]) || (t == 3'd4 && v[31]);
    endfunction
    function automatic logic [31:0] magnitude(input logic [31:0] v, input logic [2:0] t);
        magnitude = cut(negative(v, t) ? 32'd0 - v : v, t);
    endfunction

    // The operands, kept from the start
`ifdef COVER
    logic        started = 1'b1, busy_q = 1'b1;
`else
    logic        started = 1'b0, busy_q = 1'b0;   // busy_q: busy in the clock before, not in reset
`endif
    logic [5:0]  op_q;
    logic [2:0]  type_q;
    logic [31:0] x, y;                     // magnitudes of operands 1 and 2
    logic        x_neg, y_neg;
    logic [63:0] sum;
    logic [31:0] quotient;
    logic        done_long = 1'b0;
    logic [5:0]  n;
    assign n = 6'd32 - f_left;

    logic [63:0] sum_now;                  // after the step that has just been made
    logic [31:0] quotient_now;
    logic [5:0]  bit_no;
    assign bit_no = n - 6'd1;
    always_comb begin
        sum_now      = sum;
        quotient_now = quotient;
        if (busy_q && f_busy) begin
            if (op_q == Mul) sum_now = sum + (x[bit_no[4:0]] ? {32'd0, y} << bit_no : 64'd0);
            else begin
                sum_now      = {sum[62:0], 1'b0} + (f_low[0] ? {32'd0, x} : 64'd0);
                quotient_now = {quotient[30:0], f_low[0]};
            end
        end
    end
    always_ff @(posedge clk) begin
        started   <= 1'b1;
        busy_q    <= f_busy && rst_n;
        done_long <= f_busy && rst_n && f_left == 6'd0;
        sum       <= sum_now;
        quotient  <= quotient_now;
        if (start) begin
            {op_q, type_q}           <= {op, kind};
            {x, y}                   <= {magnitude(a[31:0], kind), magnitude(b, kind)};
            {x_neg, y_neg}           <= {negative(a[31:0], kind), negative(b, kind)};
            {sum, quotient}          <= 96'd0;
        end
    end

    // What the result must be
    logic        minus, too_big;
    logic [63:0] size, most;
    assign size  = op_q == Mul ? sum : op_q == Div ? {32'd0, quotient} : {32'd0, y} - sum;
    assign minus = op_q == Rem ? y_neg : x_neg != y_neg;
    always_comb begin
        case (type_q)
            3'd0:    most = 64'h0000_00FF;
            3'd1:    most = 64'h0000_FFFF;
            3'd2:    most = minus ? 64'h0000_8000 : 64'h0000_7FFF;
            3'd3:    most = 64'hFFFF_FFFF;
            default: most = minus ? 64'h8000_0000 : 64'h7FFF_FFFF;
        endcase
        too_big = size > most;
    end

    logic [63:0] seen;                     // the bits of the dividend that have been used
    assign seen = {32'd0, y} >> (6'd32 - n);
    always_comb begin
        assume (rst_n == started);
        assume (kind <= 3'd4 && op >= Mul && op <= Rem);
`ifdef MUL
        assume (op == Mul);
`else
        assume (op != Mul);
`endif
        if (start) assume (ready && (op == Mul || magnitude(a[31:0], kind) != 32'd0));
        if (started && f_busy) begin
            `CHECK (f_left <= 6'd32 && f_op == op_q && f_type == type_q && type_q <= 3'd4);
            `CHECK (f_flip == ((type_q == 3'd2 || type_q == 3'd4) && minus));
            `CHECK (cut(x, type_q) == x && cut(y, type_q) == y);
            `CHECK (type_q == 3'd2 || type_q == 3'd4 || (!x_neg && !y_neg));
            `CHECK (busy_q || n == 6'd0);
            if (n == 6'd0) `CHECK (sum_now == 64'd0 && quotient_now == 32'd0);
`ifdef MUL
            `CHECK (op_q == Mul && f_factor == y);
            // The product so far stands above the bits of operand 1 that are still to come.
            `CHECK ({f_high, f_low} == (sum_now << (6'd32 - n)) + ({32'd0, x} >> n));
            `CHECK (n == 6'd32 || sum_now < 64'h1_0000_0000 << n);
`else
            `CHECK ((op_q == Div || op_q == Rem) && f_factor == x && x != 32'd0);
            `CHECK (f_high < x && sum_now <= seen);
            `CHECK (sum_now + {32'd0, f_high} == seen);
            `CHECK (({32'd0, f_low} & ((64'd1 << n) - 64'd1)) == {32'd0, quotient_now});
            `CHECK (f_low >> n == (y & (32'hFFFF_FFFF >> n)));
`endif
        end
        if (started && done_long) begin
            `CHECK (done && ready && !f_busy);
            `CHECK (fault == too_big);
            if (fault) `CHECK (code == 2'd1);
            else `CHECK (result == {48'd0, cut(minus ? 32'd0 - size[31:0] : size[31:0], type_q)});
        end
        if (started && done) `CHECK (done_long);
    end
    always_ff @(posedge clk) begin
        cover (started && done && done_long && fault);
        cover (started && done && done_long && !fault && minus && size == 64'd3);
    end
endmodule
