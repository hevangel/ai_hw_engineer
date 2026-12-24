`timescale 1ns/1ps
// 32K x 18 core memory (Type 147/148 extended memory; the base machine
// has 8K and SIMH's default is 32K). Combinational read, single-cycle write;
// the destructive-read/restore core cycle is not modelled electrically.
`ifndef PDP7_MEMORY_SV
`define PDP7_MEMORY_SV

module pdp7_memory (
    input  logic        clk_i,
    input  logic [14:0] cpu_addr_i,
    input  logic [17:0] cpu_wdata_i,
    input  logic        cpu_we_i,
    output logic [17:0] cpu_rdata_o,
    input  logic [14:0] host_addr_i,
    input  logic [17:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [17:0] host_rdata_o,
    input  logic [14:0] dpy_addr_i,     // Type 340 data channel (read only)
    output logic [17:0] dpy_rdata_o
);
  // ASSUMPTION: power-up core contents are undefined; start at +0.
  logic [17:0] mem[0:32767];

  assign cpu_rdata_o = mem[cpu_addr_i];
  assign host_rdata_o = mem[host_addr_i];
  assign dpy_rdata_o = mem[dpy_addr_i];

  always_ff @(posedge clk_i) begin
    if (cpu_we_i) mem[cpu_addr_i] <= cpu_wdata_i;
    if (host_we_i) mem[host_addr_i] <= host_wdata_i;
  end
endmodule

`endif
