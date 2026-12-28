`timescale 1ns/1ps
// The two users of the cache and DRAM, the processor (a) and the PCI target
// (b). A granted request keeps the port until done; when both wait, the one not
// served last goes. While a_hold, no new request of the processor is granted:
// a PCI master's data is not yet visible.
module cdc_dram_arb (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        a_req, a_we, a_code,
    input  wire logic        a_hold,
    input  wire logic [31:2] a_addr,
    input  wire logic [2:0]  a_row,
    input  wire logic [3:0]  a_be,
    input  wire logic [31:0] a_wdata,
    output logic             a_done,
    input  wire logic        b_req, b_we,
    input  wire logic [31:2] b_addr,
    input  wire logic [2:0]  b_row,
    input  wire logic [3:0]  b_be,
    input  wire logic [31:0] b_wdata,
    output logic             b_done,
    output logic             req, we, code,
    output logic [31:2]      addr,
    output logic [2:0]       row,
    output logic [3:0]       be,
    output logic [31:0]      wdata,
    input  wire logic        done,
    output logic             sel_b          // the grant is b's
);
    logic busy_q, sel_q, last_q, sel, a_ok;
    assign a_ok = a_req && (!a_hold || busy_q);
    assign sel  = busy_q ? sel_q : b_req && (!a_ok || !last_q);

    assign sel_b  = sel;
    assign req    = sel ? b_req : a_ok;
    assign we     = sel ? b_we : a_we;
    assign code   = !sel && a_code;
    assign addr   = sel ? b_addr : a_addr;
    assign row    = sel ? b_row : a_row;
    assign be     = sel ? b_be : a_be;
    assign wdata  = sel ? b_wdata : a_wdata;
    assign a_done = done && !sel;
    assign b_done = done && sel;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            busy_q <= 1'b0; sel_q <= 1'b0; last_q <= 1'b0;
        end else if (done) begin
            busy_q <= 1'b0;
            last_q <= sel;
        end else if (req) begin
            busy_q <= 1'b1;
            sel_q <= sel;
        end
    end
endmodule
