// The floating-point unit, step by step. Each task proves one step for all values that the
// registers can hold, from a rule written without the RTL; the steps join to the whole
// operation. Rules: 171860-004 pp.8-6 to 8-25, 12-17.
//   check   which operands are refused, comparisons, sign operators
//   begin   operands are normalized without a change of value; alignment and sum of ADD, SUB
//   mul     the product is the sum of the partial products, which is its definition
//   div     DIV, REM: quotient * divisor + remainder = dividend * 2**n, remainder < divisor
//   sqt     root**2 + remainder = radicand, remainder <= 2 * root
//   round   the result is the right neighbour of the exact value; faults; conversions
//   order   every operation ends
module intel_43202_fpu_props (
    input logic        clk,
    input logic        rst_n,
    input logic        start,
    input logic [5:0]  op,
    input logic [2:0]  type_a, type_b,
    input logic [79:0] a, b,
    input logic [4:0]  mode
);
    localparam logic [5:0] Add = 6'd8, Sub = 6'd9, Neg = 6'd12, Mul = 6'd13, Div = 6'd14, Rem = 6'd15;
    localparam logic [5:0] Eql = 6'd16, Eqz = 6'd18, Lss = 6'd20, Leq = 6'd21, Ptv = 6'd22, Ntv = 6'd23;
    localparam logic [5:0] Abs = 6'd29, Sqt = 6'd30, ToO = 6'd35, ToI = 6'd36, ToSr = 6'd37, ToR = 6'd38, ToTr = 6'd39;
    localparam logic [3:0] Idle = 4'd0, Check = 4'd1, NormA = 4'd2, NormB = 4'd3, Begin = 4'd4, Digit = 4'd5;
    localparam logic [3:0] Join = 4'd6, Norm = 4'd7, Round = 4'd8, Whole = 4'd9;

    logic        ready, done, fault, r_inexact, f_sign, f_exact, f_first;
    logic [79:0] result, f_a, f_b;
    logic [1:0]  code;
    logic [3:0]  f_state;
    logic [5:0]  f_op;
    logic [2:0]  f_ta, f_tb;
    logic [4:0]  f_mode;
    logic [82:0] f_na, f_nb;
    logic signed [17:0] f_exp;
    logic [67:0] f_frac;
    logic [6:0]  f_left;
    logic [69:0] f_rest;
    logic [66:0] f_digits;
    logic [65:0] f_factor;
    intel_43202_fpu dut (
        .f_state_o(f_state), .f_op_o(f_op), .f_type_a_o(f_ta), .f_type_b_o(f_tb), .f_mode_o(f_mode), .f_a_o(f_a),
        .f_b_o(f_b), .f_na_o(f_na), .f_nb_o(f_nb), .f_sign_o(f_sign), .f_exp_o(f_exp), .f_frac_o(f_frac),
        .f_exact_o(f_exact), .f_left_o(f_left), .f_rest_o(f_rest), .f_digits_o(f_digits), .f_factor_o(f_factor),
        .f_first_o(f_first), .clk, .rst_n, .start_i(start), .ready_o(ready), .op_i(op), .type_a_i(type_a),
        .type_b_i(type_b), .a_i(a), .b_i(b), .precision_i(mode[1:0]), .rounding_i(mode[3:2]), .trap_i(mode[4]),
        .done_o(done), .result_o(result), .fault_o(fault), .fault_code_o(code), .inexact_o(r_inexact));

    // The clock before
    logic        started = 1'b0, live = 1'b0;          // live: no reset in the clock before
    logic [3:0]  l_state;
    logic [5:0]  l_op;
    logic [2:0]  l_ta, l_tb;
    logic [4:0]  l_mode;
    logic [79:0] l_a, l_b;
    logic [82:0] l_na, l_nb;
    logic signed [17:0] l_exp;
    logic [67:0] l_frac;
    logic        l_sign, l_exact;
    logic [69:0] l_rest;
    always_ff @(posedge clk) begin
        started <= 1'b1;
        live    <= rst_n;
        l_rest  <= f_rest;
        {l_state, l_op, l_ta, l_tb, l_mode, l_a, l_b} <= {f_state, f_op, f_ta, f_tb, f_mode, f_a, f_b};
        {l_na, l_nb, l_exp, l_frac, l_sign, l_exact}  <= {f_na, f_nb, f_exp, f_frac, f_sign, f_exact};
    end
    logic signed [17:0] ea, eb, l_ea, l_eb;
    assign ea   = f_na[81:64];
    assign eb   = f_nb[81:64];
    assign l_ea = l_na[81:64];
    assign l_eb = l_nb[81:64];

    // What the microprogram can ask for
    function automatic logic known(input logic [5:0] o, input logic [2:0] ta, input logic [2:0] tb);
        if (ta == 3'd3 || ta == 3'd4) known = o == ToTr;
        else known = ta >= 3'd5 && tb >= 3'd5
                  && (o == Add || o == Sub || o == Mul || o == Div || o == Neg || o == Abs || o == Eqz || o == Ptv || o == Ntv
                      || ((o == Rem || o == Sqt) && ta == 3'd7 && tb == 3'd7)
                      || ((o == Eql || o == Lss || o == Leq) && ta == tb)
                      || ((o == ToO || o == ToI || o == ToSr || o == ToR) && ta == 3'd7) || (o == ToTr && ta != 3'd7));
    endfunction
    logic two;
    assign two = l_op == Add || l_op == Sub || l_op == Mul || l_op == Div || l_op == Rem || l_op == Eql
              || l_op == Lss || l_op == Leq;
    always_comb begin
        assume (rst_n == started);
        if (start) assume (ready && known(op, type_a, type_b));
        if (started && f_state != Idle) assert (known(f_op, f_ta, f_tb));
        if (started && live && l_state != Idle) assert (known(l_op, l_ta, l_tb));
    end

    // ------------------------------------------------------------------ check
    // Operand classes from the bits [Tables 8-3 to 8-5]
    function automatic logic refused(input logic [79:0] v, input logic [2:0] t, input logic unnormal_too);
        case (t)
            3'd5:    refused = v[30:23] == 8'hFF || (v[30:23] == 8'd0 && v[22:0] != 23'd0);
            3'd6:    refused = v[62:52] == 11'h7FF || (v[62:52] == 11'd0 && v[51:0] != 52'd0);
            default: refused = v[78:64] == 15'h7FFF || (v[78:64] == 15'd0 && v[63:0] != 64'd0)
                            || (unnormal_too && v[78:64] != 15'd0 && !v[63]);
        endcase
    endfunction
    // The bits without the sign are in the order of the magnitudes.
    function automatic logic [78:0] plain(input logic [79:0] v, input logic [2:0] t);
        plain = t == 3'd5 ? {48'd0, v[30:0]} : t == 3'd6 ? {16'd0, v[62:0]} : v[78:0];
    endfunction
    function automatic logic negative(input logic [79:0] v, input logic [2:0] t);
        negative = t == 3'd5 ? v[31] : t == 3'd6 ? v[63] : v[79];
    endfunction
    logic               strict, want_domain;
    logic signed [80:0] ka, kb;            // operands as numbers in the same order
    assign strict = l_op == Sqt || l_op == Eql || l_op == Eqz || l_op == Lss || l_op == Leq || l_op == Ptv
                 || l_op == Ntv || l_op == ToO || l_op == ToI || l_op == ToSr || l_op == ToR;
    assign ka = negative(l_a, l_ta) ? 81'd0 - {2'b00, plain(l_a, l_ta)} : {2'b00, plain(l_a, l_ta)};
    assign kb = negative(l_b, l_tb) ? 81'd0 - {2'b00, plain(l_b, l_tb)} : {2'b00, plain(l_b, l_tb)};
    assign want_domain = l_ta >= 3'd5
        && (refused(l_a, l_ta, strict || l_op == Div || l_op == Rem) || (two && refused(l_b, l_tb, strict))
            || ((l_op == Div || l_op == Rem) && ka == 81'd0) || ((l_op == Sqt || l_op == ToO) && ka < 81'sd0));
    // Exponents that an operand can have
    function automatic logic read(input logic signed [17:0] e);
        read = e == -18'sd65536 || (e >= 18'sd0 && e < 18'sd32768);
    endfunction
`ifdef CHECK
    always_comb if (started && live && l_state == Check) begin
        assert ((done && fault) == want_domain);
        if (want_domain) assert (code == 2'd0 && result == 80'd0 && ready);
        else case (l_op)
            Eql:     assert (done && result == {79'd0, ka == kb});
            Lss:     assert (done && result == {79'd0, ka < kb});
            Leq:     assert (done && result == {79'd0, ka <= kb});
            Eqz:     assert (done && result == {79'd0, ka == 81'd0});
            Ptv:     assert (done && result == {79'd0, ka > 81'sd0});
            Ntv:     assert (done && result == {79'd0, ka < 81'sd0});
            Neg, Abs: begin
                assert (done && plain(result, l_ta) == plain(l_a, l_ta));
                assert (negative(result, l_ta) == (l_op == Neg && !negative(l_a, l_ta)));
                if (l_ta == 3'd5) assert (result[79:32] == 48'd0);
                if (l_ta == 3'd6) assert (result[79:64] == 16'd0);
            end
            ToTr:    if (l_ta >= 3'd5) begin           // the same number [Table 8-2]
                assert (done && result[79] == negative(l_a, l_ta));
                if (ka == 81'd0) assert (result[78:0] == 79'd0);
                else if (l_ta == 3'd5) begin
                    assert ({1'b0, result[78:64]} == {8'd0, l_a[30:23]} + 16'd16383 - 16'd127);
                    assert (result[63:0] == {1'b1, l_a[22:0], 40'd0});
                end else begin
                    assert ({1'b0, result[78:64]} == {5'd0, l_a[62:52]} + 16'd16383 - 16'd1023);
                    assert (result[63:0] == {1'b1, l_a[51:0], 11'd0});
                end
            end else begin                 // from an integer: {frac} * 2**-36 is its size
                assert (!done && f_state == Norm && f_exact && f_exp == 18'sd16383 + 18'sd30 && f_frac[35:0] == 36'd0);
                assert (f_sign == (l_ta == 3'd4 && l_a[31]));
                assert (f_frac[67:36] == (f_sign ? 32'd0 - l_a[31:0] : l_a[31:0]));
            end
            default: begin                 // the numbers go on as they are, zero below all others
                assert (!done && f_na[82] == negative(l_a, l_ta) && f_exact == (l_op == Rem));
                if (l_ta == 3'd7) assert (f_na[63:0] == l_a[63:0] && (ea == {3'd0, l_a[78:64]} || l_a[63:0] == 64'd0));
                if (two && l_tb == 3'd7) assert (f_nb[63:0] == l_b[63:0] && (eb == {3'd0, l_b[78:64]} || l_b[63:0] == 64'd0));
                assert (f_na[63:0] != 64'd0 || ea == -18'sd65536);
                assert (read(ea) && (!two || read(eb)));
                if (two) assert (f_nb[82] == negative(l_b, l_tb) && (f_nb[63:0] != 64'd0 || eb == -18'sd65536));
                if (strict && l_op != Sqt) begin
                    assert (f_state == (l_op == ToO || l_op == ToI ? Whole : Norm));
                    assert (f_frac == {l_a[63:0], 4'd0} && f_sign == l_a[79]);
                    if (l_a[63:0] != 64'd0) assert (f_exp + 18'sd1 == {3'd0, l_a[78:64]});
                end else assert (f_state == NormA);
            end
        endcase
    end
`endif

    // ------------------------------------------------------------------ begin
`ifdef BEGIN
    logic               bigger, sign_1, sign_big, minus;
    logic signed [17:0] gap;
    logic [6:0]         by;
    logic [63:0]        big, small_one;
    logic [135:0]       exact;             // of the sum, 2**70 stands for the last place of the bigger one
    logic               below;
    assign bigger    = l_ea > l_eb || (l_ea == l_eb && l_na[63:0] >= l_nb[63:0]);
    assign sign_1    = l_na[82] != (l_op == Sub);
    assign sign_big  = bigger ? sign_1 : l_nb[82];
    assign minus     = sign_1 != l_nb[82];
    assign gap       = bigger ? l_ea - l_eb : l_eb - l_ea;
    assign by        = gap > 18'sd70 ? 7'd70 : gap[6:0];
    assign big       = bigger ? l_na[63:0] : l_nb[63:0];
    assign small_one = bigger ? l_nb[63:0] : l_na[63:0];
    assign exact     = {2'b00, big, 70'd0} + (minus ? 136'd0 - ({2'b00, small_one, 70'd0} >> by) : {2'b00, small_one, 70'd0} >> by);
    assign below     = l_nb[63:0] < l_na[63:0];
    logic signed [17:0] first;             // REM: exponent of the first digit of the quotient
    assign first = l_eb - l_ea - {17'd0, below};
    always_comb if (started && live) begin
`ifdef NORMAL
        if (l_state == NormA) assume (read(l_ea) && read(l_eb));                    // task check
        if (l_state == NormB) assume (read(l_eb));
        // Moved to the left as far as the exponent says, and as far as possible
        if (l_state == NormA) begin
            assert (f_na[63] || l_na[63:0] == 64'd0);
            assert (f_na[63:0] == l_na[63:0] << (l_ea - ea) && ea <= l_ea && l_ea - ea < 18'sd68 && f_na[82] == l_na[82]);
            assert (f_nb == l_nb && f_state == NormB);
        end
        if (l_state == NormB) begin
            assert (f_nb[63] || l_nb[63:0] == 64'd0);
            assert (f_nb[63:0] == l_nb[63:0] << (l_eb - eb) && eb <= l_eb && l_eb - eb < 18'sd68 && f_nb[82] == l_nb[82]);
            assert (f_na == l_na && f_state == Begin);
        end
`endif
`ifdef SUM
        if (l_state == Begin) assume (minus == `MINUS && bigger == `BIGGER);
        if (l_state == Begin && (l_op == Add || l_op == Sub) && l_ea >= -18'sd65603 && l_eb >= -18'sd65603
            && l_ea < 18'sd32768 && l_eb < 18'sd32768) begin
            // The sum, cut below its last place; the last bit says whether anything is missing.
            assert (f_state == Norm && f_exp == (bigger ? l_ea : l_eb) && !f_exact == !l_exact);
            assert (f_frac[67:1] == exact[134:68] && f_frac[0] == (exact[67:0] != 68'd0));
            // Signs of zero [Table 8-6]
            assert (f_sign == (exact != 136'd0 ? sign_big : minus ? l_mode[3:2] == 2'd2 : l_nb[82]));
        end
`endif
`ifdef FIRST
        if (l_state == Begin && l_op == Rem) begin
            assert (f_sign == l_nb[82]);
            if (first < 18'sd0) assert (f_state == Norm && f_frac == {l_nb[63:0], 4'd0} && f_exp + 18'sd1 == l_eb);
            else begin
                assert (f_state == Digit && {11'd0, f_left} == (first < 18'sd64 ? first + 18'sd1 : 18'sd64));
                // Digits that are left for later steps go to the exponent.
                assert (f_exp + 18'sd1 == l_ea + first + 18'sd1 - {11'd0, f_left});
            end
        end
`endif
    end
`endif

    // ------------------------------------------------------------------ digits
    logic [6:0]   n;                       // digits that have been made
    logic [6:0]   all_q;                   // digits of this operation
    assign n = all_q - f_left;
    logic         work_q = 1'b0;           // in Digit in the clock before, and no reset
    always_ff @(posedge clk) begin
        work_q <= rst_n && f_state == Digit;
        if (f_state == Digit && !work_q) all_q <= f_left;
    end
    logic [6:0]   all;
    logic [6:0]   made;
    assign all  = work_q ? all_q : f_left;
    assign made = all - f_left;
    logic         active;                  // Digit or Join
    assign active = started && (f_state == Digit || f_state == Join);
`ifdef MUL
    logic [127:0] sum_q, sum;
    logic [5:0]   last;
    assign last = made[5:0] - 6'd1;
    assign sum  = !work_q ? 128'd0 : sum_q + (f_nb[last] ? {64'd0, f_na[63:0]} << last : 128'd0);
    always_ff @(posedge clk) sum_q <= sum;
    always_comb begin
        if (started && f_state != Idle) assume (f_op == Mul);
        if (active) begin
            assert (made <= 7'd64 && all == 7'd64 && (work_q || (made == 7'd0 && f_state == Digit)));
            assert ((f_state == Join) == (made == 7'd64) && f_factor == {2'b00, f_na[63:0]});
            assert (f_rest[69:64] == 6'd0 && f_digits[66:64] == 3'd0);
            assert ({f_rest[63:0], f_digits[63:0]} == (sum << (7'd64 - made)) + ({64'd0, f_nb[63:0]} >> made));
            assert (made == 7'd64 || sum < {63'd0, 65'h1_0000_0000_0000_0000} << made);
            assert (f_sign == (f_na[82] != f_nb[82]) && f_exp == ea + eb - 18'sd16383);
        end
        // 2 * 2**127 stands for 2**exponent
        if (started && live && l_state == Join) assert (f_frac == {sum_q[127:61], sum_q[60:0] != 61'd0});
    end
`endif
`ifdef DIV
    logic [131:0] sum_q, sum, seen_q, seen;            // product so far; dividend with as many places
    logic [66:0]  quotient_q, quotient;
    logic         short_q;                 // REM: the first digit starts one place later
    assign sum      = !work_q ? 132'd0 : {sum_q[130:0], 1'b0} + (f_digits[0] ? {68'd0, f_na[63:0]} : 132'd0);
    assign quotient = !work_q ? 67'd0 : {quotient_q[65:0], f_digits[0]};
    assign seen     = !work_q ? {68'd0, f_nb[63:0]} : made == 7'd1 && !short_q ? seen_q : {seen_q[130:0], 1'b0};
    always_ff @(posedge clk) begin
        {sum_q, quotient_q, seen_q} <= {sum, quotient, seen};
        if (!work_q) short_q <= f_op == Rem && f_nb[63:0] < f_na[63:0];
    end
    always_comb begin
`ifdef REMAINDER
        if (started && f_state != Idle) assume (f_op == Rem);
`else
        if (started && f_state != Idle) assume (f_op == Div);
`endif
        if (started && (f_state == Begin || active)) assume (f_na[63]);             // tasks check, begin
        if (active) begin
            assert (made <= all && all >= 7'd1 && all <= 7'd67 && (work_q || (made == 7'd0 && f_state == Digit)));
            assert ((f_state == Join) == (made == all) && f_factor == {2'b00, f_na[63:0]});
            if (f_op == Div) assert (all == 7'd67 && (!work_q || !short_q));
            if (f_op == Rem && work_q) assert (short_q == (f_nb[63:0] < f_na[63:0]));
            assert (f_first == (made == 7'd0 && !(f_op == Rem && f_nb[63:0] < f_na[63:0])));
            assert (quotient == f_digits);
            assert (sum + {62'd0, f_rest} == seen);
            if (made != 7'd0) assert (f_rest < {6'd0, f_na[63:0]});
            else assert (f_rest == {6'd0, f_nb[63:0]} && f_digits == 67'd0);
            if (f_op == Div) assert (f_sign == (f_na[82] != f_nb[82]) && f_exp == eb - ea + 18'sd16382);
        end
        if (started && live && l_state == Join) begin
            if (l_op == Div) assert (f_frac == {quotient_q, l_rest != 70'd0});
            else assert (f_frac == {l_rest[63:0], 4'd0});    // seen_q - sum_q, by the lines above
        end
    end
`endif
`ifdef SQT
    // square: (2r + d)**2 = 4 * r**2 + d * (4r + 1) for a digit d of 0 or 1
    logic [135:0] square_q, square, seen_q, seen;
    logic [65:0]  radicand;
    logic [66:0]  before_q;
    logic [6:0]   at;
    assign radicand = ea[0] ? {1'b0, f_na[63:0], 1'b0} : {f_na[63:0], 2'b00};
    assign at       = made - 7'd1;
    assign square   = !work_q ? 136'd0 : {square_q[133:0], 2'b00} + (f_digits[0] ? {67'd0, before_q, 2'b01} : 136'd0);
    assign seen     = !work_q ? 136'd0
                    : {seen_q[133:0], 2'b00} + (at < 7'd33 ? {134'd0, 2'(radicand >> (7'd64 - 2 * at))} : 136'd0);
    always_ff @(posedge clk) {square_q, seen_q, before_q} <= {square, seen, f_digits};
    always_comb begin
        if (started && f_state != Idle) assume (f_op == Sqt);
        if (active) begin
            assert (made <= 7'd67 && all == 7'd67 && (work_q || (made == 7'd0 && f_state == Digit)));
            assert ((f_state == Join) == (made == 7'd67));
            assert (f_factor == (made >= 7'd33 ? 66'd0 : radicand << 2 * made));
            assert (square + {66'd0, f_rest} == seen);
            assert (f_rest <= {2'b00, f_digits, 1'b0});
            assert (made == 7'd67 || f_digits < 67'd1 << made);
            if (made == 7'd0) assert (f_digits == 67'd0 && f_rest == 70'd0);
            assert (f_sign == f_na[82]);
            assert (f_exp + f_exp + 18'sd2 == ea + 18'sd16383 || f_exp + f_exp + 18'sd3 == ea + 18'sd16383 || !f_na[63]);
        end
        if (started && live && l_state == Join) assert (f_frac == {before_q, seen_q != square_q});
    end
`endif

    // ------------------------------------------------------------------ round
    function automatic logic rounds(input logic [5:0] o, input logic [2:0] t);
        rounds = o == Add || o == Sub || o == Mul || o == Div || o == Rem || o == Sqt || o == ToSr || o == ToR
              || (o == ToTr && t < 3'd5);
    endfunction
`ifdef ROUND
    // x is the exact value, y the result, both with 2**67 for the first place of the result.
    logic               to_sr, to_r, conversion, inexact, over, under, bad;
    logic [68:0]        x, y, unit, apart;
    logic signed [17:0] e, least, most;
    logic [14:0]        y_exp;
    logic [5:0]         keep;              // bits to round away, of 68
    assign to_sr      = l_op == ToSr;
    assign to_r       = l_op == ToR;
    assign conversion = to_sr || to_r;
    assign keep = to_sr ? 6'd44 : to_r ? 6'd15 : l_exact || l_mode[1:0] == 2'd0 || l_mode[1:0] == 2'd3 ? 6'd4
                : l_mode[1:0] == 2'd1 ? 6'd15 : 6'd44;
    assign unit = 69'd1 << keep;
    assign x    = {1'b0, l_frac};
    assign {least, most} = to_sr ? {18'sd16257, 18'sd16510} : to_r ? {18'sd15361, 18'sd17406} : {18'sd1, 18'sd32766};
    // Result as a significand and exponent; the least normal numbers are 2**-126, -1022, -16382
    logic [63:0]        sig;
    logic signed [17:0] res_exp, carry;
    always_comb begin
        if (to_sr)     {sig, y_exp} = {1'b1, result[22:0], 40'd0, 7'd0, result[30:23]};
        else if (to_r) {sig, y_exp} = {1'b1, result[51:0], 11'd0, 4'd0, result[62:52]};
        else           {sig, y_exp} = {result[63:0], result[78:64]};
        res_exp = to_sr ? {3'd0, y_exp} + 18'sd16256 : to_r ? {3'd0, y_exp} + 18'sd15360 : {3'd0, y_exp};
        if (!conversion && over_seen)  res_exp = res_exp + 18'sd32767;
        if (!conversion && under_seen) res_exp = res_exp - 18'sd32767;
        carry = res_exp - l_exp;           // 1 if rounding reached the next power of two
        y     = carry[0] ? {sig, 5'd0} : {1'b0, sig, 4'd0};
        apart = y >= x ? y - x : x - y;
    end
    logic over_seen, under_seen;
    assign over_seen  = fault && code == 2'd1;
    assign under_seen = fault && code == 2'd2;
    assign inexact    = (x & (unit - 69'd1)) != 69'd0;
    // The two neighbours of x, and the choice between them [p.8-21]
    logic [68:0] down, next, right;
    logic [69:0] twice;
    logic        away;
    assign down  = x & ~(unit - 69'd1);
    assign next  = down + unit;
    assign twice = {1'b0, x} + {1'b0, x};
    always_comb begin
        case (l_mode[3:2])
            2'd0:    away = twice > {1'b0, down} + {1'b0, next} || (twice == {1'b0, down} + {1'b0, next} && (down & unit) != 69'd0);
            2'd1:    away = inexact && !l_sign;
            2'd2:    away = inexact && l_sign;
            default: away = 1'b0;
        endcase
        right = away ? next : down;
    end
    assign e     = l_exp + {17'd0, right[68]};
    assign over  = e > most;
    assign under = l_exp < least;
    assign bad   = over || under || (inexact && l_mode[4]);
    // Whole numbers: 2**67 * the operand
    logic [131:0] w, w_down, w_twice;
    logic         w_away, w_inexact, w_over;
    logic [131:0] w_right;
    logic signed [17:0] w_gap;
    assign w_gap     = 18'sd16446 - l_ea;  // 16383 + 63: places behind the point
    assign w         = w_gap > 18'sd67 ? {131'd0, l_na[63:0] != 64'd0} : {1'b0, l_na[63:0], 67'd0} >> w_gap[6:0];
    assign w_down    = {w[131:67], 67'd0};
    assign w_inexact = w[66:0] != 67'd0;
    always_comb begin
        case (l_mode[3:2])
            2'd0:    w_away = w[66:0] > 67'h4_0000_0000_0000_0000 || (w[66:0] == 67'h4_0000_0000_0000_0000 && w[67]);
            2'd1:    w_away = w_inexact && !l_na[82];
            2'd2:    w_away = w_inexact && l_na[82];
            default: w_away = 1'b0;
        endcase
        w_right = {67'd0, w_down[131:67]} + {131'd0, w_away};
        w_over  = w_gap < 18'sd0 || w_right > (l_op == ToO ? 132'hFFFF_FFFF : l_na[82] ? 132'h8000_0000 : 132'h7FFF_FFFF);
    end
    always_comb begin
        // Only these operators come here, and only these results are never cut [task order]
        if (started && l_state == Round) assume (rounds(l_op, l_ta) && l_exact == (l_op == Rem || l_op == ToTr));
        // Bounds of the exponents: sums and differences of numbers below 2**17
        if (f_state == Norm || f_state == Round) assume (f_exp > -18'sd49300 && f_exp < 18'sd49300);
        if (started && live && l_state == Norm) begin
            assert (f_state == Round && f_sign == l_sign);
            assert (f_frac[67] || l_frac == 68'd0);
            if (l_frac != 68'd0) assert (f_frac == l_frac << (l_exp + 18'sd1 - f_exp) && l_exp + 18'sd1 >= f_exp);
        end
        if (started && l_state == Round) assume (l_frac[67] || l_frac == 68'd0);           // the lines above
        if (started && live && l_state == Round) begin
            assert (done && ready);
            if (l_frac == 68'd0) begin
                assert (!fault);
                assert (result == (to_sr ? {48'd0, l_sign, 31'd0} : to_r ? {16'd0, l_sign, 63'd0} : {l_sign, 79'd0}));
            end else begin
                assert (fault == bad && r_inexact == inexact);
                if (bad) assert (code == (over ? 2'd1 : under ? 2'd2 : 2'd3));
                if (bad && conversion) assert (result == l_a);          // note (2) on p.12-17
                else if (bad && !over && !under)       // the first 64 bits, not rounded
                    assert (result == {l_sign, l_exp[14:0], l_frac[67:4]});
                else begin
                    assert (sig[63] && (result[79] == l_sign || conversion));
                    if (to_sr) assert (result[79:31] == {48'd0, l_sign});
                    if (to_r)  assert (result[79:63] == {16'd0, l_sign});
                    assert (sig == (right[68] ? right[68:5] : right[67:4]));
                    // After a fault 32,767 away, in 15 bits (C3)
                    if (over || under) assert (result[78:64] == 15'(e + (over ? -18'sd32767 : 18'sd32767)));
                    else assert (res_exp == e && y_exp != 15'd0 && res_exp <= most);
                end
            end
        end
        if (started && live && l_state == Whole) begin
            assert (done && ready && fault == (w_over || (w_inexact && l_mode[4])));
            if (fault) assert (result == l_a && code == (w_over ? 2'd1 : 2'd3));
            else assert (result == {48'd0, l_na[82] ? 32'd0 - w_right[31:0] : w_right[31:0]});
            assert (r_inexact == (w_gap >= 18'sd0 && w_inexact));    // else the number is whole
        end
    end
`endif

    // ------------------------------------------------------------------ order
`ifdef ORDER
    logic [6:0] count = 7'd0;              // clocks since the start
    always_ff @(posedge clk) count <= !rst_n || start ? 7'd1 : f_state != Idle ? count + 7'd1 : count;
    always_comb if (started) begin
        assert (f_state <= Whole);
        assert (ready == (f_state == Idle));
        case (f_state)
            Check:       assert (count == 7'd1);
            NormA:       assert (count == 7'd2);
            NormB:       assert (count == 7'd3);
            Begin:       assert (count == 7'd4);
            Digit:       assert (f_left >= 7'd1 && f_left <= 7'd67 && count + f_left <= 7'd72);
            Join:        assert (count <= 7'd72);
            Norm:        assert (count <= 7'd73);
            Round:       assert (count <= 7'd74);
            Whole:       assert (count == 7'd2);
            default: ;
        endcase
        if (f_state == NormA || f_state == NormB || f_state == Begin || f_state == Digit || f_state == Join)
            assert (rounds(f_op, f_ta) && f_op != ToSr && f_op != ToR && f_op != ToTr);
        if (f_state == Norm || f_state == Round) assert (rounds(f_op, f_ta));
        if (f_state != Idle && f_state != Check && f_state != Whole) assert (f_exact == (f_op == Rem || f_op == ToTr));
        if (f_state == Whole) assert (f_op == ToO || f_op == ToI);
        if (live && l_state != Idle) assert (done == ready);
        if (live && l_state == Idle) assert (!done);
    end
`endif

    always_ff @(posedge clk) if (started) begin
        cover (live && l_state == Check && done && !fault);
        cover (live && l_state == Round && fault && code == 2'd1);
        cover (live && l_state == Round && fault && code == 2'd2);
        cover (live && l_state == Round && fault && code == 2'd3);
        cover (live && l_state == Whole && !fault && result != 80'd0);
        cover (live && l_state == Join);
    end
endmodule
