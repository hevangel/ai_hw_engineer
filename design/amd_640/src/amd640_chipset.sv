// The two chips on one PCI bus. The AMD-645 sits at device SB_DEVICE, uses the
// arbiter's PREQ#/PGNT# pair, and pci_* are the pins other PCI agents share
// with them (four request/grant pairs). Undriven AD reads all ones.
`default_nettype none
module amd640_chipset #(
    parameter int SB_DEVICE = 7
) (
    input  wire logic         clk,
    input  wire logic         rst_n,
    input  wire logic         host_req,
    input  wire logic         host_io,
    input  wire logic         host_we,
    input  wire logic[31:3]   host_addr,
    input  wire logic[7:0]    host_be,
    input  wire logic[63:0]   host_wdata,
    input  wire logic         smiact_n,
    output logic              host_ack,
    output logic              host_boff,
    output logic     [63:0]   host_rdata,
    output logic              dec_dram,
    output logic              dec_cacheable,
    output logic              dec_wp,
    output logic     [13:0]   ma,
    output logic     [5:0]    ras_n,
    output logic     [7:0]    cas_n,
    output logic              sras_n,
    output logic              scas_n,
    output logic              we_n,
    output logic     [63:0]   md_o,
    output logic     [7:0]    md_check_o,
    output logic              md_oe,
    input  wire logic[63:0]   md_i,
    input  wire logic[7:0]    md_check_i,
    output logic              serr_n,
    output logic     [15:0]   l2_tag_index,
    output logic              l2_tag_we,
    output logic     [15:0]   l2_tag_wdata,
    input  wire logic[15:0]   l2_tag_rdata,
    output logic     [17:0]   l2_data_index,
    output logic     [7:0]    l2_data_we,
    output logic     [63:0]   l2_data_wdata,
    input  wire logic[63:0]   l2_data_rdata,
    output logic        snoop_valid,
    output logic        snoop_inv,
    output logic [31:5] snoop_addr,
    input  wire logic        snoop_done,
    input  wire logic        host_boff_req,
    input  wire logic         pit_clk,
    input  wire logic         rtc_tick,
    input  wire logic         pm_tick,
    input  wire logic         usb_tick,
    output logic              kbc_cs,
    output logic     [1:0]    ide_cs,
    input  wire logic[15:0]   isa_irq,
    input  wire logic[3:0]    pirq_n,
    input  wire logic[2:0]    mirq,
    input  wire logic         usb_irq,
    output logic              intr,
    input  wire logic         inta_n,
    output logic     [7:0]    int_vector,
    input  wire logic[7:0]    dreq,
    output logic     [7:0]    dack_n,
    input  wire logic         dma_hlda,
    output logic              dma_hrq,
    output logic     [23:0]   dma_addr,
    output logic              dma_memr_n,
    output logic              dma_memw_n,
    output logic              dma_ior_n,
    output logic              dma_iow_n,
    input  wire logic[1:0]    ide_irq,
    input  wire logic[1:0]    ide_dmarq,
    output logic     [1:0]    ide_dmack,
    output logic     [1:0]    ide_dior,
    output logic     [1:0]    ide_diow,
    input  wire logic[31:0]   ide_dd_i,
    output logic     [31:0]   ide_dd_o,
    input  wire logic         kbd_valid,
    input  wire logic[7:0]    kbd_data,
    output logic              kbd_ready,
    output logic              kbd_tx_valid,
    output logic     [7:0]    kbd_tx,
    input  wire logic         mouse_valid,
    input  wire logic[7:0]    mouse_data,
    output logic              mouse_ready,
    output logic              mouse_tx_valid,
    output logic     [7:0]    mouse_tx,
    input  wire logic         keylock_n,
    input  wire logic[1:0]    ide_iordy,
    output logic     [1:0]    usb_ports,
    output logic              usb_req,
    output logic     [7:0]    usb_pid,
    output logic     [6:0]    usb_dev,
    output logic     [3:0]    usb_endp,
    output logic              usb_toggle,
    output logic     [10:0]   usb_len,
    output logic              usb_tx_valid,
    output logic     [7:0]    usb_tx_data,
    input  wire logic         usb_tx_ready,
    input  wire logic         usb_rx_valid,
    input  wire logic[7:0]    usb_rx_data,
    output logic              usb_rx_ready,
    input  wire logic         usb_resp_valid,
    input  wire logic[1:0]    usb_resp,
    output logic             rom_cs,
    output logic [18:0]      rom_addr,
    input  wire logic [7:0]  rom_data,
    output logic [2:0]       ide_da,
    output logic             ide_alt,
    output logic [1:0]       ide_pio,
    input  wire logic         pwrbtn_n,
    input  wire logic         bus_master,
    input  wire logic[9:0]    gp_event,
    input  wire logic[1:0]    usb_connected,
    output logic              usb_sof,
    output logic              sci,
    output logic              smi,
    output logic              sleep_req,
    output logic     [2:0]    sleep_type,
    output logic              a20gate,
    output logic              cpu_init,
    output logic              speaker,
    output logic              nmi_mask,
    input  wire logic[15:0]   isa_dd_i,
    output logic     [15:0]   isa_dd_o,

    // PCI bus shared with other agents
    input  wire logic [3:0]  pci_req_n,
    output logic [3:0]       pci_gnt_n,
    input  wire logic        ext_frame_n, ext_irdy_n, ext_devsel_n,
    input  wire logic        ext_trdy_n, ext_stop_n,
    input  wire logic [31:0] ext_ad,
    input  wire logic        ext_ad_oe,
    input  wire logic [3:0]  ext_cbe_n,
    output logic             pci_frame_n, pci_irdy_n, pci_devsel_n,
    output logic             pci_trdy_n, pci_stop_n,
    output logic [31:0]      pci_ad,
    output logic [3:0]       pci_cbe_n
);
    logic [4:0]  gnt_n;
    logic [31:0] nb_ad, nb_tgt_ad, sb_ad;
    logic        nb_ad_oe, nb_tgt_ad_oe, sb_ad_oe, nb_drive, sb_drive;
    logic        nb_frame, nb_irdy, nb_devsel, nb_trdy, nb_stop;
    logic        sb_frame, sb_irdy, sb_devsel, sb_trdy, sb_stop, sb_preq_n;
    logic [3:0]  nb_cbe, sb_cbe;

    assign pci_gnt_n    = gnt_n[3:0];
    assign pci_frame_n  = nb_frame && sb_frame && ext_frame_n;
    assign pci_irdy_n   = nb_irdy && sb_irdy && ext_irdy_n;
    assign pci_devsel_n = nb_devsel && sb_devsel && ext_devsel_n;
    assign pci_trdy_n   = nb_trdy && sb_trdy && ext_trdy_n;
    assign pci_stop_n   = nb_stop && sb_stop && ext_stop_n;
    assign pci_ad       = nb_ad_oe ? nb_ad : nb_tgt_ad_oe ? nb_tgt_ad
                          : sb_ad_oe ? sb_ad : ext_ad_oe ? ext_ad : 32'hFFFF_FFFF;
    assign pci_cbe_n    = nb_drive ? nb_cbe : sb_drive ? sb_cbe : ext_cbe_n;

    // verilator lint_off PINCONNECTEMPTY
    amd640_top u_nb (
        .snoop_valid, .snoop_inv, .snoop_addr, .snoop_done, .host_boff_req,
        .clk, .rst_n, .host_req, .host_io, .host_we, .host_addr, .host_be,
        .host_wdata, .smiact_n, .host_ack, .host_boff, .host_rdata, .dec_dram,
        .dec_cacheable, .dec_wp, .ma, .ras_n, .cas_n, .sras_n, .scas_n, .we_n,
        .md_o, .md_check_o, .md_oe, .md_i, .md_check_i, .serr_n,
        .l2_tag_index, .l2_tag_we, .l2_tag_wdata, .l2_tag_rdata,
        .l2_data_index, .l2_data_we, .l2_data_wdata, .l2_data_rdata,
        .pci_req_n({sb_preq_n, pci_req_n}), .pci_gnt_n(gnt_n),
        .frame_n_o(nb_frame), .irdy_n_o(nb_irdy), .pci_drive(nb_drive),
        .ad_o(nb_ad), .ad_oe(nb_ad_oe), .cbe_n_o(nb_cbe), .par_o(),
        .par_oe(), .ad_i(pci_ad), .frame_n_i(pci_frame_n),
        .irdy_n_i(pci_irdy_n), .devsel_n_i(pci_devsel_n),
        .trdy_n_i(pci_trdy_n), .stop_n_i(pci_stop_n), .cbe_n_i(pci_cbe_n),
        .devsel_n_o(nb_devsel), .trdy_n_o(nb_trdy), .stop_n_o(nb_stop),
        .tgt_ad_o(nb_tgt_ad), .tgt_ad_oe(nb_tgt_ad_oe)
    );
    // verilator lint_on PINCONNECTEMPTY

    // IDSEL is wired to AD[11 + SB_DEVICE].
    amd645_pci u_sb (
        .ide_da, .ide_alt, .ide_pio,
        .rom_cs, .rom_addr, .rom_data,
        .usb_ports, .usb_req, .usb_pid, .usb_dev, .usb_endp, .usb_toggle, .usb_len, .usb_tx_valid, .usb_tx_data, .usb_tx_ready, .usb_rx_valid, .usb_rx_data, .usb_rx_ready, .usb_resp_valid, .usb_resp,
        .ide_iordy,
        .kbd_valid, .kbd_data, .kbd_ready, .kbd_tx_valid, .kbd_tx, .mouse_valid, .mouse_data, .mouse_ready, .mouse_tx_valid, .mouse_tx, .keylock_n,
        .clk, .rst_n, .pit_clk, .rtc_tick, .pm_tick, .usb_tick, .kbc_cs,
        .ide_cs, .isa_irq, .pirq_n, .mirq, .usb_irq, .intr, .inta_n,
        .int_vector, .dreq, .dack_n, .dma_hlda, .dma_hrq, .dma_addr,
        .dma_memr_n, .dma_memw_n, .dma_ior_n, .dma_iow_n, .ide_irq,
        .ide_dmarq, .ide_dmack, .ide_dior, .ide_diow, .ide_dd_i, .ide_dd_o,
        .pwrbtn_n, .bus_master, .gp_event, .usb_connected, .usb_sof, .sci,
        .smi, .sleep_req, .sleep_type, .a20gate, .cpu_init, .speaker,
        .nmi_mask, .isa_dd_i, .isa_dd_o,
        .idsel(pci_ad[11 + SB_DEVICE]), .ad_i(pci_ad), .cbe_n_i(pci_cbe_n),
        .frame_n_i(pci_frame_n), .irdy_n_i(pci_irdy_n),
        .devsel_n_i(pci_devsel_n), .trdy_n_i(pci_trdy_n),
        .stop_n_i(pci_stop_n), .ad_o(sb_ad), .ad_oe(sb_ad_oe),
        .cbe_n_o(sb_cbe), .frame_n_o(sb_frame), .irdy_n_o(sb_irdy),
        .drive(sb_drive), .devsel_n_o(sb_devsel), .trdy_n_o(sb_trdy),
        .stop_n_o(sb_stop), .preq_n(sb_preq_n), .pgnt_n(gnt_n[4])
    );
endmodule
`default_nettype wire
