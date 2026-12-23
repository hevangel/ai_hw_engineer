// Sega SG-1000 (NTSC): Z80 CPU, TMS9918A VDP with 16 KiB VRAM, SN76489AN
// PSG, 1 KiB RAM, a cartridge slot and two joypads.
//
// clk is the 10.738635 MHz master. The CPU and PSG run at clk/3
// (3.579545 MHz), the VDP makes one pixel every two clocks.
//
// Memory: 0000-BFFF cartridge, C000-FFFF RAM (1 KiB mirrored).
// I/O (decoded on A7, A6, A0): 40-7F write PSG; 80-BF VDP data/control;
// C0-FF read joypads ($DC on even, $DD on odd addresses).
//
// The CPU is zilog_z80_timed: a functional core with documented per-instruction
// T-state totals (spec ledger row CPU-TIME).
module sega_sg_1000 (
    input  logic        clk,
    input  logic        rst_n,

    input  logic        cart_we_i,
    input  logic [15:0] cart_waddr_i,
    input  logic [7:0]  cart_wdata_i,

    // Joypads, active high: {button2, button1, right, left, down, up}.
    input  logic [5:0]  pad1_i,
    input  logic [5:0]  pad2_i,
    input  logic        pause_i,     // PAUSE switch, wired to NMI

    output logic        pix_valid_o,
    output logic [8:0]  hpos_o,
    output logic [8:0]  vpos_o,
    output logic        active_o,
    output logic [3:0]  color_o,
    output logic        frame_o,
    output logic [15:0] audio_o,
    output logic        cpu_fault_o
);
  // ---------------------------------------------------------------- clocks
  logic [1:0] div3;
  logic       psg_ready;
  wire        psg_ce = (div3 == 2'd2);
  // ASSUMPTION: PSG READY drives the Z80 WAIT line (spec ledger row PSG-WAIT).
  wire        cpu_ce = psg_ce && psg_ready;

  always_ff @(posedge clk) begin
    if (!rst_n) div3 <= 2'd0;
    else div3 <= (div3 == 2'd2) ? 2'd0 : div3 + 2'd1;
  end

  // ---------------------------------------------------------------- CPU bus
  logic        xfer, bus_write, bus_io, bus_intack;
  logic [15:0] bus_addr;
  logic [7:0]  bus_wdata, bus_rdata;
  logic        int_n;

  wire io_psg = bus_io && !bus_intack && bus_addr[7:6] == 2'b01;
  wire io_vdp = bus_io && !bus_intack && bus_addr[7:6] == 2'b10;
  wire io_pad = bus_io && !bus_intack && bus_addr[7:6] == 2'b11;

  logic [7:0] cart_rdata, ram_rdata, vdp_rdata;

  always_comb begin
    if (bus_intack)      bus_rdata = 8'hFF;
    else if (bus_io) begin
      if (io_vdp)        bus_rdata = vdp_rdata;
      else if (io_pad)   bus_rdata = bus_addr[0]
                             ? {4'hF, ~pad2_i[5:2]}
                             : {~pad2_i[1:0], ~pad1_i};
      else               bus_rdata = 8'hFF;
    end else if (bus_addr[15:14] == 2'b11) bus_rdata = ram_rdata;
    else                 bus_rdata = cart_rdata;
  end

  zilog_z80_timed u_cpu (
      .clk(clk), .rst_n(rst_n), .t_i(cpu_ce),
      .bus_req_o(), .xfer_o(xfer), .bus_write_o(bus_write),
      .bus_addr_o(bus_addr), .bus_wdata_o(bus_wdata), .bus_rdata_i(bus_rdata),
      .bus_io_o(bus_io), .bus_intack_o(bus_intack), .bus_m1_o(),
      .int_i(!int_n), .nmi_i(pause_i),
      .retire_o(), .fault_o(cpu_fault_o), .halt_o(), .pc_o()
  );

  // ------------------------------------------------------------ peripherals
  logic [13:0] vram_addr;
  logic        vram_we;
  logic [7:0]  vram_wdata, vram_rdata;

  ti_tms9918a u_vdp (
      .clk(clk), .rst_n(rst_n),
      .cpu_rd_i(xfer && io_vdp && !bus_write),
      .cpu_wr_i(xfer && io_vdp && bus_write),
      .mode_i(bus_addr[0]), .cpu_wdata_i(bus_wdata), .cpu_rdata_o(vdp_rdata),
      .int_n_o(int_n),
      .vram_addr_o(vram_addr), .vram_we_o(vram_we), .vram_wdata_o(vram_wdata),
      .vram_rdata_i(vram_rdata),
      .pix_valid_o(pix_valid_o), .hpos_o(hpos_o), .vpos_o(vpos_o),
      .active_o(active_o), .color_o(color_o), .frame_o(frame_o)
  );

  ti_sn76489an u_psg (
      .clk(clk), .rst_n(rst_n), .ce_i(psg_ce),
      .we_i(xfer && io_psg && bus_write), .d_i(bus_wdata),
      .ready_o(psg_ready), .chan_o(), .audio_o(audio_o)
  );

  sg_memory u_mem (
      .clk(clk),
      .cart_we_i(cart_we_i), .cart_waddr_i(cart_waddr_i),
      .cart_wdata_i(cart_wdata_i),
      .cart_raddr_i(bus_addr), .cart_rdata_o(cart_rdata),
      .ram_we_i(xfer && bus_write && !bus_io && bus_addr[15:14] == 2'b11),
      .ram_addr_i(bus_addr[9:0]), .ram_wdata_i(bus_wdata),
      .ram_rdata_o(ram_rdata),
      .vram_we_i(vram_we), .vram_addr_i(vram_addr),
      .vram_wdata_i(vram_wdata), .vram_rdata_o(vram_rdata)
  );
endmodule
