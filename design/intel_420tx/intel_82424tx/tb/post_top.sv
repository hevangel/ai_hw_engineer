// The posted write buffer and the PCI master with the 82423TX carrying their
// data: h_wdata is the processor's HD, h_rdata what it reads back.
module post_top (
    input  wire logic        clk,
    input  wire logic        rst_n,
    input  wire logic        post_en,
    input  wire logic        burst_en,
    input  wire logic        hold,
    input  wire logic        hd_busy,      // a cache line written back is on HD
    input  wire logic [3:0]  mlt,
    input  wire logic        h_req,
    input  wire logic [3:0]  h_cmd,
    input  wire logic [31:0] h_ad,
    input  wire logic [3:0]  h_be,
    input  wire logic [31:0] h_wdata,
    output logic             h_done,
    output logic             h_mabort,
    output logic             h_tabort,
    output logic [31:0]      h_rdata,
    output logic             ev_mabort,
    output logic             ev_tabort,
    output logic             req_n,
    input  wire logic        gnt_n,
    input  wire logic        devsel_n_i,
    input  wire logic        trdy_n_i,
    input  wire logic        stop_n_i,
    input  wire logic [31:0] ad_i,
    input  wire logic        frame_n_i,
    input  wire logic        irdy_n_i,
    output logic             frame_n_o,
    output logic             irdy_n_o,
    output logic             frame_oe,
    output logic             irdy_oe,
    output logic [31:0]      ad_o,
    output logic             ad_oe,
    output logic [3:0]       cbe_n_o,
    output logic             cbe_oe,
    output logic             par_o,
    output logic             par_oe
);
    logic        m_req, m_more, m_accept, m_done, m_mabort, m_tabort;
    logic [3:0]  m_cmd, m_be;
    logic [31:0] m_ad, c_ad_o, h_ad_o;
    logic        hd_push, hd_take, pstb_n, pw_r_n, pcidp, c_ad_oe, h_ad_oe;

    assign hd_take = h_done && !h_cmd[0];
    assign ad_o    = h_ad_oe ? h_ad_o : c_ad_o;
    assign ad_oe   = c_ad_oe || h_ad_oe;

    intel_82423tx u_dpu (
        .clk, .rst_n, .hd_i(hd_busy ? 32'hBAD0_BAD0 : h_wdata), .hdp_i(4'h0), .hd_o(h_rdata), .hdp_o(),
        .hd_oe(), .md_i(32'h0), .mdp_i(4'h0), .md_o(), .mdp_o(), .md_oe(),
        .ad_i, .ad_o(h_ad_o), .ad_oe(h_ad_oe),
        .irdy_n(irdy_oe ? irdy_n_o : irdy_n_i), .trdy_n(trdy_n_i),
        .devsel_n(devsel_n_i), .hstb_n(!(hd_push || hd_take)), .hm_p_n(1'b0),
        .hw_r_n(hd_push), .mstb_n(1'b1), .mh_p_n(1'b1), .mr_w_n(1'b1),
        .pstb_n, .pm_h_n(1'b0), .pw_r_n, .fpe(1'b0), .pmode(1'b0),
        .dpupe_n(), .pcidp);

    cdc_post u_post (.*);
    cdc_pci u_pci (
        .clk, .rst_n, .req(m_req), .cmd(m_cmd), .addr(m_ad), .be(m_be), .more(m_more), .accept(m_accept), .mlt, .done(m_done),
        .mabort(m_mabort), .tabort(m_tabort), .req_n, .gnt_n,
        .frame_n_i, .irdy_n_i, .devsel_n_i, .trdy_n_i, .stop_n_i,
        .frame_n_o, .irdy_n_o, .frame_oe, .irdy_oe, .ad_o(c_ad_o),
        .ad_oe(c_ad_oe), .cbe_n_o, .cbe_oe, .par_o, .par_oe, .pstb_n, .pw_r_n,
        .pcidp);
endmodule
