// The arithmetic unit gives the exact result, or the fault, of every operator of one clock for
// all operands. The rules are written again from 171860-004 pp.8-4, 8-5, 10-15 to 10-43 and
// 12-18 to 12-22, with 64-bit numbers and one bit at a time. Results of multiplication and
// division are proved in intel_43202_alu_long_props; here they only end in time, and with a
// fault for zero.
module intel_43202_alu_props (
    input logic        clk,
    input logic        rst_n,
    input logic        start,
    input logic [5:0]  op,
    input logic [2:0]  kind,
    input logic [79:0] a,
    input logic [31:0] b,
    input logic [31:0] old
);
    logic        ready, done, fault, f_busy;
    logic [79:0] result;
    logic [1:0]  code;
    logic [5:0]  f_left;
    intel_43202_alu dut (
        .f_busy_o(f_busy), .f_left_o(f_left), .clk, .rst_n, .start_i(start), .ready_o(ready), .op_i(op),
        .type_i(kind), .a_i(a), .b_i(b), .old_i(old), .done_o(done), .result_o(result), .fault_o(fault),
        .fault_code_o(code), .f_high_o(), .f_low_o(), .f_factor_o(), .f_flip_o(), .f_op_o(), .f_type_o());

    // Integer types: 0 character, 1 short ordinal, 2 short integer, 3 ordinal, 4 integer
    function automatic logic [63:0] number(input logic [31:0] v, input logic [2:0] t);
        case (t)
            3'd0:    number = {56'd0, v[7:0]};
            3'd1:    number = {48'd0, v[15:0]};
            3'd2:    number = {48'd0, v[15:0]} - (v[15] ? 64'd65536 : 64'd0);
            3'd3:    number = {32'd0, v};
            default: number = {32'd0, v} - (v[31] ? 64'h1_0000_0000 : 64'd0);
        endcase
    endfunction
    function automatic logic inside_type(input logic [63:0] v, input logic [2:0] t);
        case (t)
            3'd0:    inside_type = v < 64'd256;
            3'd1:    inside_type = v < 64'd65536;
            3'd2:    inside_type = v + 64'd32768 < 64'd65536;
            3'd3:    inside_type = v < 64'h1_0000_0000;
            default: inside_type = v + 64'h8000_0000 < 64'h1_0000_0000;
        endcase
    endfunction

    logic [63:0] x, y, exact, low, high;
    logic [5:0]  bits;
    logic [2:0]  to;                       // type of the result
    logic        arithmetic, compare, truth;
    logic        want_fault;
    logic [1:0]  want_code;
    logic        integer_type;
    assign integer_type = kind <= 3'd4;
    assign bits = kind == 3'd0 ? 6'd8 : kind <= 3'd2 ? 6'd16 : 6'd32;
    assign x    = number(a[31:0], kind);
    assign y    = number(b, kind);
    assign low  = kind <= 3'd2 ? number({16'd0, a[15:0]}, kind) : number(a[31:0], kind);
    assign high = kind <= 3'd2 ? number({16'd0, a[31:16]}, kind) : number(a[63:32], kind);
    always_comb begin
        to         = op[5] ? op[2:0] : kind;
        arithmetic = 1'b1;
        compare    = 1'b0;
        truth      = 1'b0;
        exact      = 64'd0;
        case (op)
            6'd1:  exact = 64'd0;
            6'd2:  exact = 64'd1;
            6'd8:  exact = y + x;
            6'd9:  exact = y - x;
            6'd10: exact = x + 64'd1;
            6'd11: exact = x - 64'd1;
            6'd12: exact = 64'd0 - x;
            6'd16: {compare, truth} = {1'b1, x == y};
            6'd17: {compare, truth} = {1'b1, x != y};
            6'd18: {compare, truth} = {1'b1, x == 64'd0};
            6'd19: {compare, truth} = {1'b1, x != 64'd0};
            6'd20: {compare, truth} = {1'b1, $signed(x) < $signed(y)};
            6'd21: {compare, truth} = {1'b1, $signed(x) <= $signed(y)};
            6'd22: {compare, truth} = {1'b1, $signed(x) > $signed(64'd0)};
            6'd23: {compare, truth} = {1'b1, $signed(x) < $signed(64'd0)};
            6'd28: exact = y;
            6'd32, 6'd33, 6'd34, 6'd35, 6'd36: exact = x;
            default: arithmetic = 1'b0;
        endcase
        if (compare) arithmetic = 1'b0;
        want_fault = arithmetic && !inside_type(exact, to);
        want_code  = 2'd1;
        if (op == 6'd28 && $signed(y) < $signed(low))       {want_fault, want_code} = {1'b1, 2'd2};
        else if (op == 6'd28 && $signed(y) > $signed(high)) {want_fault, want_code} = {1'b1, 2'd1};
        if ((op == 6'd14 || op == 6'd15) && x == 64'd0)     {want_fault, want_code} = {1'b1, 2'd0};
    end

    // The clock before
    logic        started = 1'b0, was = 1'b0, slow = 1'b0;
    logic [5:0]  op_q;
    logic [2:0]  to_q;
    logic [5:0]  bits_q;
    logic [79:0] a_q;
    logic [31:0] b_q, old_q;
    logic [63:0] exact_q;
    logic        arithmetic_q, compare_q, truth_q, fault_q;
    logic [1:0]  code_q;
    always_ff @(posedge clk) begin
        started <= 1'b1;
        was     <= rst_n && start && !(op == 6'd13 || ((op == 6'd14 || op == 6'd15) && x != 64'd0));
        slow    <= rst_n && start && (op == 6'd13 || ((op == 6'd14 || op == 6'd15) && x != 64'd0));
        {op_q, to_q, bits_q, a_q, b_q, old_q, exact_q} <= {op, to, bits, a, b, old, exact};
        {arithmetic_q, compare_q, truth_q, fault_q, code_q} <= {arithmetic, compare, truth, want_fault, want_code};
    end

    // Bit fields: bit n of the field is bit (first + n) modulo the length of the operand.
    logic [4:0] first, last;               // last = width - 1
    logic [4:0] ones;
    assign ones  = bits_q[4:0] - 5'd1;     // 15 or 31
    assign first = a_q[4:0] & ones;
    assign last  = a_q[12:8] & ones;

    logic [63:0] scaled, place_sum;
    assign scaled    = {32'd0, b_q} << a_q[3:0];
    assign place_sum = {48'd0, a_q[31:16]} + 64'd4 * ((scaled / 64'd2048) % 64'd16384);

    always_comb begin
        assume (rst_n == started);
`ifdef FIELDS
        assume (op >= 6'd24 && op <= 6'd28);
`elsif SUMS
        assume ((op >= 6'd8 && op <= 6'd12) || op >= 6'd32);
`elsif REST
        assume (op <= 6'd7 || (op >= 6'd13 && op <= 6'd23));
`endif
        if (start) begin
            assume (ready);
            assume (op <= 6'd28 || (op >= 6'd32 && op <= 6'd36));
            assume (integer_type);
            if (op >= 6'd24 && op <= 6'd26) assume (kind == 3'd1 || kind == 3'd3);
            if (op == 6'd27) assume (kind == 3'd3);
            // Tests of the sign and Move in Range do not exist for characters.
            if (op == 6'd28 || op == 6'd22 || op == 6'd23) assume (kind != 3'd0);
        end
`ifdef COVER
        // Small numbers are enough to reach the cases, and much faster.
        assume (a[79:20] == 60'd0 && b[31:4] == 28'd0 && old[31:4] == 28'd0);
`else
        if (started) begin
            if (was) begin
                assert (done && ready);
                if (op_q != 6'd0) assert (fault == fault_q);
                if (fault) assert (code == code_q);
                else if (arithmetic_q) begin
                    assert (number(result[31:0], to_q) == exact_q);
                    assert (result[79:32] == 48'd0);
                    if (to_q == 3'd0) assert (result[31:8] == 24'd0);
                    if (to_q == 3'd1 || to_q == 3'd2) assert (result[31:16] == 16'd0);
                end else if (compare_q) assert (result == {79'd0, truth_q});
                for (int i = 0; i < 32; i++) if (!fault) begin
                    if (6'(i) >= bits_q && op_q <= 6'd7) assert (!result[i]);
                    else begin
                        if (op_q == 6'd0) assert (result[i] == a_q[i]);
                        if (op_q == 6'd3) assert (result[i] == (a_q[i] && b_q[i]));
                        if (op_q == 6'd4) assert (result[i] == (a_q[i] || b_q[i]));
                        if (op_q == 6'd5) assert (result[i] == (a_q[i] != b_q[i]));
                        if (op_q == 6'd6) assert (result[i] == (a_q[i] == b_q[i]));
                        if (op_q == 6'd7) assert (result[i] == !a_q[i]);
                    end
                    if (op_q == 6'd24) assert (result[i] == (5'(i) <= last && b_q[(first + 5'(i)) & ones]));
                    if (op_q == 6'd25) begin
                        if (5'(i) > ones)                              assert (!result[i]);
                        else if (((5'(i) - first) & ones) <= last)     assert (result[i] == b_q[(5'(i) - first) & ones]);
                        else                                           assert (result[i] == old_q[i]);
                    end
                    if (op_q == 6'd26 && 6'(i) < bits_q) assert (!a_q[i] || result[5:0] >= 6'(i));
                end
                if (op_q == 6'd26) begin
                    if (result[5:0] == bits_q) begin
                        for (int i = 0; i < 32; i++) if (6'(i) < bits_q) assert (!a_q[i]);
                    end else assert (result[5:0] < bits_q && a_q[result[4:0]]);
                end
                if (op_q == 6'd27)         // B12: scaled index = 2048 * access index + displacement
                    assert (result[31:0] == {place_sum[15:0], 5'd0, scaled[10:0]});
            end else if (slow) assert (!done && !ready);
            // Multiplication and division end after 33 clocks.
            assert (ready == !f_busy);
            assert (!f_busy || f_left <= 6'd32);
            assert (!f_busy || !done);
        end
`endif
    end
    logic [5:0] left_q = 6'd0;
    logic       busy_q = 1'b0;            // and not in reset
    always_ff @(posedge clk) begin
        {left_q, busy_q} <= {f_left, f_busy && rst_n};
    end
`ifndef COVER
    always_comb if (started && busy_q) assert (left_q == 6'd0 ? done && !f_busy : f_busy && f_left == left_q - 6'd1);
`endif
    always_ff @(posedge clk) begin
        cover (started && done && was && fault);
        cover (started && done && was && op_q == 6'd25 && result != 80'd0 && a_q[4:0] == 5'd31 && a_q[12:8] == 5'd9);
        cover (started && done && was && op_q == 6'd28 && !fault);
        cover (started && slow);
    end
endmodule
