// The registers of memory types and the write buffers alone, for test_types.py.
module tb_types
    import k7_pkg::*;
(
    input  logic         clk, rst_n,
    input  logic         cd, we, flat, four,
    input  logic [31:0]  a,
    input  logic [63:0]  d,
    output logic [63:0]  q,
    output logic         known, bad,
    input  logic [35:12] page,
    input  logic [2:0]   pat,
    output logic [4:0]   mem,
    output logic         whole,
    input  logic         w_v, w_io, close,
    input  logic [1:0]   w_kind,
    input  logic [35:3]  w_a,
    input  logic [7:0]   w_be,
    input  logic [63:0]  w_d,
    output logic         w_ok, empty, strict, open,
    output logic         mg_v,
    input  logic         mg_done,
    output logic         pw_v, pw_last, pw_io,
    output logic [1:0]   pw_cmd,
    output logic [35:3]  pw_a,
    output logic [7:0]   pw_mask, pw_be,
    output logic [2:0]   pw_n,
    output logic [63:0]  pw_d,
    input  logic         pw_ready,
    input  logic [63:0]  e_d,
    input  logic [71:0]  e_x,                   // wrong bits
    output logic [63:0]  e_q,
    output logic         e_one, e_two
);
    logic [7:0] e_c;
    k7_ecc u_ecc (.d(e_d), .c(e_c), .in({e_c, e_d} ^ e_x), .q(e_q), .one(e_one), .two(e_two));
    part_t pw;
    assign {pw_cmd, pw_a, pw_mask, pw_io} = pw;
    k7_mtrr #(.N(1)) u_mtrr (.clk, .rst_n, .cd, .we, .a, .d, .q, .known, .bad, .changed(), .page, .pat, .flat, .four, .mem, .whole);
    k7_wcb u_wcb (.clk, .rst_n, .w_v, .w_kind(comb_t'(w_kind)), .w_io, .w_a, .w_be, .w_d, .w_ok, .w_fits(), .close, .h_v(), .h_line(),
        .open, .open_line(), .strict, .empty, .room(), .mg_v, .mg_a(), .mg_be(), .mg_d(), .mg_done, .x_hold(1'b0), .x_v(1'b0),
        .x('0), .x_n('0), .x_be('0), .x_d('0), .x_idle(), .x_go(), .pw_v, .pw, .pw_n, .pw_be, .pw_d, .pw_last, .pw_ready);
endmodule
