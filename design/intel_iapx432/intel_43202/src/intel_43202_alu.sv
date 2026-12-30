// iAPX 43202 arithmetic unit for characters, short ordinals, short integers, ordinals and
// integers. Moves and zero also work on the floating-point types, whose arithmetic is a
// block of its own.
// Sources: 171860-004 chapters 8 and 10, pp.12-17 to 12-22; spec/spec.md, section 6. The
// codes are those of the DATA microinstruction (43201 spec/data_operations.tsv).
//
// Operand 1 is a, operand 2 is b: SUB is b - a, DIV is b / a, LSS is a < b. Multiplication
// and division take one clock per bit, everything else one clock.
module intel_43202_alu (
`ifdef FORMAL
    output logic        f_busy_o,
    output logic [5:0]  f_left_o,
    output logic [31:0] f_high_o,
    output logic [31:0] f_low_o,
    output logic [31:0] f_factor_o,
    output logic        f_flip_o,
    output logic [5:0]  f_op_o,
    output logic [2:0]  f_type_o,
`endif
    input  logic        clk,
    input  logic        rst_n,

    input  logic        start_i,           // only while ready
    output logic        ready_o,
    input  logic [5:0]  op_i,
    input  logic [2:0]  type_i,            // of the operands; of the source for a conversion
    input  logic [79:0] a_i,
    input  logic [31:0] b_i,
    input  logic [31:0] old_i,             // INS: the value that receives the field

    output logic        done_o,            // the outputs count in this clock only
    output logic [79:0] result_o,          // bits above the length of the result are 0
    output logic        fault_o,
    output logic [1:0]  fault_code_o       // type 0: 0 domain error, 1 overflow, 2 underflow
);
    localparam logic [5:0] OpMov = 6'd0,  OpZro = 6'd1,  OpOne = 6'd2,  OpAnd = 6'd3,  OpIor = 6'd4;
    localparam logic [5:0] OpXor = 6'd5,  OpEqv = 6'd6,  OpNot = 6'd7,  OpAdd = 6'd8,  OpSub = 6'd9;
    localparam logic [5:0] OpInc = 6'd10, OpDec = 6'd11, OpNeg = 6'd12, OpMul = 6'd13, OpDiv = 6'd14;
    localparam logic [5:0] OpRem = 6'd15, OpEql = 6'd16, OpNeq = 6'd17, OpEqz = 6'd18, OpNez = 6'd19;
    localparam logic [5:0] OpLss = 6'd20, OpLeq = 6'd21, OpPtv = 6'd22, OpNtv = 6'd23, OpExt = 6'd24;
    localparam logic [5:0] OpIns = 6'd25, OpSig = 6'd26, OpIdx = 6'd27, OpMir = 6'd28;
    localparam logic [2:0] TyC = 3'd0, TySo = 3'd1, TySi = 3'd2, TyI = 3'd4, TyR = 3'd6;
    localparam logic [1:0] Domain = 2'd0, Overflow = 2'd1, Underflow = 2'd2;

    function automatic logic [31:0] mask(input logic [2:0] t);
        unique case (t)
            TyC:        mask = 32'h0000_00FF;
            TySo, TySi: mask = 32'h0000_FFFF;
            default:    mask = 32'hFFFF_FFFF;
        endcase
    endfunction

    // A value as a signed number of 34 bits, which holds every operand and every sum
    function automatic logic [33:0] extend(input logic [31:0] v, input logic [2:0] t);
        unique case (t)
            TyC:     extend = {26'd0, v[7:0]};
            TySo:    extend = {18'd0, v[15:0]};
            TySi:    extend = {{18{v[15]}}, v[15:0]};
            TyI:     extend = {{2{v[31]}}, v};
            default: extend = {2'b00, v};
        endcase
    endfunction

    // Is this number outside the range of a type?
    /* verilator lint_off UNUSEDSIGNAL */
    function automatic logic beyond(input logic [33:0] v, input logic [2:0] t);
    /* verilator lint_on UNUSEDSIGNAL */
        unique case (t)
            TyC:     beyond = |v[33:8];
            TySo:    beyond = |v[33:16];
            TySi:    beyond = v[33:15] != {19{v[15]}};
            TyI:     beyond = v[33:31] != {3{v[31]}};
            default: beyond = |v[33:32];
        endcase
    endfunction

    logic        busy_q, done_q, fault_q;
    logic [5:0]  op_q;
    logic [2:0]  type_q;
    logic [79:0] result_q;
    logic [1:0]  code_q;

    // ---------------------------------------------------- operators of one clock
    logic        is_signed, half, equal, less, zero;
    logic [33:0] a, b, sum, lower, upper;
    logic [31:0] am, bm, m, short_now;         // operands cut to their type
    logic [4:0]  first;                    // of a bit field
    logic [5:0]  width;
    logic [31:0] field;                    // width ones at bit 0
    logic [31:0] ext_from, ext_turned, ins_value, ins_place;
    logic [5:0]  sig;
    logic [46:0] scaled;
    logic [79:0] now;
    logic        now_fault;
    logic [1:0]  now_code;
    logic        unused;
    assign unused    = &{1'b0, scaled[46:25]};
    assign is_signed = type_i == TySi || type_i == TyI;
    assign half      = type_i == TySo || type_i == TySi;
    assign m         = mask(type_i);
    assign am        = a_i[31:0] & m;
    assign bm        = b_i & m;
    assign a         = extend(a_i[31:0], type_i);
    assign b         = extend(b_i, type_i);
    assign equal     = am == bm;
    assign less      = $signed(a) < $signed(b);
    assign zero      = am == 32'd0;

    always_comb begin
        unique case (op_i)
            OpAdd:   sum = b + a;
            OpSub:   sum = b - a;
            OpInc:   sum = a + 34'd1;
            OpDec:   sum = a - 34'd1;
            default: sum = 34'd0 - a;      // OpNeg
        endcase
    end

    // Bit fields [pp.8-4, 8-5]. A field that runs past the top goes on at bit 0; a short
    // ordinal stands twice in 32 bits, so that one rotation serves both lengths.
    assign first      = half ? {1'b0, a_i[3:0]}  : a_i[4:0];
    assign width      = half ? {2'b00, a_i[11:8]} + 6'd1 : {1'b0, a_i[12:8]} + 6'd1;
    assign field      = 32'hFFFF_FFFF >> (6'd32 - width);
    assign ext_from   = half ? {b_i[15:0], b_i[15:0]} : b_i;
    assign ext_turned = (ext_from >> first) | (ext_from << (6'd32 - {1'b0, first}));
    function automatic logic [31:0] turn_up(input logic [31:0] v, input logic [4:0] by, input logic short_type);
        logic [31:0] twice;
        twice   = short_type ? {v[15:0], v[15:0]} : v;
        turn_up = (twice << by) | (twice >> (6'd32 - {1'b0, by}));
    endfunction
    assign ins_place  = turn_up(field, first, half);
    assign ins_value  = turn_up(b_i & field, first, half);

    always_comb begin
        sig = half ? 6'd16 : 6'd32;
        for (int i = 0; i < 32; i++) if (am[i]) sig = 6'(i);
    end
    // B12: bits 24:11 of the scaled index go to the access index
    assign scaled = {15'd0, b_i} << a_i[3:0];

    // Move in Range [pp.10-30, 10-43]: lower bound in the low half of operand 1
    assign lower = half ? extend({16'd0, a_i[15:0]}, type_i)  : extend(a_i[31:0], type_i);
    assign upper = half ? extend({16'd0, a_i[31:16]}, type_i) : extend(a_i[63:32], type_i);

    always_comb begin
        short_now     = 32'd0;
        now_fault = 1'b0;
        now_code  = Overflow;
        unique case (op_i)
            OpOne: short_now = 32'd1;
            OpAnd: short_now = am & bm;
            OpIor: short_now = am | bm;
            OpXor: short_now = am ^ bm;
            OpEqv: short_now = ~(am ^ bm) & m;
            OpNot: short_now = ~am & m;
            OpAdd, OpSub, OpInc, OpDec, OpNeg: begin
                short_now     = sum[31:0] & m;
                now_fault = beyond(sum, type_i);
            end
            OpEql: short_now = {31'd0, equal};
            OpNeq: short_now = {31'd0, !equal};
            OpEqz: short_now = {31'd0, zero};
            OpNez: short_now = {31'd0, !zero};
            OpLss: short_now = {31'd0, less};
            OpLeq: short_now = {31'd0, less || equal};
            OpPtv: short_now = {31'd0, !a[33] && !zero};
            OpNtv: short_now = {31'd0, a[33]};
            OpExt: short_now = ext_turned & field;
            OpIns: short_now = ((old_i & ~ins_place) | ins_value) & m;
            OpSig: short_now = {26'd0, sig};
            OpIdx: short_now = {a_i[31:16] + {scaled[24:11], 2'b00}, 5'd0, scaled[10:0]};
            OpMir: begin
                short_now     = bm;
                now_fault = $signed(b) < $signed(lower) || $signed(b) > $signed(upper);
                now_code  = $signed(b) < $signed(lower) ? Underflow : Overflow;
            end
            OpDiv, OpRem: begin            // only a zero divisor ends here
                now_fault = 1'b1;
                now_code  = Domain;
            end
            default: begin                 // conversions between the integer types
                short_now     = am & mask(op_i[2:0]);
                if (is_signed) short_now = a[31:0] & mask(op_i[2:0]);
                now_fault = op_i[5] && beyond(a, op_i[2:0]);
            end
        endcase
        now = {48'd0, short_now};
        // Moves copy the operand as it is, whatever its type.
        if (op_i == OpMov) begin
            now_fault = 1'b0;
            unique case (type_i)
                TyC, TySo, TySi: now = {48'd0, am};
                TyR:             now = {16'd0, a_i[63:0]};
                3'd7:            now = a_i;
                default:         now = {48'd0, a_i[31:0]};
            endcase
        end
        if (op_i == OpZro) now = 80'd0;
        if (now_fault) now = 80'd0;
    end

    // -------------------------------- multiplication and division, magnitudes only
    logic        slow;
    logic [31:0] a_size, b_size;
    logic [31:0] factor_q;                 // multiplicand or divisor
    logic [31:0] high_q, low_q;
    logic        flip_q;                   // the result is negative
    logic [5:0]  left_q;
    logic [32:0] add, trial;
    logic        fits;
    assign slow   = op_i == OpMul || ((op_i == OpDiv || op_i == OpRem) && !zero);
    assign a_size = a[33] ? 32'd0 - a[31:0] : a[31:0];
    assign b_size = b[33] ? 32'd0 - b[31:0] : b[31:0];
    assign add    = {1'b0, high_q} + (low_q[0] ? {1'b0, factor_q} : 33'd0);
    assign trial  = {high_q, low_q[31]};
    assign fits   = trial >= {1'b0, factor_q};

    // Multiplication: high and low hold the product. Division: remainder and quotient.
    logic [31:0] size, limit;
    logic        slow_fault;
    logic [31:0] slow_result;
    assign size = op_q == OpRem ? high_q : low_q;
    always_comb begin
        unique case (type_q)               // greatest magnitude of a result
            TySi:    limit = flip_q ? 32'h0000_8000 : 32'h0000_7FFF;
            TyI:     limit = flip_q ? 32'h8000_0000 : 32'h7FFF_FFFF;
            default: limit = mask(type_q);
        endcase
        slow_fault  = (op_q == OpMul && high_q != 32'd0) || size > limit;
        slow_result = slow_fault ? 32'd0 : (flip_q ? 32'd0 - size : size) & mask(type_q);
    end

    assign ready_o = !busy_q;
    always_ff @(posedge clk) begin
        done_q <= 1'b0;
        if (start_i && ready_o) begin
            op_q     <= op_i;
            type_q   <= type_i;
            result_q <= now;
            fault_q  <= now_fault;
            code_q   <= now_code;
            done_q   <= !slow;
            busy_q   <= slow;
            factor_q <= op_i == OpMul ? b_size : a_size;
            low_q    <= op_i == OpMul ? a_size : b_size;
            high_q   <= 32'd0;
            // The remainder has the sign of the dividend [p.10-41].
            flip_q   <= is_signed && (op_i == OpRem ? b[33] : a[33] != b[33]);
            left_q   <= 6'd32;
        end else if (busy_q) begin
            left_q <= left_q - 6'd1;
            if (left_q == 6'd0) begin
                busy_q   <= 1'b0;
                done_q   <= 1'b1;
                fault_q  <= slow_fault;
                code_q   <= Overflow;
                result_q <= {48'd0, slow_result};
            end else if (op_q == OpMul) begin
                {high_q, low_q} <= {add, low_q[31:1]};
            end else begin
                high_q <= fits ? trial[31:0] - factor_q : trial[31:0];
                low_q  <= {low_q[30:0], fits};
            end
        end
        if (!rst_n) begin
            busy_q <= 1'b0;
            done_q <= 1'b0;
        end
    end

`ifdef FORMAL
    assign f_busy_o = busy_q;
    assign f_left_o = left_q;
    assign f_high_o = high_q;
    assign f_low_o  = low_q;
    assign f_factor_o = factor_q;
    assign f_flip_o = flip_q;
    assign f_op_o   = op_q;
    assign f_type_o = type_q;
`endif

    assign done_o       = done_q;
    assign result_o     = result_q;
    assign fault_o      = fault_q;
    assign fault_code_o = code_q;

endmodule
