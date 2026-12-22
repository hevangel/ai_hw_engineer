// Synthesis blackbox stub for pac_man_memory. Yosys `read_verilog -lib`
// treats this as an external module; the real storage lives in
// src/pac_man_memory.sv (simulation only).
module pac_man_memory (
    input  logic        clk,
    input  logic [15:0] cpu_addr,
    output logic [7:0]  cpu_rdata,
    input  logic [15:0] waddr,
    input  logic [7:0]  wdata,
    input  logic        we,
    input  logic [9:0]  host_vram_addr,
    output logic [7:0]  host_vram_rdata,
    input  logic [9:0]  host_color_addr,
    output logic [7:0]  host_color_rdata,
    input  logic [9:0]  video_tile_addr,
    output logic [7:0]  video_tile_rdata,
    input  logic [9:0]  video_color_addr,
    output logic [7:0]  video_color_rdata,
    input  logic [15:0] dbg_addr,
    output logic [7:0]  dbg_rdata
);
endmodule
