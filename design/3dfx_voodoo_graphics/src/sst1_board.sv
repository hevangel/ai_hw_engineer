// Digital board with one physical port per memory bank. Pin direction is
// explicit so a pad wrapper can supply tri-state drivers.
module sst1_board (
    input logic clk, rst_n,
    input logic frame_n, irdy_n, idsel,
    input logic [31:0] ad_in,
    input logic [3:0] cbe_n,
    output logic devsel_n, trdy_n, stop_n, target_oe,
    output logic [31:0] ad_out,
    output logic ad_oe, parity_out, parity_oe,
    input logic parity_in,
    output logic perr_n, perr_oe, serr_n,
    output logic fault, busy, underrun,
    input logic pixel_ce,
    output logic [23:0] rgb,
    output logic de, hsync, vsync, vga_passthrough,
    output logic [8:0] fb_ma, tex_ma,
    output logic fb_ras_n, fb_we_n, fb_oe_n, fb_dq_oe,
    output logic tex_ras_n, tex_we_n, tex_oe_n, tex_dq_oe,
    output logic [7:0] fb_cas_n, tex_cas_n,
    output logic [63:0] fb_dq_out, tex_dq_out,
    input logic [63:0] fb_dq_in, tex_dq_in
);
    logic fb_valid, fb_ready, tex_valid, tex_ready, tex_write;
    logic [18:0] fb_addr;
    logic [20:0] tex_addr;
    logic [3:0] fb_we;
    logic [31:0] fb_wdata, fb_rdata, tex_wdata;
    logic [15:0] tex_rdata, scan_pixel;
    logic [19:0] scan_word;
    logic refresh, fetch, fetched, overflow;
    logic [17:0] fetch_addr, fetched_addr;

    sst1_pci pci (
        .clk, .rst_n, .frame_n, .irdy_n, .idsel, .ad_in, .cbe_n,
        .devsel_n, .trdy_n, .stop_n, .target_oe, .ad_out, .ad_oe,
        .parity_out, .parity_oe, .parity_in, .perr_n, .perr_oe, .serr_n,
        .fault, .busy, .fb_valid, .fb_addr, .fb_we,
        .fb_wdata, .fb_ready, .fb_rdata, .tex_valid, .tex_write, .tex_addr,
        .tex_wdata, .tex_ready, .tex_rdata, .pixel_ce, .refresh, .fetch,
        .fetch_addr, .scan_word, .scan_pixel, .rgb, .de, .hsync, .vsync, .vga_passthrough
    );
    sst1_edo frame_bank (
        .clk, .rst_n, .refresh, .valid(fb_valid), .addr(fb_addr[18:1]),
        .lanes(fb_addr[0] ? {fb_we,4'b0} : {4'b0,fb_we}),
        .wdata({2{fb_wdata}}), .ready(fb_ready), .fetch, .fetch_addr,
        .fetched, .fetched_addr, .overflow, .ma(fb_ma), .ras_n(fb_ras_n),
        .we_n(fb_we_n), .oe_n(fb_oe_n), .cas_n(fb_cas_n),
        .dq_out(fb_dq_out), .dq_oe(fb_dq_oe)
    );
    assign fb_rdata = fb_addr[0] ? fb_dq_in[63:32] : fb_dq_in[31:0];

    // A 32-bit texture upload can straddle two 64-bit memory words.
    logic upper, crossing, complete;
    logic [11:0] strobes;
    logic [95:0] aligned;
    logic [17:0] unused_addr;
    logic unused_overflow, unused_fetch;
    assign strobes = (tex_write ? 12'h00f : 0) << tex_addr[2:0];
    assign aligned = {64'b0,tex_wdata} << {tex_addr[2:0],3'b0};
    assign crossing = |strobes[11:8];
    always_ff @(posedge clk)
        if (!rst_n) upper <= 0;
        else if (complete) upper <= crossing && !upper;
    assign tex_ready = complete && (!crossing || upper);
    // Two-byte texels are even aligned. For byte texels only bits 7:0 matter.
    assign tex_rdata = 16'(tex_dq_in >> {tex_addr[2:0],3'b0});
    sst1_edo texture_bank (
        .clk, .rst_n, .refresh, .valid(tex_valid), .addr(tex_addr[20:3]+18'(upper)),
        .lanes(upper ? {4'b0,strobes[11:8]} : strobes[7:0]),
        .wdata(upper ? {32'b0,aligned[95:64]} : aligned[63:0]), .ready(complete),
        .fetch(1'b0), .fetch_addr(18'b0), .fetched(unused_fetch),
        .fetched_addr(unused_addr), .overflow(unused_overflow), .ma(tex_ma),
        .ras_n(tex_ras_n), .we_n(tex_we_n), .oe_n(tex_oe_n), .cas_n(tex_cas_n),
        .dq_out(tex_dq_out), .dq_oe(tex_dq_oe)
    );

    logic [63:0] samples [0:7];
    logic [14:0] tags [0:7];
    logic [7:0] filled;
    logic [2:0] slot;
    logic hit;
    assign slot = scan_word[4:2];
    assign hit = filled[slot] && tags[slot] == scan_word[19:5];
    assign scan_pixel = hit ? samples[slot][{scan_word[1:0],4'b0} +: 16] : 0;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            underrun <= 0;
            filled <= 0;
        end else begin
            if (overflow || (pixel_ce && de && !hit)) underrun <= 1;
            if (fetched) begin
                filled[fetched_addr[2:0]] <= 1;
                tags[fetched_addr[2:0]] <= fetched_addr[17:3];
                samples[fetched_addr[2:0]] <= fb_dq_in;
            end
        end
    end
    wire _unused = &{1'b0,unused_addr,unused_fetch,unused_overflow};
endmodule
