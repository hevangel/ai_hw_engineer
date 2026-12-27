// Board memories: 48 KiB cartridge ROM (loadable), 1 KiB work RAM and the
// VDP's 16 KiB VRAM. The CPU ports read combinationally (the Z80 core samples
// data in the cycle it raises ready); VRAM is synchronous.
module sg_memory (
    input  logic        clk,

    input  logic        cart_we_i,
    input  logic [15:0] cart_waddr_i,
    input  logic [7:0]  cart_wdata_i,
    input  logic [15:0] cart_raddr_i,
    output logic [7:0]  cart_rdata_o,

    input  logic        ram_we_i,
    input  logic [9:0]  ram_addr_i,
    input  logic [7:0]  ram_wdata_i,
    output logic [7:0]  ram_rdata_o,

    input  logic        vram_we_i,
    input  logic [13:0] vram_addr_i,
    input  logic [7:0]  vram_wdata_i,
    output logic [7:0]  vram_rdata_o
);
  logic [7:0] cart [49152] /* verilator public */;
  logic [7:0] ram [1024] /* verilator public */;
  logic [7:0] vram [16384] /* verilator public */;

  assign cart_rdata_o = (cart_raddr_i < 16'hC000) ? cart[cart_raddr_i] : 8'hFF;
  assign ram_rdata_o  = ram[ram_addr_i];

  always_ff @(posedge clk) begin
    if (cart_we_i && cart_waddr_i < 16'hC000) cart[cart_waddr_i] <= cart_wdata_i;
    if (ram_we_i) ram[ram_addr_i] <= ram_wdata_i;
    if (vram_we_i) vram[vram_addr_i] <= vram_wdata_i;
    vram_rdata_o <= vram[vram_addr_i];
  end
endmodule
