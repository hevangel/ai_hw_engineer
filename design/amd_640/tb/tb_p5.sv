// Board level: the repository's Pentium core (intel_pentium/p5) on the Socket 7
// pins of amd640_socket7, the AMD-640 and the AMD-645. Memory, ROM and the
// keyboard are models in tb_p5.cpp, and tb_vga_card is a video card on PCI.
`default_nettype none
module tb_p5 (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        pit_clk,

    output logic [13:0]      ma,
    output logic [5:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             sras_n, scas_n, we_n,
    output logic [63:0]      md_o,
    output logic [7:0]       md_check_o,
    input  wire logic [63:0] md_i,
    input  wire logic [7:0]  md_check_i,
    output logic [15:0]      l2_tag_index,
    output logic             l2_tag_we,
    output logic [15:0]      l2_tag_wdata,
    input  wire logic [15:0] l2_tag_rdata,
    output logic [17:0]      l2_data_index,
    output logic [7:0]       l2_data_we,
    output logic [63:0]      l2_data_wdata,
    input  wire logic [63:0] l2_data_rdata,

    output logic             rom_cs,
    output logic [18:0]      rom_addr,
    input  wire logic [7:0]  rom_data,

    input  wire logic        kbd_valid,
    input  wire logic [7:0]  kbd_data,
    output logic             kbd_ready,
    output logic             kbd_tx_valid,
    output logic [7:0]       kbd_tx,

    // primary IDE channel
    output logic [2:0]       ide_da,
    output logic             ide_alt,
    output logic             ide_pio,
    output logic             ide_rd,
    output logic [15:0]      ide_dd_o,
    input  wire logic [15:0] ide_dd_i,
    input  wire logic        ide_irq,

    // ISA DMA data taken from memory, one pulse per transfer
    output logic             dma_out_valid,
    output logic [15:0]      dma_out,
    output logic [31:0]      n_writeback,   // snoops that found a dirty line

    // video card memory
    output logic [19:2]      vga_addr,
    output logic             vga_we,
    output logic [3:0]       vga_be,
    output logic [31:0]      vga_wdata,
    input  wire logic [31:0] vga_rdata,

    // observation: one I/O write per pulse
    output logic             iow_valid,
    output logic [15:0]      iow_port,
    output logic [31:0]      iow_data,
    output logic [31:0]      cpu_pc,
    output logic             cpu_halted, cpu_shutdown, cpu_unsupported,
    output logic             cpu_retire, cpu_retire2, cpu_if
);
    logic        ads_n, m_io_n, d_c_n, w_r_n, cache_n, d_oe;
    logic [31:3] a;
    logic [7:0]  be_n;
    logic [63:0] cpu_d_o, cpu_d_i;
    logic        brdy_n, ken_n, wb_wt_n, boff_n, ahold, eads_n, inv, hitm_n;
    logic [31:5] a_snoop, snoop_addr;
    logic        inta_n, intr, a20gate, cpu_init, snoop_valid, snoop_inv;
    logic        snoop_done, host_boff_req, dec_wp;
    logic [7:0]  int_vector;
    logic        host_req, host_io, host_we, host_ack, host_boff, dec_cacheable;
    logic [31:3] host_addr;
    logic [7:0]  host_be;
    logic [63:0] host_wdata, host_rdata;
    logic [31:0] eflags;
    logic [1:0]  pio, dior;
    logic [31:0] dd_o;
    logic        dma_iow_n, iow_q, boff_q, ack_q;
    logic [15:0] isa_dd_o;
    logic [7:0]  dack_n;
    logic        dma_hrq;        // granted at once: no ISA slot masters
    logic        pci_frame_n, pci_irdy_n;
    logic [31:0] pci_ad, vga_ad;
    logic [3:0]  pci_cbe_n;
    logic        vga_devsel_n, vga_trdy_n, vga_stop_n, vga_ad_oe;

    // INIT is sampled by the processor, so stretch the southbridge pulse.
    logic [2:0]  init_cnt;
    always_ff @(posedge clk) begin
        if (!rst_n) init_cnt <= 3'd0;
        else if (cpu_init) init_cnt <= 3'd4;
        else if (init_cnt != 3'd0) init_cnt <= init_cnt - 3'd1;
    end

    // verilator lint_off PINCONNECTEMPTY
    // verilator lint_off PINMISSING
    p5_cpu u_cpu (
        .clk, .rst_n, .ads_n, .m_io_n, .d_c_n, .w_r_n, .cache_n, .lock_n(),
        .pcd(), .pwt(), .a, .be_n, .d_out(cpu_d_o), .d_oe, .d_in(cpu_d_i),
        .brdy_n, .ken_n, .wb_wt_n, .boff_n, .hold(1'b0), .ahold, .eads_n, .inv,
        .a_in(a_snoop), .hlda(), .hit_n(), .hitm_n, .breq(), .intr,
        .intr_vector_valid(1'b0), .intr_vector(8'h00), .intr_ack(),
        .halted(cpu_halted), .nmi(1'b0), .smi_n(1'b1), .init(init_cnt != 3'd0),
        .flush_n(1'b1), .a20m_n(a20gate), .ignne_n(1'b1), .smiact_n(),
        .ferr_n(), .dp_out(), .dp_in(8'h00), .dp_valid(1'b0), .ap_in(1'b0),
        .pen_n(1'b1), .buschk_n(1'b1), .pchk_n(), .ap_out(), .apchk_n(),
        .iu(), .iv(), .ibt(), .bt(), .pm(), .apicen(1'b0), .apic_id(4'h0),
        .apic_tx_valid(), .apic_tx_msg(), .apic_tx_ready(1'b1),
        .apic_rr_valid(1'b0), .apic_tx_status(2'b00), .apic_rr_data(32'h0),
        .apic_rx_valid(1'b0), .apic_rx_msg('0), .shutdown(cpu_shutdown),
        .dbg_single(1'b0), .retire(cpu_retire), .retire2(cpu_retire2),
        .unsupported(cpu_unsupported), .pc(cpu_pc), .next_pc(), .op(), .cs(),
        .ip(), .flags(), .ds(), .es(), .ss(), .eip_out(), .eflags_out(eflags),
        .gpr(), .gpr_hi(), .code32_out()
    );
    assign cpu_if = eflags[9];

    amd640_socket7 u_bus (
        .clk, .rst_n, .ads_n, .m_io_n, .d_c_n, .w_r_n, .cache_n, .a, .be_n,
        .d_i(cpu_d_o), .d_o(cpu_d_i), .brdy_n, .ken_n, .wb_wt_n, .boff_n,
        .ahold, .eads_n, .inv, .hitm_n, .a_snoop, .inta_n, .int_vector, .host_req,
        .host_io, .host_we, .host_addr, .host_be, .host_wdata, .host_ack,
        .host_boff, .host_rdata, .dec_cacheable, .dec_wp, .snoop_valid,
        .snoop_inv, .snoop_addr, .snoop_done, .host_boff_req
    );

    amd640_chipset u_chipset (
        .clk, .rst_n, .host_req, .host_io, .host_we, .host_addr, .host_be,
        .host_wdata, .smiact_n(1'b1), .host_ack, .host_boff, .host_rdata,
        .dec_cacheable, .dec_wp, .ma, .ras_n, .cas_n, .sras_n, .scas_n, .we_n, .md_o,
        .md_check_o, .md_i, .md_check_i, .l2_tag_index, .l2_tag_we,
        .l2_tag_wdata, .l2_tag_rdata, .l2_data_index, .l2_data_we,
        .l2_data_wdata, .l2_data_rdata, .snoop_valid, .snoop_inv, .snoop_addr, .snoop_done, .host_boff_req,
        .pit_clk, .rtc_tick(1'b0), .pm_tick(1'b0), .usb_tick(1'b0),
        .isa_irq(16'h0), .pirq_n(4'hF), .mirq(3'b000), .usb_irq(1'b0), .intr,
        .inta_n, .int_vector, .dreq(8'h00), .dma_hrq, .dma_hlda(dma_hrq), .ide_irq({1'b0, ide_irq}), .ide_da, .ide_alt, .ide_pio(pio), .ide_dior(dior),
        .ide_dd_o(dd_o),
        .ide_dmarq(2'b00), .ide_dd_i({16'hFFFF, ide_dd_i}), .ide_iordy(2'b00), .kbd_valid,
        .kbd_data, .kbd_ready, .kbd_tx_valid, .kbd_tx, .mouse_valid(1'b0),
        .mouse_data(8'h00), .keylock_n(1'b1), .usb_tx_ready(1'b0),
        .usb_rx_valid(1'b0), .usb_rx_data(8'h00), .usb_resp_valid(1'b0),
        .usb_resp(2'b00), .pwrbtn_n(1'b1), .bus_master(1'b0),
        .gp_event(10'h0), .usb_connected(2'b00), .a20gate, .cpu_init,
        .rom_cs, .rom_addr, .rom_data, .isa_dd_i(16'h5A5A), .isa_dd_o, .dma_iow_n, .dack_n, .pci_req_n(4'hF),
        .ext_frame_n(1'b1), .ext_irdy_n(1'b1), .ext_devsel_n(vga_devsel_n),
        .ext_trdy_n(vga_trdy_n), .ext_stop_n(vga_stop_n), .ext_ad(vga_ad),
        .ext_ad_oe(vga_ad_oe), .ext_cbe_n(4'hF), .pci_frame_n, .pci_irdy_n,
        .pci_ad, .pci_cbe_n
    );
    // verilator lint_on PINMISSING
    // verilator lint_on PINCONNECTEMPTY

    tb_vga_card u_vga (
        .clk, .rst_n, .frame_n(pci_frame_n), .irdy_n(pci_irdy_n), .ad(pci_ad),
        .cbe_n(pci_cbe_n), .devsel_n(vga_devsel_n), .trdy_n(vga_trdy_n),
        .stop_n(vga_stop_n), .ad_o(vga_ad), .ad_oe(vga_ad_oe),
        .mem_addr(vga_addr), .mem_we(vga_we), .mem_be(vga_be),
        .mem_wdata(vga_wdata), .mem_rdata(vga_rdata)
    );

    always_ff @(posedge clk) begin
        iow_q  <= dma_iow_n;
        ack_q  <= dack_n != 8'hFF;
        if (!dma_iow_n) dma_out <= isa_dd_o;
        boff_q <= hitm_n;
        if (!rst_n) n_writeback <= 32'd0;
        else if (boff_q && !hitm_n) n_writeback <= n_writeback + 32'd1;
    end
    // the 8237 releases IOW# once the byte has been delivered
    assign dma_out_valid = dma_iow_n && !iow_q && ack_q;

    assign ide_pio  = pio[0];
    assign ide_rd   = dior[0];
    assign ide_dd_o = dd_o[15:0];

    // I/O writes as the chipset completes them.
    logic [1:0] lane;
    logic [2:0] low;
    always_comb begin
        low = 3'd0;
        for (int i = 7; i >= 0; i--) if (host_be[i]) low = 3'(i);
        lane = low[1:0];
    end
    assign iow_valid = host_ack && host_io && host_we && !host_boff;
    assign iow_port  = {host_addr[15:3], low};
    assign iow_data  = 32'(host_wdata >> (8 * low));
    // verilator lint_off UNUSEDSIGNAL
    logic unused;
    assign unused = &{lane, d_oe};
    // verilator lint_on UNUSEDSIGNAL
endmodule
`default_nettype wire
