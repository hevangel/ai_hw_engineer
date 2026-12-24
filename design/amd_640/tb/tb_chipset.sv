// Testbench wrapper: AMD-640 and AMD-645 side by side, plus stand-alone
// copies of the units that are checked directly. The PCI bus between the two
// chips, the DRAM and the drives are modelled in tb_main.cpp.
`timescale 1ns/1ps
`default_nettype none
module tb_chipset (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // AMD-640 host side
    input  wire logic        host_req, host_io, host_we,
    input  wire logic [31:3] host_addr,
    input  wire logic [7:0]  host_be,
    input  wire logic [63:0] host_wdata,
    input  wire logic        smiact_n,
    output wire logic        host_ack, host_boff,
    output wire logic [63:0] host_rdata,
    output wire logic        dec_dram, dec_cacheable, dec_wp,
    // DRAM
    output wire logic [13:0] ma,
    output wire logic [5:0]  ras_n,
    output wire logic [7:0]  cas_n,
    output wire logic        sras_n, scas_n, we_n,
    output wire logic [63:0] md_o,
    output wire logic [7:0]  md_check_o,
    output wire logic        md_oe,
    input  wire logic [63:0] md_i,
    input  wire logic [7:0]  md_check_i,
    output wire logic        serr_n,
    // L2 SRAM of the AMD-640
    output wire logic [15:0] l2_tag_index,
    output wire logic        l2_tag_we,
    output wire logic [15:0] l2_tag_wdata,
    input  wire logic [15:0] l2_tag_rdata,
    output wire logic [17:0] l2_data_index,
    output wire logic [7:0]  l2_data_we,
    output wire logic [63:0] l2_data_wdata,
    input  wire logic [63:0] l2_data_rdata,
    // PCI
    input  wire logic [4:0]  pci_req_n,
    output wire logic [4:0]  pci_gnt_n,
    output wire logic        frame_n_o, irdy_n_o, pci_drive,
    output wire logic [31:0] ad_o,
    output wire logic        ad_oe,
    output wire logic [3:0]  cbe_n_o,
    output wire logic        par_o, par_oe,
    input  wire logic [31:0] ad_i,
    input  wire logic        devsel_n_i, trdy_n_i, stop_n_i,
    input  wire logic        ext_frame_n, ext_irdy_n,

    // AMD-645
    input  wire logic        cfg_req, cfg_we,
    input  wire logic [2:0]  cfg_func,
    input  wire logic [7:2]  cfg_reg,
    input  wire logic [3:0]  cfg_be,
    input  wire logic [31:0] cfg_wdata,
    output wire logic [31:0] cfg_rdata,
    output wire logic        cfg_present,
    input  wire logic        io_req, io_we,
    input  wire logic [15:0] io_addr,
    input  wire logic [7:0]  io_wdata,
    output wire logic        io_ack, io_claim,
    output wire logic [7:0]  io_rdata,
    output wire logic        kbc_cs,
    output wire logic [1:0]  ide_cs,
    input  wire logic        pit_clk, rtc_tick, pm_tick, usb_tick,
    input  wire logic [15:0] isa_irq,
    input  wire logic [3:0]  pirq_n,
    input  wire logic [2:0]  mirq,
    input  wire logic        usb_irq,
    output wire logic        intr,
    input  wire logic        inta_n,
    output wire logic [7:0]  int_vector,
    input  wire logic [7:0]  dreq,
    output wire logic [7:0]  dack_n,
    input  wire logic        dma_hlda,
    output wire logic        dma_hrq,
    output wire logic [23:0] dma_addr,
    output wire logic        dma_memr_n, dma_memw_n, dma_ior_n, dma_iow_n,
    input  wire logic [1:0]  ide_irq,
    output wire logic [1:0]  ide_mem_req, ide_mem_we,
    output wire logic [63:0] ide_mem_addr,
    output wire logic [7:0]  ide_mem_be,
    output wire logic [63:0] ide_mem_wdata,
    input  wire logic [1:0]  ide_mem_ack,
    input  wire logic [31:0] ide_mem_rdata,
    input  wire logic [1:0]  ide_dmarq,
    output wire logic [1:0]  ide_dmack, ide_dior, ide_diow,
    input  wire logic [31:0] ide_dd_i,
    output wire logic [31:0] ide_dd_o,
    input  wire logic        pwrbtn_n, bus_master,
    input  wire logic [9:0]  gp_event,
    input  wire logic [1:0]  usb_connected,
    output wire logic        usb_sof, sci, smi, sleep_req,
    output wire logic [2:0]  sleep_type,
    output wire logic        a20gate, cpu_init, speaker, nmi_mask,

    input  wire logic          kbd_valid,
    input  wire logic [7:0]    kbd_data,
    output wire logic          kbd_ready,
    output wire logic          kbd_tx_valid,
    output wire logic [7:0]    kbd_tx,
    input  wire logic          mouse_valid,
    input  wire logic [7:0]    mouse_data,
    output wire logic          mouse_ready,
    output wire logic          mouse_tx_valid,
    output wire logic [7:0]    mouse_tx,
    input  wire logic          keylock_n,
    input  wire logic [1:0]    ide_iordy,
    // stand-alone interrupt router
    input  wire logic [7:0]  t_r55, t_r56, t_r57, t_r58,
    input  wire logic [3:0]  t_pirq_n,
    input  wire logic [2:0]  t_mirq,
    output wire logic [15:0] t_irq,
    // stand-alone UDMA CRC
    input  wire logic        crc_init, crc_en,
    input  wire logic [15:0] crc_data,
    output wire logic [15:0] crc,
    // stand-alone L2 controller
    input  wire logic [1023:0] l2_cfg,
    input  wire logic        l2_req, l2_we, l2_cacheable, l2_wprot,
    input  wire logic [31:0] l2_addr,
    input  wire logic [7:0]  l2_be,
    input  wire logic [63:0] l2_wdata,
    output wire logic        l2_ack,
    output wire logic [63:0] l2_rdata,
    output wire logic [15:0] tag_index,
    output wire logic        tag_we,
    output wire logic [15:0] tag_wdata,
    input  wire logic [15:0] tag_rdata,
    output wire logic [17:0] data_index,
    output wire logic [7:0]  data_we,
    output wire logic [63:0] data_wdata,
    input  wire logic [63:0] data_rdata,
    output wire logic        mem_req, mem_we,
    output wire logic [31:0] mem_addr,
    output wire logic [7:0]  mem_be,
    output wire logic [63:0] mem_wdata,
    input  wire logic        mem_ack,
    input  wire logic [63:0] mem_rdata
);
    amd640_top u_nb (
        .clk, .rst_n, .host_req, .host_io, .host_we, .host_addr, .host_be,
        .host_wdata, .smiact_n, .host_ack, .host_boff, .host_rdata, .dec_dram,
        .dec_cacheable, .dec_wp, .ma, .ras_n, .cas_n, .sras_n, .scas_n, .we_n,
        .md_o, .md_check_o, .md_oe, .md_i, .md_check_i, .serr_n, .pci_req_n,
        .pci_gnt_n, .frame_n_o, .irdy_n_o, .pci_drive, .ad_o, .ad_oe,
        .cbe_n_o, .par_o, .par_oe, .ad_i,
        .frame_n_i(frame_n_o & ext_frame_n), .irdy_n_i(irdy_n_o & ext_irdy_n),
        .devsel_n_i, .trdy_n_i, .stop_n_i, .cbe_n_i(cbe_n_o), .l2_tag_index,
        .l2_tag_we, .l2_tag_wdata, .l2_tag_rdata, .l2_data_index, .l2_data_we,
        .l2_data_wdata, .l2_data_rdata, .devsel_n_o(), .trdy_n_o(),
        .stop_n_o(), .tgt_ad_o(), .tgt_ad_oe()
    );

    amd645_top u_sb (
        .ide_iordy,
        .kbd_valid, .kbd_data, .kbd_ready, .kbd_tx_valid, .kbd_tx, .mouse_valid, .mouse_data, .mouse_ready, .mouse_tx_valid, .mouse_tx, .keylock_n,
        .clk, .rst_n, .pit_clk, .rtc_tick, .pm_tick, .usb_tick, .cfg_req,
        .cfg_we, .cfg_func, .cfg_reg, .cfg_be, .cfg_wdata, .cfg_rdata,
        .cfg_present, .io_req, .io_we, .io_addr, .io_wdata, .io_ack, .io_claim,
        .io_rdata, .kbc_cs, .ide_cs, .isa_irq, .pirq_n, .mirq, .usb_irq, .intr,
        .inta_n, .int_vector, .dreq, .dack_n, .dma_hlda, .dma_hrq, .dma_addr,
        .dma_memr_n, .dma_memw_n, .dma_ior_n, .dma_iow_n, .dma_ready(1'b1),
        .dma_done(), .dma_word(), .ide_bm_en(), .ide_irq,
        .ide_mem_req, .ide_mem_we, .ide_mem_addr, .ide_mem_be, .ide_mem_wdata,
        .ide_mem_ack, .ide_mem_rdata, .ide_dmarq, .ide_dmack, .ide_dior,
        .ide_diow, .ide_dd_i, .ide_dd_o, .pwrbtn_n, .bus_master, .gp_event,
        .usb_connected, .usb_sof, .sci, .smi, .sleep_req, .sleep_type,
        .a20gate, .cpu_init, .speaker, .nmi_mask
    );

    amd645_irq_route u_route (
        .r54(8'h00), .r55(t_r55), .r56(t_r56), .r57(t_r57), .r58(t_r58),
        .pirq_n(t_pirq_n), .mirq(t_mirq), .isa_irq(16'h0), .irq(t_irq)
    );

    amd645_udma_crc u_crc (
        .clk, .rst_n, .init(crc_init), .en(crc_en), .data(crc_data), .crc
    );

    amd640_l2 u_l2 (
        .clk, .rst_n, .cfg(l2_cfg), .req(l2_req), .we(l2_we),
        .cacheable(l2_cacheable), .write_protect(l2_wprot), .addr(l2_addr),
        .no_alloc(1'b0), .be(l2_be), .wdata(l2_wdata), .ack(l2_ack), .rdata(l2_rdata),
        .tag_index, .tag_we, .tag_wdata, .tag_rdata, .data_index, .data_we,
        .data_wdata, .data_rdata, .mem_req, .mem_we, .mem_addr, .mem_be,
        .mem_wdata, .mem_ack, .mem_rdata
    );
endmodule
`default_nettype wire
