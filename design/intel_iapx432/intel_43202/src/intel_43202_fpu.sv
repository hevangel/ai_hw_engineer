// iAPX 43202 floating-point unit: short real, real and temporary real. Moves and zero need no
// arithmetic and stay in intel_43202_alu.
// Sources: 171860-004 pp.8-6 to 8-25, 10-45 to 10-62, 12-17 to 12-28; spec/spec.md, section
// 6.2. The codes are those of the DATA microinstruction (43201 spec/data_operations.tsv).
// ASSUMPTION: unnormal operands B26, size of a remainder step B27, negative numbers to ordinal
// B28, underflow before rounding B37, precision control 3 B38, inexact results B39.
//
// Operand 1 is a, operand 2 is b: SUB is b - a, DIV is b / a, REM is the remainder of b by a.
// Both are normalized first. Multiplication, division, remainder and square root make one
// digit a clock. Then every result is normalized and rounded in the same two steps.
module intel_43202_fpu (
`ifdef FORMAL
    output logic [3:0]   f_state_o,
    output logic [5:0]   f_op_o,
    output logic [2:0]   f_type_a_o,
    output logic [2:0]   f_type_b_o,
    output logic [4:0]   f_mode_o,
    output logic [79:0]  f_a_o,
    output logic [79:0]  f_b_o,
    output logic [82:0]  f_na_o,           // sign, exponent, significand of operand 1
    output logic [82:0]  f_nb_o,
    output logic         f_sign_o,
    output logic signed [17:0] f_exp_o,
    output logic [67:0]  f_frac_o,
    output logic         f_exact_o,
    output logic [6:0]   f_left_o,
    output logic [69:0]  f_rest_o,
    output logic [66:0]  f_digits_o,
    output logic [65:0]  f_factor_o,
    output logic         f_first_o,
`endif
    input  logic         clk,
    input  logic         rst_n,

    input  logic         start_i,          // only while ready
    output logic         ready_o,
    input  logic [5:0]   op_i,
    input  logic [2:0]   type_a_i,
    input  logic [2:0]   type_b_i,
    input  logic [79:0]  a_i,
    input  logic [79:0]  b_i,
    input  logic [1:0]   precision_i,      // context status 13:12: 0 temporary real, 1 real, 2 short real
    input  logic [1:0]   rounding_i,       // context status 15:14: 0 nearest, 1 up, 2 down, 3 toward zero
    input  logic         trap_i,           // process status 13: an inexact result is a fault

    output logic         done_o,           // the outputs count in this clock only
    output logic [79:0]  result_o,         // bits above the length of the result are 0
    output logic         fault_o,          // result_o is the exceptional result, 0 after a Domain Error
    output logic [1:0]   fault_code_o,     // type 0: 0 domain error, 1 overflow, 2 underflow, 3 inexact
    output logic         inexact_o         // with a fault: the rounded result is not exact [p.12-6]
);
    localparam logic [5:0] OpAdd = 6'd8,  OpSub = 6'd9,  OpNeg = 6'd12, OpMul = 6'd13, OpDiv = 6'd14;
    localparam logic [5:0] OpRem = 6'd15, OpEql = 6'd16, OpEqz = 6'd18, OpLss = 6'd20, OpLeq = 6'd21;
    localparam logic [5:0] OpPtv = 6'd22, OpNtv = 6'd23, OpAbs = 6'd29, OpSqt = 6'd30;
    localparam logic [2:0] TyO = 3'd3, TyI = 3'd4, TySr = 3'd5, TyR = 3'd6, TyTr = 3'd7;
    localparam logic [1:0] Domain = 2'd0, Overflow = 2'd1, Underflow = 2'd2, Inexact = 2'd3;
    localparam logic signed [17:0] Bias = 18'sd16383;
    localparam logic signed [17:0] Tiny = -18'sd65536;     // exponent of zero: below all others

    localparam logic [3:0] StIdle  = 4'd0;
    localparam logic [3:0] StCheck = 4'd1; // operands that are not allowed; results without arithmetic
    localparam logic [3:0] StNormA = 4'd2;
    localparam logic [3:0] StNormB = 4'd3;
    localparam logic [3:0] StBegin = 4'd4;
    localparam logic [3:0] StDigit = 4'd5; // one digit a clock
    localparam logic [3:0] StJoin  = 4'd6; // digits and remainder to one number
    localparam logic [3:0] StNorm  = 4'd7;
    localparam logic [3:0] StRound = 4'd8;
    localparam logic [3:0] StWhole = 4'd9; // round to an ordinal or integer

    // An operand as sign, biased exponent and significand of a temporary real:
    //  84 never allowed [Tables 8-3 to 8-5], 83 unnormal or pseudo-zero, 82 sign, 81:64 exponent
    //  as if normal, or Tiny for zero, 63:0 significand
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic [84:0] unpack(input logic [79:0] v, input logic [2:0] t);
    /* verilator lint_on UNUSEDSIGNAL */
        logic               zero_exp, last_exp, sign;
        logic signed [17:0] exp;
        logic [63:0]        man;
        unique case (t)
            TySr: begin
                zero_exp = v[30:23] == 8'd0;
                last_exp = &v[30:23];
                sign     = v[31];
                exp      = {10'd0, v[30:23]} + 18'sd16256;     // 16383 - 127
                man      = {!zero_exp, v[22:0], 40'd0};
            end
            TyR: begin
                zero_exp = v[62:52] == 11'd0;
                last_exp = &v[62:52];
                sign     = v[63];
                exp      = {7'd0, v[62:52]} + 18'sd15360;      // 16383 - 1023
                man      = {!zero_exp, v[51:0], 11'd0};
            end
            default: begin
                zero_exp = v[78:64] == 15'd0;
                last_exp = &v[78:64];
                sign     = v[79];
                exp      = {3'd0, v[78:64]};
                man      = v[63:0];
            end
        endcase
        unpack = {last_exp || (zero_exp && man != 64'd0), !zero_exp && !man[63], sign,
                  man == 64'd0 ? Tiny : exp, man};
    endfunction

    // Position of the first 1, from the top. 0 if there is none.
    function automatic logic [6:0] leading(input logic [67:0] v);
        leading = 7'd0;
        for (int i = 0; i < 68; i++) if (v[i]) leading = 7'(67 - i);
    endfunction

    logic [3:0]         state_q;
    logic [5:0]         op_q;
    logic [2:0]         type_a_q, type_b_q;
    logic [79:0]        a_q, b_q;
    logic [1:0]         precision_q, rounding_q;
    logic               trap_q;
    logic               sa_q, sb_q, sign_q;
    logic signed [17:0] ea_q, eb_q, exp_q; // exp_q: the first bit of frac_q has the exponent exp_q + 1
    logic [63:0]        ma_q, mb_q;
    logic [67:0]        frac_q;            // the last bit also stands for all that follow
    logic               exact_q;           // REM: precision control does not count
    logic [69:0]        rest_q;            // remainder; high half of a product
    logic [66:0]        digits_q;          // quotient or root; low half of a product
    logic [65:0]        factor_q;          // divisor or multiplicand; digits of the radicand
    logic [6:0]         left_q;
    logic               first_q;           // the first digit needs no shift before it
    logic               done_q, fault_q, inexact_q;
    logic [79:0]        result_q;
    logic [1:0]         code_q;

    logic               a_bad, a_loose, a_sign, b_bad, b_loose, b_sign;
    logic signed [17:0] a_exp, b_exp;
    logic [63:0]        a_man, b_man;
    assign {a_bad, a_loose, a_sign, a_exp, a_man} = unpack(a_q, type_a_q);
    assign {b_bad, b_loose, b_sign, b_exp, b_man} = unpack(b_q, type_b_q);

    // ------------------------------------------------ check, and results without arithmetic
    logic        two, strict, from_int, convert, narrow, whole, integer_type;
    logic        za, zb, same, a_less, size_less, wrong;
    logic [2:0]  to;
    logic [31:0] int_size;
    assign convert      = op_q[5];
    assign to           = op_q[2:0];
    assign from_int     = type_a_q == TyO || type_a_q == TyI;
    assign integer_type = to == TyO || to == TyI;
    assign narrow       = convert && !from_int && to != TyTr;
    assign whole        = narrow && integer_type;
    assign two      = op_q == OpAdd || op_q == OpSub || op_q == OpMul || op_q == OpDiv || op_q == OpRem
                   || op_q == OpEql || op_q == OpLss || op_q == OpLeq;
    // Unnormal numbers are not allowed here; for DIV and REM only as the divisor [p.8-17].
    assign strict   = op_q == OpSqt || op_q == OpEql || op_q == OpEqz || op_q == OpLss || op_q == OpLeq
                   || op_q == OpPtv || op_q == OpNtv || narrow;
    assign za       = a_man == 64'd0;
    assign zb       = b_man == 64'd0;
    assign wrong    = !from_int && (a_bad || (two && b_bad)
                                    || (a_loose && (strict || op_q == OpDiv || op_q == OpRem))
                                    || (two && b_loose && strict)
                                    || (za && (op_q == OpDiv || op_q == OpRem))
                                    || (op_q == OpSqt && a_sign && !za)
                                    || (whole && to == TyO && a_sign && !za));     // B28
    assign same      = {a_exp, a_man} == {b_exp, b_man} && (a_sign == b_sign || za);
    assign size_less = a_exp < b_exp || (a_exp == b_exp && a_man < b_man);
    assign a_less    = a_sign != b_sign ? a_sign && !(za && zb)
                     : a_sign ? !size_less && !same : size_less;
    assign int_size  = type_a_q == TyI && a_q[31] ? 32'd0 - a_q[31:0] : a_q[31:0];

    logic        simple, truth;
    logic [79:0] simple_result;
    always_comb begin
        simple = 1'b1;
        truth  = 1'b0;
        unique case (op_q)
            OpEql:   truth = same;
            OpLss:   truth = a_less;
            OpLeq:   truth = a_less || same;
            OpEqz:   truth = za;
            OpPtv:   truth = !a_sign && !za;
            OpNtv:   truth = a_sign && !za;
            OpNeg, OpAbs: ;
            default: simple = convert && !from_int && to == TyTr;
        endcase
        simple_result = {79'd0, truth};
        if (op_q == OpNeg || op_q == OpAbs) begin
            unique case (type_a_q)
                TySr:    simple_result = {48'd0, op_q == OpNeg && !a_q[31], a_q[30:0]};
                TyR:     simple_result = {16'd0, op_q == OpNeg && !a_q[63], a_q[62:0]};
                default: simple_result = {op_q == OpNeg && !a_q[79], a_q[78:0]};
            endcase
        end
        if (convert) simple_result = {a_sign, za ? 15'd0 : a_exp[14:0], a_man};
    end

    // ---------------------------------------------------------------- normalize
    logic [67:0] shift_in, shifted;
    logic [6:0]  places;
    assign shift_in = state_q == StNormA ? {ma_q, 4'd0} : state_q == StNormB ? {mb_q, 4'd0} : frac_q;
    assign places   = leading(shift_in);
    assign shifted  = shift_in << places;

    // ---------------------------------------------------------------- add, subtract
    // The smaller number is moved to the right. Its last bit stands for all that are lost.
    logic               a_bigger, sign_a, sign_big, sign_small, minus;
    logic signed [17:0] gap;
    logic [6:0]         move;
    logic [66:0]        small_man, moved, kept;
    logic [67:0]        sum;
    assign sign_a     = sa_q != (op_q == OpSub);
    assign a_bigger   = ea_q > eb_q || (ea_q == eb_q && ma_q >= mb_q);
    assign sign_big   = a_bigger ? sign_a : sb_q;
    assign sign_small = a_bigger ? sb_q : sign_a;
    assign minus      = sign_big != sign_small;
    // For a whole number: bit 0 has the weight 1 after moving by 63 places.
    assign gap        = state_q == StWhole ? Bias + 18'sd63 - ea_q : a_bigger ? ea_q - eb_q : eb_q - ea_q;
    assign move       = gap > 18'sd67 ? 7'd67 : gap[6:0];
    assign small_man  = {state_q == StWhole || !a_bigger ? ma_q : mb_q, 3'd0};
    assign moved      = small_man >> move;
    assign kept       = moved << move;
    logic [66:0] aligned;
    assign aligned    = {moved[66:1], moved[0] || kept != small_man};
    assign sum        = {1'b0, a_bigger ? ma_q : mb_q, 3'd0} + (minus ? ~{1'b0, aligned} : {1'b0, aligned})
                      + {67'd0, minus};

    // ---------------------------------------------------------------- digits
    // MUL: rest + factor if the next bit of the multiplier is 1; both move right.
    // DIV, REM: rest - divisor. SQT: rest and two digits of the radicand - (4 * root + 1).
    logic [70:0] left, right, total;
    logic        fits;
    always_comb begin
        unique case (op_q)
            OpMul:   {left, right} = {{1'b0, rest_q}, digits_q[0] ? {7'd0, factor_q[63:0]} : 71'd0};
            OpSqt:   {left, right} = {{1'b0, rest_q[67:0], factor_q[65:64]}, ~{2'b00, digits_q, 2'b01}};
            default: {left, right} = {first_q ? {1'b0, rest_q} : {rest_q, 1'b0}, ~{7'd0, factor_q[63:0]}};
        endcase
        total = left + right + {70'd0, op_q != OpMul};
        fits  = !total[70];                // no borrow: both numbers are far below 2**70
    end

    logic signed [17:0] distance;          // REM: exponent of the first digit, if that is not 0
    logic               below;             // the first digit is 0
    logic signed [17:0] top_digit;
    assign distance  = eb_q - ea_q;
    assign below     = mb_q < ma_q;
    assign top_digit = distance - {17'd0, below};

    // ---------------------------------------------------------------- round
    // The first bit of frac_q is 1 here and has the exponent exp_q.
    logic [1:0]         size;              // of the significand: 0 64 bits, 1 53, 2 24
    logic [63:0]        unit, cut;
    logic               half, below_half, odd, lost, up;
    logic [64:0]        rounded;
    logic signed [17:0] after, least, most;
    /* verilator lint_off UNUSEDSIGNAL */
    logic signed [17:0] final_exp;
    /* verilator lint_on UNUSEDSIGNAL */
    logic               over, under;
    always_comb begin
        size = narrow ? (to == TySr ? 2'd2 : 2'd1) : exact_q || precision_q == 2'd3 ? 2'd0 : precision_q;
        unique case (size)
            2'd1:    begin
                unit = 64'h800;
                {cut, half, below_half} = {frac_q[67:15], 11'd0, frac_q[14], |frac_q[13:0]};
            end
            2'd2:    begin
                unit = 64'h100_0000_0000;
                {cut, half, below_half} = {frac_q[67:44], 40'd0, frac_q[43], |frac_q[42:0]};
            end
            default: begin
                unit = 64'h1;
                {cut, half, below_half} = {frac_q[67:4], frac_q[3], |frac_q[2:0]};
            end
        endcase
        odd  = (cut & unit) != 64'd0;
        lost = half || below_half;
        unique case (rounding_q)
            2'd0:    up = half && (below_half || odd);
            2'd1:    up = lost && !sign_q;
            2'd2:    up = lost && sign_q;
            default: up = 1'b0;
        endcase
        rounded = {1'b0, cut} + (up ? {1'b0, unit} : 65'd0);
        after   = exp_q + {17'd0, rounded[64]};
        unique case ({narrow, to == TySr})
            2'b11:   {least, most} = {Bias - 18'sd126, Bias + 18'sd127};
            2'b10:   {least, most} = {Bias - 18'sd1022, Bias + 18'sd1023};
            default: {least, most} = {18'sd1, 18'sd32766};
        endcase
        over      = after > most;
        under     = exp_q < least;         // B37
        final_exp = over ? after - 18'sd32767 : under ? after + 18'sd32767 : after;    // C3
    end
    logic [10:0] narrow_exp;
    assign narrow_exp = after[10:0] - least[10:0] + 11'd1;

    // To a whole number: aligned has the number above 3 more bits.
    logic [64:0] whole_rounded;
    logic        whole_up, whole_over;
    logic        fraction;                 // the number is not whole. aligned is not valid if gap < 0
    assign fraction = gap >= 18'sd0 && aligned[2:0] != 3'd0;
    always_comb begin
        unique case (rounding_q)
            2'd0:    whole_up = aligned[2] && (aligned[1:0] != 2'd0 || aligned[3]);
            2'd1:    whole_up = aligned[2:0] != 3'd0 && !sa_q;
            2'd2:    whole_up = aligned[2:0] != 3'd0 && sa_q;
            default: whole_up = 1'b0;
        endcase
        whole_rounded = {1'b0, aligned[66:3]} + {64'd0, whole_up};
        whole_over    = gap < 18'sd0
                     || whole_rounded > (to == TyO ? 65'hFFFF_FFFF : sa_q ? 65'h8000_0000 : 65'h7FFF_FFFF);
    end

    // ---------------------------------------------------------------- control
    assign ready_o = state_q == StIdle;
    always_ff @(posedge clk) begin
        done_q  <= 1'b0;
        first_q <= 1'b0;
        unique case (state_q)
            StIdle: if (start_i) begin
                {op_q, type_a_q, type_b_q, a_q, b_q} <= {op_i, type_a_i, type_b_i, a_i, b_i};
                {precision_q, rounding_q, trap_q}    <= {precision_i, rounding_i, trap_i};
                state_q <= StCheck;
            end

            StCheck: begin
                {sa_q, ea_q, ma_q} <= {a_sign, a_exp, a_man};
                {sb_q, eb_q, mb_q} <= {b_sign, b_exp, b_man};
                sign_q   <= a_sign;
                exact_q  <= op_q == OpRem;
                exp_q    <= a_exp - 18'sd1;
                frac_q   <= {a_man, 4'd0};
                fault_q  <= wrong;
                inexact_q <= 1'b0;
                code_q   <= Domain;
                result_q <= wrong ? 80'd0 : simple_result;
                done_q   <= wrong || simple;
                state_q  <= wrong || simple ? StIdle : StNormA;
                if (!wrong && !simple && narrow) state_q <= integer_type ? StWhole : StNorm;
                if (from_int) begin
                    sign_q  <= type_a_q == TyI && a_q[31];
                    exp_q   <= Bias + 18'sd30;
                    exact_q <= 1'b1;
                    frac_q  <= {int_size, 36'd0};
                    state_q <= StNorm;
                    done_q  <= 1'b0;
                end
            end

            StNormA: begin
                ma_q    <= shifted[67:4];
                ea_q    <= ea_q - {11'd0, places};
                state_q <= StNormB;
            end
            StNormB: begin
                mb_q    <= shifted[67:4];
                eb_q    <= eb_q - {11'd0, places};
                state_q <= StBegin;
            end

            StBegin: begin
                sign_q   <= sa_q != sb_q;
                factor_q <= {2'b00, ma_q};
                rest_q   <= 70'd0;
                digits_q <= 67'd0;
                state_q  <= StDigit;
                unique case (op_q)
                    OpMul: begin
                        digits_q <= {3'd0, mb_q};
                        left_q   <= 7'd64;
                        exp_q    <= ea_q + eb_q - Bias;
                    end
                    OpDiv: begin
                        rest_q  <= {6'd0, mb_q};
                        first_q <= 1'b1;
                        left_q  <= 7'd67;
                        exp_q   <= distance + Bias - 18'sd1;
                    end
                    OpRem: begin
                        sign_q  <= sb_q;
                        rest_q  <= {6'd0, mb_q};
                        first_q <= !below;
                        left_q  <= top_digit > 18'sd63 ? 7'd64 : top_digit[6:0] + 7'd1;
                        // The remainder has the exponent of the last digit times the divisor.
                        exp_q   <= ea_q - 18'sd1 + (top_digit > 18'sd63 ? top_digit - 18'sd63 : 18'sd0);
                        if (top_digit < 18'sd0) begin                // smaller than the divisor already
                            exp_q   <= eb_q - 18'sd1;
                            frac_q  <= {mb_q, 4'd0};
                            state_q <= StNorm;
                        end
                    end
                    OpSqt: begin
                        sign_q   <= sa_q;
                        // The exponent is halved. If it is odd, the significand is doubled.
                        factor_q <= ea_q[0] ? {1'b0, ma_q, 1'b0} : {ma_q, 2'b00};
                        left_q   <= 7'd67;
                        exp_q    <= ((ea_q - Bias) >>> 1) + Bias - 18'sd1;
                    end
                    default: begin         // OpAdd, OpSub
                        // An exact zero: the common sign, or - only for Round Down [Table 8-6]
                        sign_q  <= sum != 68'd0 ? sign_big : minus ? rounding_q == 2'd2 : sign_big;
                        exp_q   <= a_bigger ? ea_q : eb_q;
                        frac_q  <= sum;
                        state_q <= StNorm;
                    end
                endcase
            end

            StDigit: begin
                left_q <= left_q - 7'd1;
                if (op_q == OpMul) {rest_q, digits_q[63:0]} <= {6'd0, total[64:0], digits_q[63:1]};
                else begin
                    rest_q   <= fits ? total[69:0] : left[69:0];
                    digits_q <= {digits_q[65:0], fits};
                end
                if (op_q == OpSqt) factor_q <= {factor_q[63:0], 2'b00};
                if (left_q == 7'd1) state_q <= StJoin;
            end
            StJoin: begin
                unique case (op_q)
                    OpMul:   frac_q <= {rest_q[63:0], digits_q[63:61], |digits_q[60:0]};
                    OpRem:   frac_q <= {rest_q[63:0], 4'd0};
                    default: frac_q <= {digits_q, rest_q != 70'd0};
                endcase
                state_q <= StNorm;
            end

            StNorm: begin
                frac_q  <= shifted;
                exp_q   <= exp_q + 18'sd1 - {11'd0, places};
                state_q <= StRound;
            end

            StRound: begin
                state_q <= StIdle;
                done_q  <= 1'b1;
                fault_q <= frac_q[67] && (over || under || (lost && trap_q));
                code_q  <= over ? Overflow : under ? Underflow : Inexact;
                inexact_q <= frac_q[67] && lost;
                if (!frac_q[67])                      result_q <= {sign_q, 79'd0};
                else if (over || under || !(lost && trap_q))
                                                      result_q <= {sign_q, final_exp[14:0], rounded[64] || rounded[63], rounded[62:0]};
                else                                  result_q <= {sign_q, exp_q[14:0], frac_q[67:4]};      // B39
                if (narrow) begin
                    if (frac_q[67] && (over || under || (lost && trap_q))) result_q <= a_q;
                    else if (to == TySr) result_q <= {48'd0, sign_q, frac_q[67] ? narrow_exp[7:0] : 8'd0, rounded[62:40]};
                    else                 result_q <= {16'd0, sign_q, frac_q[67] ? narrow_exp[10:0] : 11'd0, rounded[62:11]};
                end
            end

            StWhole: begin
                state_q  <= StIdle;
                done_q   <= 1'b1;
                fault_q  <= whole_over || (aligned[2:0] != 3'd0 && trap_q);
                code_q   <= whole_over ? Overflow : Inexact;
                inexact_q <= fraction;
                result_q <= whole_over || (aligned[2:0] != 3'd0 && trap_q) ? a_q
                          : {48'd0, sa_q ? 32'd0 - whole_rounded[31:0] : whole_rounded[31:0]};
            end

            default: state_q <= StIdle;
        endcase
        if (!rst_n) begin
            state_q <= StIdle;
            done_q  <= 1'b0;
        end
    end

`ifdef FORMAL
    assign f_state_o  = state_q;
    assign f_op_o     = op_q;
    assign f_type_a_o = type_a_q;
    assign f_type_b_o = type_b_q;
    assign f_mode_o   = {trap_q, rounding_q, precision_q};
    assign f_a_o      = a_q;
    assign f_b_o      = b_q;
    assign f_na_o     = {sa_q, ea_q, ma_q};
    assign f_nb_o     = {sb_q, eb_q, mb_q};
    assign f_sign_o   = sign_q;
    assign f_exp_o    = exp_q;
    assign f_frac_o   = frac_q;
    assign f_exact_o  = exact_q;
    assign f_left_o   = left_q;
    assign f_rest_o   = rest_q;
    assign f_digits_o = digits_q;
    assign f_factor_o = factor_q;
    assign f_first_o  = first_q;
`endif

    assign done_o       = done_q;
    assign result_o     = result_q;
    assign fault_o      = fault_q;
    assign inexact_o    = inexact_q;
    assign fault_code_o = code_q;

endmodule
