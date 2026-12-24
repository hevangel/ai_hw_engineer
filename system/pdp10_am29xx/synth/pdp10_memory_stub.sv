// Synthesis-only stub for the 256K x 36 core array.
//
// The real memory is a 9,437,184-bit array that dominates area and is not
// the subject of this synthesis check (see the report). This stub keeps the
// port signature so the sequencer, datapath, fast memory and I/O glue can be
// elaborated and counted; it stores one word and is never used in simulation.
`timescale 1ns/1ps
module pdp10_memory (
    input  logic        clk_i,
    input  logic [17:0] cpu_addr_i,
    input  logic [35:0] cpu_wdata_i,
    input  logic        cpu_we_i,
    output logic [35:0] cpu_rdata_o,
    input  logic [17:0] host_addr_i,
    input  logic [35:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [35:0] host_rdata_o,
    input  logic [17:0] ch_addr_i,      // data channel (DF10) port
    input  logic [35:0] ch_wdata_i,
    input  logic        ch_we_i,
    output logic [35:0] ch_rdata_o
);
  logic [35:0] word_q;
  always_ff @(posedge clk_i) begin
    if (cpu_we_i) word_q <= cpu_wdata_i;
  end
  assign cpu_rdata_o = word_q;
  assign host_rdata_o = word_q;
  assign ch_rdata_o = word_q;
endmodule
