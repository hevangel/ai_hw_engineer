`timescale 1ns/1ps
// Core memory: 4096 words per bank, 1 to 16 banks (the 64K option is the
// Type 15 memory extension control with further 4K modules). The bank count
// is a strap (banks_i), fixed for a run. An address beyond the fitted memory
// reads 0 and ignores writes, as SIMH's MEMSIZE check (memory it never
// fitted stays 0).
//
// The original core is a destructive-read, 5 us cycle machine. This model has
// a combinational read port and a single-cycle write, and the visible timing
// (one core cycle per access) is counted separately in the top module. See
// spec.md A10: no electrical or destructive-read behavior is claimed.
`ifndef PDP1_MEMORY_SV
`define PDP1_MEMORY_SV

module pdp1_memory (
    input  logic        clk_i,
    input  logic [4:0]  banks_i,       // fitted 4K banks, 1-16
    input  logic [15:0] cpu_addr_i,
    input  logic [17:0] cpu_wdata_i,
    input  logic        cpu_we_i,
    output logic [17:0] cpu_rdata_o,
    input  logic [15:0] host_addr_i,
    input  logic [17:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [17:0] host_rdata_o
);
  // ASSUMPTION: power-up core contents are undefined in hardware; this model
  // starts at +0 so that a cold machine is deterministic.
  logic [17:0] mem[0:65535];
  wire cpu_ok = {1'b0, cpu_addr_i[15:12]} < banks_i;
  wire host_ok = {1'b0, host_addr_i[15:12]} < banks_i;

  assign cpu_rdata_o = cpu_ok ? mem[cpu_addr_i] : 18'd0;
  assign host_rdata_o = host_ok ? mem[host_addr_i] : 18'd0;

  always_ff @(posedge clk_i) begin
    if (cpu_we_i && cpu_ok) mem[cpu_addr_i] <= cpu_wdata_i;
    if (host_we_i && host_ok) mem[host_addr_i] <= host_wdata_i;
  end
endmodule

`endif
