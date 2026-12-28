`timescale 1ns/1ps
// 256K x 36 core memory (the full KA10 address space, SIMH's default).
// Three ports: the processor, the host (load and examine) and the data
// channel (the KA10's memories had four ports; a DF10 used one).
// Combinational read, single-cycle write; the core read/restore cycle is not
// modelled electrically. Fast memory (addresses 0-17) is separate: the
// processor routes those addresses to its accumulator file.
`ifndef PDP10_MEMORY_SV
`define PDP10_MEMORY_SV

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
  // ASSUMPTION: power-up core contents are undefined; start at zero, as
  // SIMH does.
  logic [35:0] mem[0:262143];

  assign cpu_rdata_o = mem[cpu_addr_i];
  assign host_rdata_o = mem[host_addr_i];
  assign ch_rdata_o = mem[ch_addr_i];

  always_ff @(posedge clk_i) begin
    if (cpu_we_i) mem[cpu_addr_i] <= cpu_wdata_i;
    if (host_we_i) mem[host_addr_i] <= host_wdata_i;
    if (ch_we_i) mem[ch_addr_i] <= ch_wdata_i;
  end
endmodule

`endif
