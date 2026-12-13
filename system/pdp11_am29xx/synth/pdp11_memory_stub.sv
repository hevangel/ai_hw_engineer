// Synthesis-only stub for the 28K x 16 core array.
//
// The real memory is a 458,752-bit array that would dominate the cell count
// and is not the subject of this synthesis check (see the report). This
// stub keeps the port signature so the sequencer, datapath, bus glue and
// devices can be elaborated and counted; it stores one word and is never
// used in simulation.
`timescale 1ns/1ps
module pdp11_memory (
    input  logic        clk_i,
    input  logic [14:0] cpu_addr_i,
    input  logic [15:0] cpu_wdata_i,
    input  logic [1:0]  cpu_be_i,
    output logic [15:0] cpu_rdata_o,
    input  logic [14:0] dma_addr_i,
    input  logic [15:0] dma_wdata_i,
    input  logic        dma_we_i,
    output logic [15:0] dma_rdata_o,
    input  logic [14:0] host_addr_i,
    input  logic [15:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [15:0] host_rdata_o
);
  logic [15:0] word_q;
  always_ff @(posedge clk_i) begin
    if (cpu_be_i[0]) word_q[7:0] <= cpu_wdata_i[7:0];
    if (cpu_be_i[1]) word_q[15:8] <= cpu_wdata_i[15:8];
    if (dma_we_i) word_q <= dma_wdata_i;
    if (host_we_i) word_q <= host_wdata_i;
  end
  assign cpu_rdata_o = word_q;
  assign host_rdata_o = word_q;
  assign dma_rdata_o = word_q;
endmodule
