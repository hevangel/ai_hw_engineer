// The memory posted write buffer and the DRAM arbiter, with a second master on
// the other side, wired as in intel_82424tx.
module mpost_top (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        post_en,
    input  wire logic        raw_en,
    input  wire logic        hold_all,
    input  wire logic        h_req, h_we,
    input  wire logic [31:2] h_addr,
    input  wire logic [2:0]  h_row,
    input  wire logic [3:0]  h_be,
    input  wire logic [31:0] h_wdata,
    output logic             h_done,
    input  wire logic        t_req, t_we,
    input  wire logic [31:2] t_addr,
    input  wire logic [2:0]  t_row,
    input  wire logic [3:0]  t_be,
    input  wire logic [31:0] t_wdata,
    output logic             t_done,
    output logic             req, we, code,
    output logic [31:2]      addr,
    output logic [2:0]       row,
    output logic [3:0]       be,
    output logic [31:0]      wdata,
    input  wire logic        done,
    output logic             sel_b,
    output logic             empty
);
    logic        p_req, p_we, p_done;
    logic [31:2] p_addr;
    logic [2:0]  p_row;
    logic [3:0]  p_be;
    logic [31:0] p_wdata;

    cdc_mpost u_mpost (
        .clk, .rst_n, .post_en, .raw_en, .hold(t_req), .hold_all,
        .empty, .h_req, .h_we,
        .h_addr, .h_row, .h_be, .h_wdata, .h_done, .d_req(p_req),
        .d_we(p_we), .d_addr(p_addr), .d_row(p_row), .d_be(p_be),
        .d_wdata(p_wdata), .d_done(p_done));
    cdc_dram_arb u_arb (
        .clk, .rst_n, .a_req(p_req), .a_we(p_we), .a_code(1'b0),
        .a_addr(p_addr), .a_row(p_row), .a_be(p_be), .a_wdata(p_wdata),
        .a_done(p_done), .b_req(t_req && empty), .b_we(t_we), .b_addr(t_addr),
        .b_row(t_row), .b_be(t_be), .b_wdata(t_wdata), .b_done(t_done), .req,
        .we, .code, .addr, .row, .be, .wdata, .done, .sel_b);
endmodule
