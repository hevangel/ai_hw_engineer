// The PCI target with the 82423TX holding its data: dram_wdata is what the unit
// drives on MD, dram_rdata what it takes from it, ad_o what it drives on AD.
module target_top (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        enable,
    input  wire logic        post_en,
    input  wire logic        own_cycle,
    input  wire logic        memcs_n,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    input  wire logic [31:0] ad_i,
    input  wire logic [3:0]  cbe_n_i,
    output logic             devsel_n_o,
    output logic             trdy_n_o,
    output logic             stop_n_o,
    output logic             tgt_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [31:0]      dec_addr,
    output logic             dec_we,
    input  wire logic        dec_to_dram,
    input  wire logic [2:0]  dec_row,
    output logic             dram_req,
    output logic             dram_we,
    output logic [31:2]      dram_addr,
    output logic [2:0]       dram_row,
    output logic [3:0]       dram_be,
    output logic [31:0]      dram_wdata,
    input  wire logic        dram_done,
    input  wire logic [31:0] dram_rdata,
    output logic             snoop_req,
    output logic [31:4]      snoop_addr,
    input  wire logic        snoop_done,
    output logic             unwritten,
    output logic             unsnooped
);
    logic pstb_n, pw_r_n, t_ad_oe, dpu_ad_oe;

    cdc_target u_target (.ad_oe(t_ad_oe), .*);

    intel_82423tx u_dpu (
        .clk, .rst_n, .hd_i(32'h0), .hdp_i(4'h0), .hd_o(), .hdp_o(), .hd_oe(),
        .md_i(dram_rdata), .mdp_i(4'h0), .md_o(dram_wdata), .mdp_o(), .md_oe(),
        .ad_i, .ad_o, .ad_oe(dpu_ad_oe), .irdy_n(irdy_n_i), .trdy_n(trdy_n_o),
        .devsel_n(devsel_n_o), .hstb_n(1'b1), .hm_p_n(1'b1), .hw_r_n(1'b1),
        .mstb_n(!(dram_req && dram_done)), .mh_p_n(1'b0), .mr_w_n(!dram_we),
        .pstb_n, .pm_h_n(1'b1), .pw_r_n, .fpe(1'b0), .pmode(1'b0), .dpupe_n(),
        .pcidp());

    // the unit drives AD exactly in the data phases the target says
    assign ad_oe = t_ad_oe && dpu_ad_oe;
endmodule
