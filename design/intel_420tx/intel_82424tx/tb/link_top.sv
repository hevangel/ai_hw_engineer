`timescale 1ns/1ps
// The 82424TX and the repository's 82378IB on one PCI bus. The SIO carries the
// arbiter; the CDC is its CPU requester. IDSEL is AD18 (device 2).
module link_top (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        ads_n, m_io_n, d_c_n, w_r_n,
    input  wire logic [31:2] a,
    input  wire logic [3:0]  be_n,
    input  wire logic [31:0] d_i,
    output logic [31:0]      d_o,
    input  wire logic        blast_n,
    output logic             brdy_n,
    output logic             boff_n,
    output logic             hd_driven,
    output logic             ken_n,
    output logic             intr,
    input  wire logic [15:0] irq,
    input  wire logic        pit_clk,
    input  wire logic [15:0] sd_i,
    output logic             ior_n, iow_n, memr_n, memw_n, bios_cs,
    output logic [23:0]      sa,
    output logic [15:0]      sd_o,
    output logic             frame_n,    // for the testbench to watch
    output logic [4:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             we_n,
    output logic [10:0]      ma,
    input  wire logic [31:0] md_i,
    output logic [31:0]      md_o,
    input  wire logic [7:0]  dreq,
    output logic [7:0]       dack_n,
    output logic             aen, refresh_n, tc,
    output logic             ahold, eads_n,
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
    output logic [31:4]      a_o
);
    logic        irdy_n, devsel_n, trdy_n, stop_n, req_n, gnt_n;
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
        .clk, .rst_n, .ads_n, .m_io_n, .d_c_n, .w_r_n, .a, .be_n, .d_i, .d_o,
        .blast_n, .smiact_n(1'b1), .brdy_n, .boff_n, .hd_driven, .ken_n, .cpurst_req(), .init_req(),
        .deturbo(), .ras_n, .cas_n, .we_n, .ma, .md_i, .md_o, .md_oe(),
        .c_idx, .c_dw, .cd_o, .cd_i, .cwe_n, .coe_n, .ta_o, .ta_i, .valid_o,
        .valid_i, .twe_n, .dirty_o, .dirty_i, .dwe_n, .ahold, .eads_n, .a_o, .a_oe(), .memcs_n, .cbe_n_i(cbe_n),
        .devsel_n_o(c_devsel), .trdy_n_o(c_trdy), .stop_n_o(c_stop),
        .tgt_oe(c_tgt_oe), .req_n, .gnt_n, .frame_n_i(frame_n), .irdy_n_i(irdy_n),
        .devsel_n_i(devsel_n), .trdy_n_i(trdy_n), .stop_n_i(stop_n),
        .ad_i(ad), .frame_n_o(c_frame), .irdy_n_o(c_irdy),
        .frame_oe(c_frame_oe), .irdy_oe(c_irdy_oe), .ad_o(c_ad),
        .ad_oe(c_ad_oe), .cbe_n_o(c_cbe), .cbe_oe(c_cbe_oe), .par_o(),
        .par_oe(), .pci_mem_access_en());

    // verilator lint_off PINMISSING
    intel_82378ib sio (
        .clk, .rst_n, .idsel(ad[18]), .frame_n_i(frame_n), .irdy_n_i(irdy_n),
        .devsel_n_i(devsel_n), .ad_i(ad), .cbe_n_i(cbe_n), .trdy_n_i(trdy_n),
        .stop_n_i(stop_n), .frame_n_o(s_frame), .irdy_n_o(s_irdy),
        .master_oe(s_master), .cbe_n_o(s_cbe), .devsel_n_o(s_devsel),
        .trdy_n_o(s_trdy), .stop_n_o(s_stop), .ad_o(s_ad), .ad_oe(s_ad_oe),
        .serr_n(1'b1), .memcs_n, .aen, .refresh_n, .tc, .eop_i(1'b0), .lock_n_i(1'b1), .refresh_n_i(1'b1), .bus_park_oe(), .ecs_addr(), .ecs_en_n(), .memack_n(1'b0), .flshreq_n(), .memreq_n(), .ubusoe_n(),
        .par_o(), .par_oe(), .master_n(1'b1), .sa_i(24'h0), .sbhe_n_i(1'b1), .memr_n_i(1'b1), .memw_n_i(1'b1), .ior_n_i(1'b1), .iow_n_i(1'b1), .isa_master(), .iochrdy_o(), .memcs16_o_n(), .dack_n, .req0_n(1'b1), .req1_n(1'b1),
        .cpureq_n(req_n), .cpugnt_n(gnt_n), .sa, .memr_n, .memw_n, .ior_n,
        .iow_n, .sd_o, .sd_i, .memcs16_n(1'b1), .iocs16_n(1'b1),
        .iochrdy(1'b1), .zerows_n(1'b1), .bios_cs, .pit_clk, .irq,
        .irq8_n(1'b1), .ferr_irq13(1'b0), .intr, .iochk_n(1'b1),
        .dreq);
    // verilator lint_on PINMISSING
endmodule
