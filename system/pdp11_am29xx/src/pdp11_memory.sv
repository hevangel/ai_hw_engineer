`timescale 1ns/1ps
// Up to 124K x 16 core memory, byte addresses 000000-757777: the 11/20
// reaches the first 28K words (below its I/O page at 160000), the KT11-D's
// 18-bit physical addresses the rest. Combinational read, single-cycle write
// with byte enables; the core read/restore cycle is not modelled
// electrically. A second port serves NPR (DMA) transfers; the processor is
// held while a controller uses it, so the two never collide.
`ifndef PDP11_MEMORY_SV
`define PDP11_MEMORY_SV

module pdp11_memory (
    input  logic        clk_i,
    input  logic [16:0] cpu_addr_i,     // word address
    input  logic [15:0] cpu_wdata_i,
    input  logic [1:0]  cpu_be_i,       // byte enables: [1] high byte, [0] low byte
    output logic [15:0] cpu_rdata_o,
    input  logic [16:0] dma_addr_i,     // NPR port (disk controllers)
    input  logic [15:0] dma_wdata_i,
    input  logic        dma_we_i,
    output logic [15:0] dma_rdata_o,
    input  logic [16:0] host_addr_i,
    input  logic [15:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [15:0] host_rdata_o
);
  // ASSUMPTION: power-up core contents are undefined; start at zero, as
  // SIMH does.
  logic [7:0] mem_lo [0:126975];
  logic [7:0] mem_hi [0:126975];

  assign cpu_rdata_o = {mem_hi[cpu_addr_i], mem_lo[cpu_addr_i]};
  assign host_rdata_o = {mem_hi[host_addr_i], mem_lo[host_addr_i]};
  assign dma_rdata_o = {mem_hi[dma_addr_i], mem_lo[dma_addr_i]};

  always_ff @(posedge clk_i) begin
    if (cpu_be_i[0]) mem_lo[cpu_addr_i] <= cpu_wdata_i[7:0];
    if (cpu_be_i[1]) mem_hi[cpu_addr_i] <= cpu_wdata_i[15:8];
    if (dma_we_i) begin
      mem_lo[dma_addr_i] <= dma_wdata_i[7:0];
      mem_hi[dma_addr_i] <= dma_wdata_i[15:8];
    end
    if (host_we_i) begin
      mem_lo[host_addr_i] <= host_wdata_i[7:0];
      mem_hi[host_addr_i] <= host_wdata_i[15:8];
    end
  end
endmodule

`endif
