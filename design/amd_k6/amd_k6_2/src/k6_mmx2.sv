// The multimedia units of the K6-2 (DS2 2.6, figure 6): an MMX ALU beside each register unit; a shifter, a
// multiplier for MMX and 3DNow!, and a 3DNow! ALU that both share. The scheduler holds one of two operations that
// want the same shared unit.
module k6_mmx2
    import k6_pkg::*;
(
    input  logic        clk,
    input  logic [37:0] x_op, y_op,
    input  logic [63:0] xa, xb, ya, yb,
    input  logic        y_v,                // there is an operation in unit Y
    input  logic        y_hold,             // Y waits for the shared unit; else X does, or none
    output logic [63:0] x_res, y_res,       // of the MMX ALUs and the shifter, in the same clock
    output logic [63:0] mul_res, td_res     // of the multiplier and the 3DNow! ALU, one clock later
);
    mm_unit_t x_u, y_u;
    logic     sh_y, mul_y, td_y;            // the shared unit works for unit Y
    assign x_u   = mm_unit(x_op);
    assign y_u   = mm_unit(y_op);
    logic y_go;
    assign y_go  = y_v && !y_hold;
    assign sh_y  = y_u == MM_SHIFT && y_go;
    assign mul_y = y_u == MM_MUL && y_go;
    assign td_y  = y_u == MM_3D && y_go;

    logic [63:0] x_alu, y_alu, shifted, m16, m24, td;
    k6_mmx_alu x_unit (.op(x_op), .src1(xa), .src2(xb), .res(x_alu));
    k6_mmx_alu y_unit (.op(y_op), .src1(ya), .src2(yb), .res(y_alu));
    k6_mmx_shift shifter (.op(sh_y ? y_op : x_op), .a(sh_y ? ya : xa), .b(sh_y ? yb : xb), .res(shifted));
    assign x_res = x_u == MM_SHIFT ? shifted : x_alu;
    assign y_res = y_u == MM_SHIFT ? shifted : y_alu;

    // Bit 25 of an operation (a 32-bit source) counts in the ALUs only: the decoder sets it for MOVD and nothing else
    logic [7:0]  mul_c, td_c;
    logic [63:0] mul_a, mul_b;
    logic        whole;
    assign mul_c = mul_y ? y_op[33:26] : x_op[33:26];
    assign mul_a = mul_y ? ya : xa;
    assign mul_b = mul_y ? yb : xb;
    assign td_c  = td_y ? y_op[33:26] : x_op[33:26];
    k6_mmx_mul integers (.clk, .code(mul_c), .a(mul_a), .b(mul_b), .res(m16));
    k6_3dnow_mul floats (.clk, .code(mul_c), .a(mul_a), .b(mul_b), .res(m24));
    k6_3dnow_alu alu (.clk, .code(td_c), .a(td_y ? ya : xa), .b(td_y ? yb : xb), .res(td));
    always_ff @(posedge clk) whole <= mul_c inside {8'hd5, 8'he5, 8'hf5, 8'hb7};
    assign mul_res = whole ? m16 : m24;
    assign td_res  = td;
endmodule
