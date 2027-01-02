`timescale 1ns/1ps
// An Intel486 board on the Saturn chip set: the repository's 486 reference
// model, the 82424TX host bridge and the 82378IB ISA bridge on one PCI bus
// (the SIO carries the arbiter; IDSEL is AD18, device 2). DRAM, the cache
// SRAMs and everything on the ISA bus are outside, on these pins.
module saturn_486 (
    input  wire logic        clk,
    input  wire logic        rst_n,
    // Board straps and lines the keyboard controller would drive.
    input  wire logic        kbc_a20,      // A20 gate
    input  wire logic [15:0] irq,
    input  wire logic        irq8_n,
    input  wire logic        pit_clk,
    // ISA
    output logic             ior_n, iow_n, memr_n, memw_n, bios_cs,
    output logic             aen, refresh_n,
    output logic [23:0]      sa,
    output logic             sbhe_n,
    output logic [15:0]      sd_o,
    input  wire logic [15:0] sd_i,
    input  wire logic        iocs16_n,     // a 16-bit I/O device answers
    // DRAM
    output logic [4:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             we_n,
    output logic [10:0]      ma,
    input  wire logic [31:0] md_i,
    output logic [31:0]      md_o,
    // second level cache SRAMs
    output logic [18:4]      c_idx,
    output logic [3:2]       c_dw,
    output logic [31:0]      cd_o,
    input  wire logic [31:0] cd_i,
    output logic [3:0]       cwe_n,
    output logic             coe_n,
    output logic [8:0]       ta_o,
    input  wire logic [8:0]  ta_i,
    output logic             valid_o,
    input  wire logic        valid_i,
    output logic             twe_n,
    output logic             dirty_o,
    input  wire logic        dirty_i,
    output logic             dwe_n,
    // ISA DMA
    input  wire logic [7:0]  dreq,
    output logic [7:0]       dack_n,
    output logic             tc,
    // for the testbench to watch
    output logic             pci_frame_n, pci_irdy_n, pci_trdy_n, snoop_n,
    output logic             backoff_n,    // BOFF#
    output logic             hd_clash,     // both drive the processor data bus
    output logic             halted, shutdown, retire,
    output logic [31:0]      eip, cs_base
);
    // ---- processor bus --------------------------------------------------
    logic        ads_n, mio, dc, wr, blast_n, brdy_n, ken_n, ahold, eads_n;
    logic        intr, nmi, ignne_n;
    logic [31:2] a_cpu;
    logic [31:4] a_cdc;
    logic [3:0]  be_n;
    logic [31:0] d_cpu, d_cdc;
    logic        d_cpu_oe, boff_n, hd_driven;
    logic        cpurst_req, init_req, alt_a20, alt_rst_n;
    // verilator lint_off UNUSEDSIGNAL
    logic [1791:0] debug_state;           // only EIP and CS are watched
    // verilator lint_on UNUSEDSIGNAL

    // Reset requests are stretched into a processor reset.
    logic [4:0] cpu_reset_q;
    always_ff @(posedge clk) begin
        if (!rst_n || cpurst_req || init_req || !alt_rst_n) cpu_reset_q <= '1;
        else if (cpu_reset_q != '0) cpu_reset_q <= cpu_reset_q - 5'd1;
    end

    i486_reference_native32 cpu (
        .clk, .rst_n(cpu_reset_q == '0), .intr, .nmi, .ignne_n,
        .a20m_n(kbc_a20 || alt_a20), .ferr_n(), .flush_n(1'b1),
        .snoop_valid(1'b0), .snoop_addr('0), .ken_n, .bs8_n(1'b1),
        .bs16_n(1'b1), .ready_n(1'b1), .brdy_n, .hold(1'b0), .ahold, .eads_n,
        .a_i(a_cdc), .boff_n, .d_i(d_cdc), .dp_i('0), .hlda(), .breq(),
        .bus_oe(), .addr_oe(), .ads_n, .blast_n, .plock_n(),
        .lock_n(), .a_o(a_cpu), .be_n, .mio_o(mio), .dc_o(dc), .wr_o(wr),
        .pcd_o(), .pwt_o(), .d_o(d_cpu), .dp_o(), .dp_oe(), .pchk_n(),
        .d_oe(d_cpu_oe), .retire, .halted, .shutdown, .debug_state);

    assign pci_frame_n = frame_n;
    assign pci_irdy_n = irdy_n;
    assign pci_trdy_n = trdy_n;
    assign snoop_n = eads_n;
    assign backoff_n = boff_n;
    // The processor model drives D from the ADS# clock; a real one from the
    // next, so that clock is left out.
    assign hd_clash = d_cpu_oe && ads_n && hd_driven;
    assign eip = debug_state[32*8 +: 32];
    assign cs_base = debug_state[32*17 +: 32];

    // ---- PCI ------------------------------------------------------------
    logic        frame_n, irdy_n, devsel_n, trdy_n, stop_n, req_n, gnt_n;
    logic [31:0] ad, c_ad, s_ad;
    logic [3:0]  cbe_n, c_cbe, s_cbe;
    logic        c_frame, c_irdy, c_frame_oe, c_irdy_oe, c_ad_oe, c_cbe_oe;
    logic        s_frame, s_irdy, s_master, s_ad_oe;
    logic        s_devsel, s_trdy, s_stop;
    logic        c_devsel, c_trdy, c_stop, c_tgt_oe, memcs_n;

    // Released lines float high.
    assign frame_n  = (!c_frame_oe || c_frame) && (!s_master || s_frame);
    assign irdy_n   = (!c_irdy_oe || c_irdy) && (!s_master || s_irdy);
    assign ad       = c_ad_oe ? c_ad : s_ad_oe ? s_ad : 32'hFFFF_FFFF;
    assign cbe_n    = c_cbe_oe ? c_cbe : s_master ? s_cbe : 4'hF;
    assign devsel_n = s_devsel && (!c_tgt_oe || c_devsel);
    assign trdy_n   = s_trdy && (!c_tgt_oe || c_trdy);
    assign stop_n   = s_stop && (!c_tgt_oe || c_stop);

    intel_420tx_host cdc (
        .clk, .rst_n, .ads_n, .m_io_n(mio), .d_c_n(dc), .w_r_n(wr), .a(a_cpu),
        .be_n, .d_i(d_cpu_oe ? d_cpu : 32'hDEAD_BEEF), .d_o(d_cdc), .boff_n,
        .hd_driven, .blast_n, .smiact_n(1'b1), .brdy_n,
        .ken_n, .cpurst_req, .init_req, .deturbo(), .ras_n, .cas_n, .we_n,
        .ma, .md_i, .md_o, .md_oe(), .c_idx, .c_dw, .cd_o, .cd_i, .cwe_n,
        .coe_n, .ta_o, .ta_i, .valid_o, .valid_i, .twe_n, .dirty_o, .dirty_i,
        .dwe_n, .ahold, .eads_n, .a_o(a_cdc), .a_oe(), .memcs_n,
        .cbe_n_i(cbe_n), .devsel_n_o(c_devsel), .trdy_n_o(c_trdy),
        .stop_n_o(c_stop), .tgt_oe(c_tgt_oe), .req_n, .gnt_n,
        .frame_n_i(frame_n), .irdy_n_i(irdy_n), .devsel_n_i(devsel_n),
        .trdy_n_i(trdy_n), .stop_n_i(stop_n), .ad_i(ad), .frame_n_o(c_frame),
        .irdy_n_o(c_irdy), .frame_oe(c_frame_oe), .irdy_oe(c_irdy_oe),
        .ad_o(c_ad), .ad_oe(c_ad_oe), .cbe_n_o(c_cbe), .cbe_oe(c_cbe_oe),
        .par_o(), .par_oe(), .pci_mem_access_en());

    intel_82378ib sio (
        .clk, .rst_n, .idsel(ad[18]), .frame_n_i(frame_n), .irdy_n_i(irdy_n),
        .devsel_n_i(devsel_n), .ad_i(ad), .cbe_n_i(cbe_n), .trdy_n_i(trdy_n),
        .stop_n_i(stop_n), .frame_n_o(s_frame), .irdy_n_o(s_irdy),
        .master_oe(s_master), .cbe_n_o(s_cbe), .devsel_n_o(s_devsel),
        .trdy_n_o(s_trdy), .stop_n_o(s_stop), .ad_o(s_ad), .ad_oe(s_ad_oe),
        .serr_n(1'b1), .memcs_n, .req0_n(1'b1), .req1_n(1'b1),
        .cpureq_n(req_n), .gnt0_n(), .gnt1_n(), .cpugnt_n(gnt_n), .siognt_n(),
        .sysclk(), .bale(), .aen, .sa, .sbhe_n, .memr_n, .memw_n, .smemr_n(),
        .smemw_n(), .ior_n, .iow_n, .sd_o, .sd_oe(), .sd_i, .memcs16_n(1'b1),
        .iocs16_n, .iochrdy(1'b1), .zerows_n(1'b1), .refresh_n, .tc, .eop_i(1'b0), .lock_n_i(1'b1), .refresh_n_i(1'b1), .bus_park_oe(), .ecs_addr(), .ecs_en_n(), .memack_n(1'b0), .flshreq_n(), .memreq_n(), .ubusoe_n(),
        .par_o(), .par_oe(), .master_n(1'b1), .sa_i(24'h0), .sbhe_n_i(1'b1),
        .memr_n_i(1'b1), .memw_n_i(1'b1), .ior_n_i(1'b1), .iow_n_i(1'b1),
        .isa_master(), .iochrdy_o(), .memcs16_o_n(),
        .bios_cs, .cs_rtc(), .cs_kbc(), .cs_ide(), .cs_fdc(), .cs_com_a(),
        .cs_com_b(), .cs_lpt(), .cs_port92(), .cs_cfg_page(), .cs_cfg_ram(),
        .rstdrv(), .pit_clk, .irq, .irq8_n, .ferr_irq13(1'b0), .ignne_n,
        .intr, .nmi, .iochk_n(1'b1), .spkr(), .alt_a20, .alt_rst_n,
        .dreq, .dack_n);
endmodule
