`timescale 1ns/1ps
// CPU I/O side of the 82424TX: Configuration Space Enable (CF8h), Turbo-Reset
// Control (CF9h), Forward (CFAh) and PCI configuration mechanism #2.
// Byte accesses; io_req is one clock. Behaviour follows the 82434LX data
// sheet 3.1 and 3.2.1.2 (see ASSUMPTION A1).
module cdc_io (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        io_req,
    input  wire logic        io_we,
    input  wire logic [15:0] io_addr,
    input  wire logic [7:0]  io_wdata,
    output logic             io_claim,     // answered inside the CDC
    output logic [7:0]       io_rdata,
    output logic             cfg_sel,      // access to the CDC's own registers
    output logic             cfg_fwd,      // configuration cycle for PCI
    output logic [31:0]      cfg_ad,       // its address phase
    output logic             cpurst_req,   // one clock: hard reset
    output logic             init_req,     // one clock: soft reset (INIT)
    output logic             deturbo
);
    logic [3:0] key_q;
    logic [2:0] func_q;
    logic [7:0] forw_q;
    logic       shre_q, rcpu_q, dm_q;

    logic hit_cse, hit_trc, hit_forw, window;
    assign hit_cse  = io_addr == 16'h0CF8;
    assign hit_trc  = io_addr == 16'h0CF9;
    assign hit_forw = io_addr == 16'h0CFA;
    assign window   = key_q != 4'h0 && io_addr[15:12] == 4'hC;

    assign cfg_sel  = io_req && window && io_addr[11:8] == 4'h0;
    assign cfg_fwd  = io_req && window && io_addr[11:8] != 4'h0;
    assign io_claim = hit_cse || hit_trc || hit_forw
                      || (window && io_addr[11:8] == 4'h0);

    // Device n is selected by AD[16+n] in a type 0 cycle.
    logic [31:0] idsel;
    assign idsel = 32'h0001_0000 << io_addr[11:8];
    assign cfg_ad = forw_q == 8'h00
        ? idsel | {21'h0, func_q, io_addr[7:2], 2'b00}
        : {8'h00, forw_q, 1'b0, io_addr[11:8], func_q, io_addr[7:2], 2'b01};

    always_comb begin
        io_rdata = 8'h00;
        if (hit_cse)  io_rdata = {key_q, func_q, 1'b0};
        if (hit_trc)  io_rdata = {5'h00, rcpu_q, shre_q, dm_q};
        if (hit_forw) io_rdata = forw_q;
    end

    logic reset_edge;
    assign reset_edge = io_req && io_we && hit_trc && io_wdata[2] && !rcpu_q;
    assign deturbo = dm_q;

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            key_q <= '0; func_q <= '0; forw_q <= '0;
            shre_q <= 1'b0; rcpu_q <= 1'b0; dm_q <= 1'b0;
            cpurst_req <= 1'b0; init_req <= 1'b0;
        end else begin
            cpurst_req <= reset_edge && shre_q;
            init_req   <= reset_edge && !shre_q;
            if (io_req && io_we) begin
                if (hit_cse)  {key_q, func_q} <= io_wdata[7:1];
                if (hit_trc)  {rcpu_q, shre_q, dm_q} <= io_wdata[2:0];
                if (hit_forw) forw_q <= io_wdata;
            end
        end
    end
endmodule
