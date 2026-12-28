`timescale 1ns/1ps
// The 420TX's host bridge as its two chips: the 82424TX (addresses and
// control) and the 82423TX (data paths). The ports are the 82424TX model's;
// HD, AD and the control wires between the chips are joined here. The
// processor's data to and from PCI passes through the 82423TX; memory and
// cache data, and a PCI master's, still pass through the 82424TX.
module intel_420tx_host #(
    parameter logic [2:0] CPU_TYPE = 3'b010,
    parameter logic [2:0] L2_STRAP = 3'b111
) (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        ads_n,
    input  wire logic        m_io_n,
    input  wire logic        d_c_n,
    input  wire logic        w_r_n,
    input  wire logic [31:2] a,
    input  wire logic [3:0]  be_n,
    input  wire logic [31:0] d_i,
    output logic [31:0]      d_o,
    input  wire logic        blast_n,
    input  wire logic        smiact_n,
    output logic             brdy_n,
    output logic             ken_n,
    output logic             cpurst_req,
    output logic             init_req,
    output logic             deturbo,
    // DRAM
    output logic [4:0]       ras_n,
    output logic [7:0]       cas_n,
    output logic             we_n,
    output logic [10:0]      ma,
    input  wire logic [31:0] md_i,
    output logic [31:0]      md_o,
    output logic             md_oe,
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
    // cache invalidation on the processor bus
    output logic             ahold,
    output logic             eads_n,
    output logic [31:4]      a_o,
    output logic             a_oe,
    // PCI target side; ad, cbe and par are shared with the master
    input  wire logic        memcs_n,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic             tgt_oe,
    // PCI
    output logic             req_n,
    input  wire logic        gnt_n,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [31:0] ad_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             frame_oe,
    output logic             irdy_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             cbe_oe,
    output logic             par_o,
    output logic             par_oe,
    output logic             pci_mem_access_en
);
    logic        hstb_n, hm_p_n, hw_r_n, mstb_n, mh_p_n, mr_w_n;
    logic        pstb_n, pm_h_n, pw_r_n, pcidp;
    logic [31:0] c_d_o, c_ad_o, h_d_o, h_ad_o;
    logic        c_ad_oe, h_d_oe, h_ad_oe, irdy_bus_n;

    intel_82424tx #(.CPU_TYPE(CPU_TYPE), .L2_STRAP(L2_STRAP)) u_cdc (
        .clk(clk), .rst_n(rst_n), .ads_n(ads_n), .m_io_n(m_io_n),
        .d_c_n(d_c_n), .w_r_n(w_r_n), .a(a), .be_n(be_n), .d_i(d_i),
        .d_o(c_d_o), .blast_n(blast_n), .smiact_n(smiact_n), .brdy_n(brdy_n),
        .ken_n(ken_n), .cpurst_req(cpurst_req), .init_req(init_req),
        .deturbo(deturbo), .ras_n(ras_n), .cas_n(cas_n), .we_n(we_n), .ma(ma),
        .md_i(md_i), .md_o(md_o), .md_oe(md_oe), .c_idx(c_idx), .c_dw(c_dw),
        .cd_o(cd_o), .cd_i(cd_i), .cwe_n(cwe_n), .coe_n(coe_n), .ta_o(ta_o),
        .ta_i(ta_i), .valid_o(valid_o), .valid_i(valid_i), .twe_n(twe_n),
        .dirty_o(dirty_o), .dirty_i(dirty_i), .dwe_n(dwe_n), .ahold(ahold),
        .eads_n(eads_n), .a_o(a_o), .a_oe(a_oe), .memcs_n(memcs_n),
        .cbe_n_i(cbe_n_i), .devsel_n_o(devsel_n_o), .trdy_n_o(trdy_n_o),
        .stop_n_o(stop_n_o), .tgt_oe(tgt_oe), .req_n(req_n), .gnt_n(gnt_n),
        .frame_n_i(frame_n_i), .irdy_n_i(irdy_n_i), .devsel_n_i(devsel_n_i),
        .trdy_n_i(trdy_n_i), .stop_n_i(stop_n_i), .ad_i(ad_i),
        .frame_n_o(frame_n_o), .irdy_n_o(irdy_n_o), .frame_oe(frame_oe),
        .irdy_oe(irdy_oe), .ad_o(c_ad_o), .ad_oe(c_ad_oe), .cbe_n_o(cbe_n_o),
        .cbe_oe(cbe_oe), .par_o(par_o), .par_oe(par_oe),
        .pci_mem_access_en(pci_mem_access_en), .hstb_n, .hm_p_n, .hw_r_n,
        .mstb_n, .mh_p_n, .mr_w_n, .pstb_n, .pm_h_n, .pw_r_n, .pcidp);

    assign irdy_bus_n = irdy_oe ? irdy_n_o : irdy_n_i;

    // memory side idle: see the 82424TX's port comment
    intel_82423tx u_dpu (
        .clk, .rst_n, .hd_i(d_i), .hdp_i(4'h0), .hd_o(h_d_o), .hdp_o(),
        .hd_oe(h_d_oe), .md_i(32'h0), .mdp_i(4'h0), .md_o(), .mdp_o(),
        .md_oe(), .ad_i, .ad_o(h_ad_o), .ad_oe(h_ad_oe), .irdy_n(irdy_bus_n),
        .trdy_n(trdy_n_i), .devsel_n(devsel_n_i), .hstb_n, .hm_p_n, .hw_r_n,
        .mstb_n, .mh_p_n, .mr_w_n, .pstb_n, .pm_h_n, .pw_r_n, .fpe(1'b0),
        .pmode(1'b0), .dpupe_n(), .pcidp);

    assign d_o   = h_d_oe ? h_d_o : c_d_o;
    assign ad_o  = h_ad_oe ? h_ad_o : c_ad_o;
    assign ad_oe = c_ad_oe || h_ad_oe;

`ifdef FORMAL
    always_comb if (rst_n) assert (!(c_ad_oe && h_ad_oe));
`endif
endmodule
